# Engineering notes

How Skynoob works inside, how to build and release it, and what has been measured. What it sends and stores is in [PRIVACY.md](../PRIVACY.md).

## Layout

| Where | What |
| --- | --- |
| `Sources/Agent` | Everything that can be tested without a window: the loop, models, screen reading, input, speech, memory, tools |
| `Sources/Skynoob` | The app: the orb, menus, setup, updater and command-line checks |
| `Tests/AgentTests` | The test suite, run by `swift test` |
| `Tests/*Trial.swift` | Separate programs for checks that need a real screen, a microphone or a paid model |

## How a request runs

`DirectAgent` is the loop. `Direct.swift` holds what it knows; `DirectHearing`, `DirectTasks`, `DirectPlans`, `DirectRun`, `DirectSteps` and `DirectEnding` each hold one part of what it does. Speech, screenshots, model calls and actions overlap, so work can start before the sentence ends.

1. **Hear.** The Mac's dictation engine revises its words about every 300 ms. A pause puts the whole request to the model; the answer is only acted on once the words have really stopped.
2. **Look.** `Eyes` takes the newest frame of a screen stream. `WindowControls` lists the buttons and fields the Mac can name.
3. **Ask.** A `Brain` gets the picture, the controls, the request and what has been done so far, and streams back commands, one per line. An optional decision model races the writer when one click or scroll is enough.
4. **Act.** `Hands` posts each command as soon as its line is complete.
5. **Check.** The loop waits for the screen to settle, then looks again. A failed step goes back to the model as text.

A plan is only used while the words it was made for still stand and nothing has been done since its screenshot. Otherwise it is dropped and made again. `RunState` holds what one run knows; each pass of `turn` does one thing and returns.

**Some requests skip the model.** A plain “scroll down”, a button named outright and common menu commands run on the Mac when only one meaning is possible (`Shortcuts.swift`, `NamedShortcuts.swift`).

## Design decisions

- **The agent has its own cursor.** Events are posted to the app under the point with `CGEvent.postToPid`, so the real cursor never moves and no window comes forward. This relies on the private `CGEventSetWindowLocation` symbol and two undocumented event fields, which a macOS update could break. There is no fallback to the real cursor: the step fails and the model is told.
- **The model decides what needs a question.** It asks once before something that cannot be undone and reaches other people, spends money or destroys data. No keyword list in the code does this, so a model can get it wrong.
- **People come first.** Escape, or “stop” said alone, ends the work. Clicking or typing in the app being worked in pauses the queue until it is resumed by hand.
- **Nothing resumes by itself.** After a quit, a crash or a model switch, a task waits under **Sessions** and starts from a new screenshot.
- **Temporary failures retry** after one second, growing to a minute. Sign-in, usage-limit and permanent errors pause the work.
- **Sessions are encrypted** in SQLite with a key in the login Keychain. They have no automatic expiry. Screenshots and audio are never stored there.
- **MCP servers start switched off.** Calls are not retried, because the first may have had an effect.

## Build

```sh
bash build.sh
open Skynoob.app
```

- `SIGN_IDENTITY` picks the certificate (default `Apple Development`) and `SKYNOOB_OUT` the folder.
- A build not signed with a Developer ID is its own app, **Skynoob Dev** (`local.skynoob.dev`), with its own permissions, logins and sessions. It never touches those of an installed release.
- Keep the path and certificate the same between builds, or macOS forgets the permissions.
- Quit Skynoob before rebuilding.
- `bash dmg.sh` makes a disk image for looking at the installer. It is not notarized.

## Check

`make check` runs the linters, the tests, a release build and a type-check of the trials. Warnings are errors. CI does the same on every push and pull request: the linters on Linux, the rest on GitHub's macOS 27 runner. That runner is a virtual Mac without on-device speech, so the test that needs it is skipped there and timing limits are looser.

The app also has switches for checking by hand:

| Switch | What it does |
| --- | --- |
| `--say "open Notes"` | Runs one typed request for real, then quits |
| `--speak "…"` | Feeds the words in at talking speed, without a microphone |
| `--do JSON` | Replays fixed actions without a model |
| `--probe eyes\|point\|first` | Measures looking and choosing without clicking or typing |
| `--probe race --ledger FILE` | Races two settings on drawn screens. Calls real, paid models |
| `--tune name=value` | Changes one speed setting (`Tuning.swift`) |
| `--stats` | Medians and slowest times of recorded runs |
| `--diagnostics` | Permission states |

## Release

`release.sh` builds from a clean checkout of the last commit on `main`, so uncommitted work cannot be shipped.

1. Raise `CFBundleShortVersionString` in `Info.plist` and push.
2. `bash release.sh` builds, signs, notarizes and staples into `dist/`. It publishes nothing.
3. `bash release.sh --publish` tags the commit and creates a pre-release, which running copies do not see.
4. Try the update from an older copy: `Skynoob.app/Contents/MacOS/Skynoob --update install --tag v<version>`.
5. `bash release.sh --promote` makes it the latest release.

Notarizing needs a saved sign-in: `xcrun notarytool store-credentials skynoob`.

**Updates.** The app replaces itself only when the download is signed by the same developer under the same bundle ID, notarized by Apple, and newer than the running copy. The old copy is put back if the new one cannot go in.

## What was measured

December 2026, on drawn screens with real models. These are **not** live use, and the samples are small. Times are medians.

| Change | Before | After | Runs each |
| --- | --- | --- | --- |
| Decide from the list of controls first: first action, typed | 1409 ms | 628 ms | 28 (27 right in both) |
| The same, simulated speech | 1785 ms | 789 ms | 16 (all right) |
| ChatGPT's fast tier: first action | 1823 ms | 1522 ms | 90 (all right) |
| WebP instead of JPEG: upload | 116–161 ms | 29 ms | 33 (all right) |
| 24 clicks asked for in one reply: whole job | 6.6–14.6 s | 2.5–2.6 s | 3 (all right) |
| Keep what earlier pages showed: finding facts in a feed | 1 of 4 right | 4 of 4 right | 4 |

- The fast tier uses 2.5 times as much of a ChatGPT plan. It can be turned off in **Settings**.
- WebP shortened the upload but showed no gain in the whole request.
- On 53 controls in six real apps, the decision model chose wrongly 0 times from the list and 16 times from the picture. The list was asked about 42 of them.

### Tried and left out

| Idea | Why not |
| --- | --- |
| A live session with a realtime model | About forty times the cost, and it did not look at the picture in the only mode that ran dependably |
| A connection to the writer kept open over WebSocket | Worked, but was no faster |
| An on-device end-of-speech model | On synthetic voices it called 45% of unfinished requests finished |
| Shorter instructions | 107 of 120 right against 111, and no faster |
| Asking before the voice has clearly stopped | An extra click in 1 of 20 runs |
