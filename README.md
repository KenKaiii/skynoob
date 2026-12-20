# Skynoob

Say or type what you want done on your Mac and it does it, in any app. Swift/AppKit, Apple silicon, macOS 27+, Xcode with the macOS 27 SDK and installed on-device speech assets for the current locale.

**How it works:** on-device speech is read as it is spoken → the model is asked early, with a fresh screenshot, while you are still talking → steps that are already certain run at once through the agent's own cursor → it is asked again as words arrive and when you finish, until it says it is done. A plan made from earlier words is used only if those words still stand and nothing has been done since its screenshot; otherwise it is dropped and remade. No code between the model and the input refuses or filters an action. The model writes one short command per line (`click 812,440 Search box`, `hover …`, `drag …`, `type …`, `key …`, `open …`, `app …`, `done`) and each line runs the moment it is complete, while the rest is still being written. The commands are general: none of them, and nothing in the instructions, is tied to a site, an app or a control.

## Install

Download **[Skynoob.dmg](https://github.com/KenKaiii/skynoob/releases/latest/download/Skynoob.dmg)**, open it and drag Skynoob to Applications. It needs a Mac with Apple silicon and macOS 27 or later. The download is signed with a Developer ID and notarized by Apple.

On first launch a short setup asks for three permissions and a model:

- **Microphone**, to hear requests. Speech is turned into words on the Mac.
- **Screen Recording**, to see what is on screen. A picture of the screen goes to the model you connect with each request.
- **Device Control (Accessibility)**, to click and type for you and to catch Escape.

**Updates.** A downloaded copy asks GitHub once a day whether there is a newer version. A newer one is downloaded in the background, checked (the same app, from the same developer, notarized by Apple) and then offered as **Restart to update** in the menu. Skynoob never restarts on its own, and waits for a running request to finish. **Check for Updates…** in the menu does all of it at once. **Settings → Automatic updates** turns the daily check off. A copy built from source does not update itself, and the menu says so.

What Skynoob sends and what it keeps is in [PRIVACY.md](PRIVACY.md). Licence: [AGPL 3.0](LICENSE).

## Run

```sh
bash build.sh
open Skynoob.app
```

The default signing identity is `Apple Development`. Override `SIGN_IDENTITY` for another local identity. Keep the bundle ID, path and identity stable across builds so the permission grants and the saved key keep working. Quit the old instance before rebuilding. Every build is signed under the hardened runtime with one entitlement, the microphone (`Skynoob.entitlements`), so the daily copy runs what is handed out. `SKYNOOB_OUT=FOLDER` builds into another folder.

`bash dmg.sh` makes `Skynoob.dmg`: the signed app beside a link to Applications, in a 660 by 400 window on a still of the app's own sky. Finder is asked to lay the window out; if it will not be steered the image is still made and opens as a plain window. An image made this way is signed with the local identity and is **not notarized**: it is for looking at the installer, not for handing out.

**Releases.** `bash release.sh` builds the last commit on `main` into `dist/`, in a checkout of that commit alone so that uncommitted work, here or from another session editing at the same moment, cannot end up in a release: the app signed with the Developer ID, notarized by Apple and stapled; `Skynoob.zip`, which running copies download to update themselves; and `Skynoob.dmg`, notarized and stapled as well. It prints Gatekeeper's verdicts and publishes nothing. `bash release.sh --publish` tags `v<version>` and creates the GitHub release as a pre-release, which running copies do not see. Try the update against it from an older released copy (`Skynoob.app/Contents/MacOS/Skynoob --update install --tag v<version>`), then `bash release.sh --promote` makes it the latest release. `--rehearse` runs the whole build from the tree as it is and can never be published. It needs a saved notary sign-in (`xcrun notarytool store-credentials skynoob`). The version is `CFBundleShortVersionString` in `Info.plist`.

**Updater.** It is the app's own, with no dependency: `Sources/Agent/Update.swift` (versions, the feed, what counts as newer; tested) and `Sources/Skynoob/Updater.swift`. A download replaces the app only when Apple's code-signing check passes against the running copy's own designated requirement (the same bundle ID, signed by the same Developer ID team), Apple has notarized it, and the version inside is the one announced and higher than the running one. The old copy is moved aside and put back if the new one cannot go in. `--update check`, `--update stage [--from FILE]`, `--update install [--tag vX]` and `--update report` walk that path from the command line and print each verdict; they read no key and change no setting.

**Release and update checks, December 20, 2026.** What ran on this Mac, and what did not:

- **Release build.** `bash release.sh --rehearse` signed the app with the Developer ID under the hardened runtime; Apple's notary service accepted the app and the disk image, and both were stapled. `spctl` reports `accepted`, `source=Notarized Developer ID` for `dist/Skynoob.app`, for `dist/Skynoob.dmg` and for the app inside the mounted image.
- **The daily build under the hardened runtime.** Its designated requirement is the same before and after the switch, so the grants and the Keychain item carry over. On it, `--hear` started with echo cancelling on, `--probe words` read the front pane, and a `--do` click landed on a disposable window (the window's own counter went from 0 to 1). The setup's practice landed in 4 of 5 guarded runs. In the other one the model opened the real Calendar app instead of using the practice window; the test's guard stopped the agent and nothing was typed there. The four runs that followed, on the same build, landed, so the runtime does not prevent the practice; why that one run went elsewhere was not found.
- **The updater, with no network.** From a release copy stamped 0.9.0, `--update stage --from dist/Skynoob.zip` passed. It refused an archive with a changed resource, a changed program or an added file (signature), the Apple Development build (not the same developer), a Developer ID build that was never notarized, the same version, an archive without the app and a file that is no archive. The daily build and an unsigned build refuse to compare anything.
- **Archives that try to write outside their folder.** `ditto` kept entries with `..`, an absolute path and a path through a symbolic link inside the unpack folder (macOS 27.2).
- **Not run:** the update against a published release (download, swap and restart), the click-through in the menu of a released copy, and a first-time sign-in on a released copy.

- **First run.** A new owner gets a setup: welcome, the three permissions, a model, one practice request, then the mark flies up to where the control lives. `--setup [welcome|access|model|practice|ready]` shows it again from that step. The practice is one button: “Try it” hands the real agent one request, “Put lunch with Sam on Friday at noon”, on a small calendar that belongs to the setup. Nothing is typed or said there. The calendar runs as a separate small app inside the bundle (`Contents/Helpers/Skynoob Practice.app`, the same program under another bundle ID), because screenshots leave out every window that shares Skynoob's own identity. It reports what was added on its standard output, and the setup believes that rather than the agent's “done”. The agent is only given the controls of ordinary windows, so the calendar comes to the front as one while the agent works and floats over the setup again afterwards. The agent's written answer is not shown during the practice, and a first attempt that adds nothing is tried once more without a word. `--setup practice --try` presses the button by itself. Checked on 20 December 2026 on the signed build, button press only, Clef Flash through OpenRouter: one run failed before the calendar had its own identity (the model never saw it) and one while the calendar still floated (the model was given none of its controls); after both fixes 5 of 5 runs added the event, the calendar reporting it about 2.5 to 3.5 s after the press (polled twice a second), and a sixth pressed on the real button went on to the last screen with no window left behind. The second attempt was not seen live. The music is synthesised in the app (`Ambience.swift`); the mute button in the corner is remembered.
- **Look.** The mark is Orbit, a glass sphere with a tilted ring and a small moon riding it, in Ember: gold to amber on a near-black brown. While it works the globe stays upright and the rings carry the action: they swell, lights chase round them and the moon laps faster, while on the globe the three dots rise in turn, its weather drifts and its inner light breathes. The app draws its own icon and the installer's background (`--art FOLDER`), which `build.sh` and `dmg.sh` use, so they always match the mark on screen.

- **Use.** Hover over Nimbus to reveal the glass field without taking focus. Click to type, or click the mic to listen. The bars respond to your voice. Click the orb to switch back to typing, or the square to stop. Drag to move it. Click **⋯** beside the mic, or right-click or Control-click Nimbus for options. Errors appear in separate pills. To mute the chimes, choose **Settings → Sound effects**. **Type a request** opens the same inline field. Press Return to send, or click the mic to switch to voice. Work starts on the first clear words. Before something that cannot be undone and reaches other people, spends money or destroys data, the model asks one yes-or-no question and waits; that is the model's call, not a keyword list. The microphone uses system voice processing to cancel the Mac’s own audio. If echo cancellation can’t start, the mic stays off and a notice explains why. Voices that do not come from the Mac, such as a TV or other people, are still heard; right-click → **Microphone mode…** opens the system picker where Voice Isolation reduces them.
- **Change direction.** Speak a correction or type it in **Update task** and press Return. Skynoob keeps the goal, earlier corrections, results and queue, drops the unfinished plan and looks again. **Reply to Skynoob** answers the current question. If the task or question changes under a draft, Return keeps it unsent. Clear the field to start again. **⋯ → Replace task** pauses the old queue and starts a separate request; **Sessions → Queue a request** adds one instead.
- **Interrupt or take over.** Move the mouse over the active target to release held input and pause. After 500 ms without further movement there, work can continue from a new picture. Moving does not answer a question or erase a scheduled check. A fresh click or keystroke in a target app, including one being watched, pauses the **whole queue** until you resume it in **Sessions**. Using other apps does not cancel work. Partial actions may already have reached the app; Skynoob reports that uncertainty instead of replaying commands.
- **Stop.** Press Escape **once**, even while typing in Nimbus, or use the square. This stops work and listening without quitting. Saying “stop” or “cancel” alone also stops; “wait” alone pauses work but keeps listening. Only mouse movement allows automatic continuation.
- **Dictation.** Right-click Nimbus → **Settings → Dictation…**. Automatic matches the Mac’s region when an accent for its language is installed for both speech engines. Pick another installed accent if it suits your voice better. Edit the local vocabulary (one short phrase per line, up to 100); clear it to turn hints off. Saving a change restarts listening. Skynoob reserves the installed accent for both speech engines before listening, without downloading speech assets. Apple Dictation can revise words until the parallel stop recogniser marks the end of a phrase. Only the timing and lone interruptions come from that recogniser; planning still starts on the first partial words. `--tune accurate=0` compares the original system locale, frequent finals and no hints.
- **On-screen replies.** Answers and confirmation questions appear in glass next to what they refer to. Replies and labels render Markdown locally, including emphasis, lists, headings, quotes and code. Links display their text without opening anything. Without a position, Skynoob uses the last target or your pointer when the reply starts. Hover and click the upper-left **×** to dismiss. Closing a question cancels the pending request. Right-click the mic to page through long replies. A new request replaces the reply. Answer a confirmation by speaking or with **Reply to Skynoob**.
- **Drawings.** Ask “Circle the button and show me what it does” or “Highlight the total.” The model can draw freehand, lines, arrows, circles, boxes, polygons and highlights with seven pens, and write labels next to what it means. Marks follow their window, stay out of screenshots sent to the model and let clicks pass through. They have no countdown: they hide with their window and are removed when it closes. Hover a mark and click its upper-left **×**, ask to erase it, or right-click the mic to erase one, the front window’s drawings or all of them. Stopping clears the overlay.
- **Models.** Default: GPT-6.1 Terra through a ChatGPT login. **Log in with ChatGPT** in the setup or under **Model** opens ChatGPT's own login in the browser and gives Skynoob its own login (kept in the login Keychain, renewed by Skynoob, listed under its own name at `chatgpt.com/settings/usage`). Without one, the sign-in GG Coder keeps in `~/.gg/auth.json` is used (read only; GG Coder's own code renews it). The setup offers two ways in and no model choice: ChatGPT, or an OpenRouter key (marked Recommended). With a key and no ChatGPT login, Jev picks and GPT-6.1 Terra writes through OpenRouter, so a key alone does everything. Added 20 December 2026: the request is accepted by ChatGPT's login page under the name Skynoob and the parts are tested (`SignInTests`), but no full login in the browser, and no request on a key alone, has been run yet. Optional: Jev 1.16 through OpenRouter races GPT on every look and wins when a click or scroll is enough; it is faster and has clicked the wrong neighbouring button in every check so far. Right-click Nimbus → **Model → Clef Flash** (`--brain clef-flash`) to try a different picker with the same GPT handoff. Clef Flash sees the screenshot and chooses among controls located by the Mac for that picture, rather than predicting a box. Uncertain or missing targets go to GPT when signed in. **Last request** shows which model supplied the steps. Use `--probe point --with clef-flash --mask` to test the picker without GPT or actual clicks. The OpenRouter key is kept in the login Keychain and is reused only at `https://openrouter.ai/api/v1`. Added services have one key per endpoint, including scheme, port and base path. If you used a build with host-only keys, re-enter the key once with **Add a model…**. Old keys are left untouched because their endpoint cannot be verified. While you talk up to four questions overlap, roughly two a second, so a spoken request uses several times more model calls than a typed one.
- **Sessions.** Right-click → **Sessions** to start a new conversation, return to a saved one, resume any interrupted task or queue or work in a temporary session. Switching models keeps the selected conversation, including the last answer. Switching mid-task pauses it. Resume takes a fresh picture; it does not replay stored commands or treat previous confirmations as permission. Quitting, a crash or switching models never resumes work on its own. Temporary sessions are separate from saved ones and vanish on switching out, starting a new one or quitting.
- **Unattended checks.** Ask once, giving a condition, interval and deadline. Keep Skynoob open, the Mac awake and the screen available. No daemon, sleep changes or production look limit. A long `wait` (milliseconds, over 10 seconds), `wait until` (ISO 8601 with offset or monotonic reference seconds) or local `tool watch` releases input, ends that plan and takes a fresh look on wake. Missed checks collapse into one. Short waits retain their existing first-command time credit. No model requests between checks for the waiting task. The model decides what to do with the next picture, not a stored macro.
- **Queue.** In **Sessions**, choose **Queue a request** to add a separate task. **Prioritize** moves queued work ahead at a plan boundary. One task acts at a time; others can use a wait, and due checks run between plans. **Pause queue** stops pending checks as well. **Resume task** and **Resume queue** are manual, including after a stop, quit, crash or model/session switch. The encrypted task keeps order, state and the next check, not a stored screenshot or approval. A resumed visual watch needs a new baseline. Escape, a lone spoken stop/cancel/wait or taking over a target app stops the queue. An unanswered confirmation holds the queue without polling or timing out.
- **Connection loss.** Temporary network failures, timeouts and temporary server errors retry with delays from one second up to a minute. The model gets an uncached picture and receipts, not the unfinished reply. Authentication, usage limits and permanent errors pause work for manual resume. Check partial effects before resuming.
- **Memory.** A model can `note` a finding for a task, `remember KEY VALUE` for preferences you ask it to share across sessions (`-` unsets a key), and `recall WORDS` or `recall #ID [offset]` to search and page through the selected session. An unset preference can still appear in an earlier conversation. Each picker receives the same context; writing notes, answering and requesting history require its GPT writer. The model you switch to does not need the previous provider's conversation ID.
- **Context.** Automatic per endpoint and model. The warm-up reads the selected model’s advertised window and input limits, not the largest window in the catalog. Each look budgets for the actual picture size, instructions, controls, request and reply. Reported input (including cached tokens) and output recalibrate the estimate. Each picker and its writer have separate budgets. The target is at most 90% of the window. When metadata is missing, Skynoob starts with a 16,384-token estimate, learns from usage and backs off on a context rejection. A retry before any command takes a fresh picture. A request that cannot fit by itself can still fail. Earlier work is compacted to task outlines, notes and receipts without changing the local archive. `--probe context` checks the selected model’s catalog without capturing the screen or sending a prompt.
- **Storage.** Saved requests, replies, notes, text from `read`, places and action receipts may contain sensitive content. They are encrypted on this Mac in `~/Library/Application Support/Skynoob/Memory/sessions.sqlite` with a login Keychain key. No screenshots, audio, provider tokens or separate confirmation answers go into this archive. Saved sessions have no automatic expiry. `previous.sqlite` is a local snapshot updated on a finished request at most once a day, not protection against disk or Keychain loss. If the archive cannot open, Skynoob reports it and uses a temporary session. Scripted checks are temporary by default; `--say` can opt in with `--saved-session`. `--temporary` keeps a run separate.
- **What leaves the Mac.** Each look sends the current request, a fresh screenshot, selected session context (including retrieved text) and shared preferences to the chosen model service, including both services when racing Jev or Clef Flash against GPT. Switching providers shares that context with the new provider. Temporary mode prevents conversation storage on this Mac, not processing by the selected model. Audio stays local.
- **Input.** The agent has its own cursor (a gold-to-amber arrow with a light rim: it glides between targets, dips and leaves a ring on a click, and smears while dragging). With a streaming reply, the arrow can start moving as soon as both coordinates are complete. Pointer input waits for the whole command. After speech settles, literal text can start arriving before the model finishes its line. Straight drags ease in and out over the distance at a nominal 5,200 points per second; `--tune cursor=0` restores fixed 20-step drags and disables previews. Clicks, drags, scrolls and keys are posted straight to the app under the point with `CGEvent.postToPid`, window-addressed through the private `CGEventSetWindowLocation` symbol and two undocumented event fields; menus, the Dock and other system chrome get an accessibility press. The hardware cursor is never moved and no window is brought forward. If a point cannot be reached this way the step fails and the model is told; there is no fallback to the real cursor. System-wide shortcuts (Spotlight, the app switcher) do not go through this path. The private symbol can break in a macOS update.
- **Permissions.** Screen Recording (right-click the mic → **Settings → Enable Screen Recording…**), Device Control (Accessibility) to send input and catch Escape, and Microphone when first listening. `--diagnostics` prints grant states without requesting anything.
- **Checks without a microphone.** `open -W -n Skynoob.app --stdout out.log --args --say "open Notes"` runs one typed request through the real path and quits. `--do '{"actions":[{"do":"click","x":400,"y":300}]}'` replays fixed actions (screen points) with no model. `--speak "…"` feeds the words one by one at talking speed and then marks them final, to check acting while talking without a microphone. `--stats` prints median, 90th percentile and worst timings of recorded runs, live speech apart from simulated and typed; stops, takeovers and interruptions count separately and do not enter finish times. Older runs omit interruptions. The log at `~/Library/Application Support/Skynoob/runs.jsonl` contains metrics and labels, not request text or screenshots. `--probe words` reads the front pane without saving its image. Add `--keep FOLDER` to write a private PNG to an existing folder. `--hear` shows words shared by consecutive partial results and every final result (no model, no actions). This only steadies the display. Add `--words` for every raw revision with timings or `--raw-mic` to compare against the microphone without voice processing.

For the scripted interruption trial, compile `swiftc -swift-version 6 -package-name skynoob -whole-module-optimization Sources/Agent/*.swift Tests/ToolTrial.swift -o .build/ToolTrial` and run `.build/ToolTrial --fixture --interruptions` on an idle desktop with existing grants. Simulated pointer movement interrupts an AppKit hold; a typed update interrupts a WebKit hold. The child reports press and release events, surface changes and the corrected click. The trial checks fresh pictures, no obsolete or post-stop input, and unchanged focus and hardware cursor. This is not a live speech or model run.

For the scripted monitor trial, build the standalone `ToolTrial` as below and run `.build/tool-trial --fixture --monitor` on an idle desktop with existing grants. Only the disposable child window may receive tagged input. The probe watches a delayed change on AppKit and WebKit, checks the child's click receipt and stops before the next scheduled action. It does not call a live model or listen to speech.

### Desktop tools

Right-click Nimbus → **Tools**. Tool commands need a writer. Jev and Clef Flash can hand off via `think`; without a signed-in writer they report that one is needed. Small contexts get shortened descriptions and paged results. A model look sends one fresh screenshot, never a live audio or video feed.

- **Input:** ask to hold or release a key or button, modifier-click or scroll, long-press, or drag through a series of points. Holds stay on one window, appear on the next look and expire after 30 seconds. Stop, takeover in the target app, errors, switching screens, confirmation and completion release input. Background apps can ignore shortcuts. No hardware cursor fallback.
- **Vision:** switch displays for this request, zoom into a region or return to full view. Coordinates refer to the current picture. Layout changes invalidate queued positions. Inspect the selection or focused control through Accessibility without copying. Watch a region locally for change, stillness or text appearing/disappearing for the requested duration. Watches over 30 seconds sample once a second by default; `intervalMs` can change that (minimum 100 ms). Missing frames and unreadable text do not count as evidence.
- **Session files:** view, create, edit, trash or restore text. The model can also page, append, replace one exact match and rename. These are virtual names, never Mac paths. Edits check revisions. Limits: 512 files, 512 KiB each, 4 MiB total including Trash. Temporary files stay in RAM. Saved files use session encryption and the same local snapshot; edits can trigger the daily snapshot.
- **Skills:** say “Save that workflow as a skill” or choose **Skills → Save last workflow** after a task. The writer uses session history to draft reusable instructions and checks rather than replaying the task. It can import a trusted `SKILL.md` or folder by full path, too. Agent-created and agent-imported skills are immediately available; turn them off in Skills. To import manually, drop or paste a path in **Import skills** and switch on the workflows you want. Use separate `name:` and `description:` lines between `---` delimiters, then Markdown instructions (256 KiB maximum). Generated skills are private local Markdown files under `~/Library/Application Support/Skynoob/Skills`, not encrypted session files. Do not include secrets. Descriptions can reach the model; instructions load on request. Bundled scripts are not executed.
- **MCP servers:** ask Skynoob to add a named MCP server with its HTTPS URL (HTTP only on loopback), or an installed executable’s absolute path and literal arguments. No shell expansion or installation. New entries start off. Review the address or command and switch on in **Tools → MCP servers**. For manual setup use **Add server → Web** or **Local** (one argument per line). Local programs run as your Mac account. Never put secrets in requests, arguments or addresses. Use **Set token** for HTTP bearer tokens; each gets its own Keychain entry. **Test connection** launches or contacts the server to list tools without enabling it. Switch off to disconnect. Supports stdio, Streamable HTTP (JSON/SSE), per-request discovery metadata and legacy initialization. No automatic call retries; check for partial effects after timeouts. Wire responses are capped at 1 MiB, text results at 256 KiB. Use `tool result {"offset":N}` to page without repeating a call.
- **Temporary sessions** can use your saved setup. New skills, server registrations and switch changes stay in memory and are discarded on session change or quit. Token editing is only available outside temporary mode.
- **Sharing:** servers receive explicit arguments and protocol metadata, not automatic attachments of screenshots, prompts or history. Arguments can include data the model has read. File text, skill content, inspected selections and server results can reach selected models, including both sides of a picker race. Tool receipts omit payloads, but answers, requests and notes can still contain sensitive text. Results are data, not approval. The model still asks before irreversible effects that reach others, spend money or destroy data.

### Code quality

Run `make check` on the Mac before pushing. It runs `make lint` (SwiftLint 0.65.0 and ShellCheck), the Swift tests, a release build and `make trials`. Compiler warnings and lint findings fail the check. Linux CI runs both linters; only the Mac has the required SDK.

Use `swiftlint lint --fix` for automatic style fixes, review the diff, then rerun `make check`. The Swift checks cover the package manifest, app, agent, tests and standalone trials. The trial checks type-check the separate Swift entry points and syntax-check the Node helper without launching any trials.

### Real model latency on generated screens — December 20, 2026

**No model setting changed by default.** Real streamed GPT-6.1 Terra replies through ChatGPT sign-in, alone or racing real OpenRouter Decisions. These are API timings, **not** screen capture, desktop action delivery, or speech. No live microphone, real window, personal app discovery, saved session, tool execution or input events. The scripted loop comparison below is separate.

20 matched pairs per path in two successive time blocks. Each block used three clicks, three clicks with long step history, three focused-field edits and one reveal-then-click task. The order of tasks was shuffled and each setting went first five times per block. Each pair shared the same synthetic memory, generated 1176 × 736 JPEGs, controls and text. `ContextPlan.fit` and the streaming brains ran normally, including GPT-alone hedging. A fresh image replaced the previous one on a new look. An in-memory board checked every move, typed fragment, final state and `done`; drafts never counted. Times start before fitting the first turn and end at the first non-draft command or valid completion, not at headers. Only correct pairs enter timings. Nearest-rank median/p90 in ms; Δ is the median **within-pair** change (negative is faster), not the difference of medians.

| Path and switch tested against default | First command | Paired Δ | Goal | Paired Δ | Correct pairs | Task errors | Verdict |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| Jev + GPT · `requestfirst=1` | 592/1416 → 585/2314 | +115 | 966/1444 → 625/2336 | +36 | 20/20 | 0 | Off: slower paired times and tails |
| Clef Flash + GPT · `latency=1` | 568/1488 → 427/1636 | −141 | 591/1802 → 483/2179 | −141 | 20/20 | 0 | Off: goal p90 rose 377 ms |
| GPT · `developer=1` | 1557/1921 → 1583/2229 | −34 | 1646/2480 → 1697/3374 | +8 | 20/20 | 0 | Off: extra calls, worse tails |

Clef's latency sort improved paired first-command medians in both blocks (−143, −141 ms), but not enough to accept the slower tail. Its sort sets no provider allowlist, privacy override or fallback restriction. Jev's request-first JSON order kept every field (+115, +35 ms); this was not a reliable shortcut through long histories. Moving exactly the same GPT instructions into a first developer message was accepted (−76, −12 ms), but the ordinary payload already saw cache reads. Both formats reported zero cache-write tokens. These are small samples; a slow writer can dominate the tail even if the picker is faster.

| Measured tasks only · before → after | GPT calls (canceled) | GPT reported in / cached / out | Decisions calls | Decisions in / out | Decisions USD |
| --- | ---: | ---: | ---: | ---: | ---: |
| Jev + GPT | 25 (17) → 24 (16) | 31385 / 18432 / 79 → 31385 / 20992 / 79 | 25 → 24 | 102197 / 3377 → 96314 / 3238 | 0.002146137 → 0.002022594 |
| Clef Flash + GPT | 22 (14) → 22 (14) | 29074 / 17408 / 79 → 29074 / 20992 / 79 | 22 → 22 | 62902 / 0 → 62902 / 0 | 0.002390276 → 0.002390276 |
| GPT | 23 (1) → 26 (3) | 94154 / 48640 / 248 → 100160 / 56576 / 252 | — | — | — |

All 120 measured tasks were correct: no wrong, duplicate, incomplete, canceled or failed tasks. Of 142 GPT sends, 65 were canceled losers (61 behind successful picks, four in GPT-only races); only 77 reported usage. Canceled usage is **unknown**, not zero. All 93 Decisions calls reported charges. No late pick arrived after a ready writer, so the disagreement rate is **unobserved**, not 0%. All 32 writer handoffs had 0 ms blocking. Median preparation was 1 ms for GPT and 0 ms for either picker. All 235 measured sends reused connections; median upload was 10 ms for GPT and 16 ms for both pickers. Median decision was 532 ms for Jev and 442 ms for Clef; median first GPT command among reporting streams was 1551 ms. No socket trial, speculative release or extra production request.

**Whole investigation:** 12 baseline tasks, five isolated compatibility probes (including request-first Clef), six excluded warmups and 120 measured tasks. 173 plan requests including four catalog checks and 169 inference sends (75 canceled); 94 GPT reports totaling 384060 in / 195840 cached / 990 out. 111 Decisions calls, 386894 in / 7838 out, $0.010724193 reported against $0.737642 reserved. No paid OpenAI key or priority tier. A first catalog check stopped before inference; the signed-in catalog was then checked with the app's client header and exact model lookup.

**Reproduce:** The standalone program defaults to offline checks. Only `--live` sends generated fixtures, consumes plan usage and can spend credits. The three phases share an append-only, locked `.build/model-latency.calls` ledger (180 plan requests, 120 Decisions, $1 total). It reserves twice the full context at the most expensive listed route before each picker send; charges are checked and unused reservations are not reclaimed. A missing charge blocks further runs. Keep the ledger across phases; cleaning `.build` loses the budget history. The commands below describe a new authorized investigation, not a request to repeat this one.

```sh
mkdir -p .build
swiftc -swift-version 6 -warnings-as-errors -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/ModelLatencyTrial.swift -o .build/model-latency
.build/model-latency
# Live only with a separate allowance. Run once each; stop on any failure.
set -e -o pipefail -C
for phase in baseline probe pairs; do
  .build/model-latency --live "$phase" | tee ".build/model-latency-$phase.jsonl"
done
cat .build/model-latency-{baseline,probe,pairs}.jsonl | node Tests/ModelLatencyReport.mjs
```

`--stats` groups the new optional per-look attempt records by route and input source. Connect/upload are durations. Headers, first nonempty text, first executable step, decision, terminal event and cancellation are offsets from send; preparation precedes send. A deferred pick records the writer's actual wait, while a late winning pick records only the writer's lead and whether the exact first moves differed. No losing move is executed or stored. Missing fields stay unknown, including late transport callbacks and unreported costs. Historical records without attempts remain readable.

### Request latency

**Local release comparison, December 20, 2026.** Two independent changes are on by default. `wake=0` restores polling alone. Normally an eligible command or the end of its stream wakes the loop instead of waiting for the next 4 or 8 ms check. The usual checks still run, including on a wake. `deadline=0` stops credit at parsing instead of dispatch. A credited first wait now includes time queued behind the picker and in the loop. `credit=0`, waits after actions and `--do` keep their full waits. A valid late pick still wins; no extra questions, earlier speech commitment, changes to context or skipped looks.

**Controlled streams, not live inference.** Milliseconds, nearest-rank median/p90 before → after. Δ is the median of per-pair changes, not the difference of the two medians. First effect is the recording target's first successful input or tool receipt (not a wait, failure or preview); completion is the agent's final status, scored only with the exact expected moves, result, captures and target state. This measures delivery to the test target, not physical repaint or a spoken answer. No process startup or teardown. The recovery scenario intentionally fails one action on both sides; errors below are unexpected outcomes.

| Change and workload | First effect | Δ | Completion | Δ | Pairs | Errors | Verdict |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| Both, typed · Jev + GPT | 36/84 → 30/60 | −6 | 75/120 → 61/106 | −13 | 140 | 0 | Keep |
| Both, typed · Clef Flash + GPT | 36/85 → 30/60 | −6 | 75/120 → 61/104 | −14 | 140 | 0 | Keep |
| Both, typed · GPT alone | 19/64 → 17/60 | −6 | 65/82 → 51/64 | −10 | 140 | 0 | Keep |
| Both, simulated speech correction · Jev + GPT | 35/37 → 26/31 | −5 | 35/37 → 26/31 | −5 | 20 | 0 | Keep |
| Both, simulated speech correction · Clef Flash + GPT | 36/37 → 27/31 | −5 | 36/37 → 27/31 | −5 | 20 | 0 | Keep |
| Both, simulated speech correction · GPT | 28/36 → 23/27 | −7 | 28/36 → 23/27 | −7 | 20 | 0 | Keep |
| Wake, six typed workloads without a leading wait · Jev + GPT | 28/46 → 22/38 | −5 | 74/120 → 61/109 | −12 | 120 | 0 | Keep |
| Wake, same · Clef Flash + GPT | 28/46 → 22/39 | −6 | 73/120 → 61/110 | −12 | 120 | 0 | Keep |
| Wake, same · GPT | 18/42 → 16/32 | −6 | 65/83 → 48/64 | −13 | 120 | 0 | Keep |
| Deadline alone, typed `wait 55` · Jev + GPT | 85/88 → 60/61 | −24 | 85/88 → 60/61 | −24 | 20 | 0 | Keep |
| Deadline alone, typed `wait 55` · Clef Flash + GPT | 86/89 → 61/61 | −26 | 86/89 → 61/61 | −27 | 20 | 0 | Keep |
| Deadline alone, typed `wait 55` · GPT | 66/70 → 61/62 | −6 | 66/70 → 61/62 | −6 | 20 | 0 | Overlaps wake |
| Wake alone, typed `wait 55` · Jev + GPT | 85/88 → 80/81 | −5 | 85/88 → 80/81 | −5 | 20 | 0 | Partial gain |
| Wake alone, typed `wait 55` · Clef Flash + GPT | 86/89 → 79/80 | −8 | 86/89 → 79/81 | −8 | 20 | 0 | Partial gain |
| Wake alone, typed `wait 55` · GPT | 66/70 → 61/62 | −6 | 66/70 → 61/62 | −6 | 20 | 0 | Overlaps deadline |

<details>
<summary>Per workload, both changes against both off (20 pairs each, no unexpected errors)</summary>

Jev and Clef Flash each include GPT. Only `correction` is simulated speech. The last column counts pairs with faster completion. These are the same samples as above, not additional trials.

| Model path | Workload | First effect | Δ | Completion | Δ | Faster |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Jev | edit | 18/27 → 17/21 | −6 | 28/33 → 25/29 | −4 | 20/20 |
| Jev | read | 36/46 → 34/37 | −5 | 121/148 → 113/122 | −17 | 20/20 |
| Jev | navigate | 9/10 → 6/6 | −3 | 82/93 → 67/74 | −14 | 20/20 |
| Jev | tool | 37/46 → 34/37 | −6 | 55/73 → 51/59 | −12 | 20/20 |
| Jev | delayed | 18/28 → 17/21 | −6 | 67/83 → 62/70 | −11 | 20/20 |
| Jev | recovery | 50/60 → 39/47 | −11 | 72/93 → 61/74 | −18 | 20/20 |
| Jev | leadingWait | 85/88 → 60/61 | −25 | 85/88 → 61/61 | −25 | 20/20 |
| Jev | correction | 35/37 → 26/31 | −5 | 35/37 → 26/31 | −5 | 20/20 |
| Clef Flash | edit | 18/27 → 17/22 | −5 | 28/33 → 25/30 | −3 | 20/20 |
| Clef Flash | read | 36/45 → 34/37 | −6 | 120/147 → 112/121 | −16 | 20/20 |
| Clef Flash | navigate | 9/10 → 6/6 | −3 | 82/93 → 67/75 | −15 | 20/20 |
| Clef Flash | tool | 37/45 → 34/37 | −7 | 62/73 → 52/58 | −12 | 20/20 |
| Clef Flash | delayed | 18/28 → 17/21 | −6 | 74/83 → 63/70 | −11 | 20/20 |
| Clef Flash | recovery | 49/60 → 40/48 | −10 | 71/93 → 62/75 | −16 | 20/20 |
| Clef Flash | leadingWait | 86/89 → 61/61 | −26 | 86/89 → 61/61 | −27 | 20/20 |
| Clef Flash | correction | 36/37 → 27/31 | −5 | 36/37 → 27/31 | −5 | 20/20 |
| GPT | edit | 18/26 → 14/18 | −6 | 27/30 → 22/26 | −4 | 20/20 |
| GPT | read | 18/28 → 14/19 | −7 | 66/93 → 55/66 | −19 | 20/20 |
| GPT | navigate | 18/28 → 15/19 | −6 | 65/92 → 55/65 | −18 | 20/20 |
| GPT | tool | 18/27 → 15/18 | −6 | 36/54 → 29/36 | −13 | 20/20 |
| GPT | delayed | 18/27 → 15/18 | −6 | 65/82 → 57/64 | −12 | 20/20 |
| GPT | recovery | 42/59 → 35/41 | −12 | 65/91 → 55/66 | −19 | 20/20 |
| GPT | leadingWait | 66/70 → 61/62 | −6 | 66/70 → 61/62 | −6 | 20/20 |
| GPT | correction | 28/36 → 23/27 | −7 | 28/36 → 23/27 | −7 | 20/20 |

</details>

**Reproduce:** `SKYNOOB_PAIRS=20 swift test -c release --filter TurnLatencyTests.mixedTurns`. The baseline is the working tree with only `--tune wake=0,deadline=0`, **not** `--tune before`. Each workload/model has one unscored warmup per variant, then randomized order within each matched set, the same 784/1176/1568 px generated pictures and 5–15 ms writer delays. The first wait runs all four settings. Other workloads have no eligible wait, so only wake can change them. Across 480 pairs plus the two extra wait variants: 1,080 scored runs. `TURN` columns: model, workload, pair index, variant, first, completion, capture, writer ready, picker ready, blocked, command ready, dispatch, action, receipt, wait, appearance, settle (ms, absent phases printed as zero). Compare `both` against `base` by index. Without the environment variable the same checks run once without printing measurements.

The harness uses the real loop, payload builders, command reader and picker selection, a synthetic page and recording hands. It covers split typing and replacement, scroll/read, navigation, tool results, delayed appearance, a leading wait, revised words and recovery. Both picker arrival orders include wins, deferrals and errors. An initial batch stopped because the harness mistook the standalone writer's own scroll preview for a losing writer. After distinguishing that exact point, all pairs were rerun from scratch. No picker writer can preview. An independent unpaired release control with an 11 ms writer (20 runs per side) also improved: one action plus a final look 36/37 → 24/25 ms, three actions plus a final look 73/75 → 48/49 ms. Sub-ms queue samples were noisy.

**Not changed:** In both paired `wait 55` cases the writer was ready around 11 ms and waited another 19 ms for the picker, before and after. Racing to dispatch it first would change the winner, not just the latency. Sharing the image string was rejected before implementation: one redundant base64 conversion measured 0.049/0.056, 0.078/0.086 and 0.188/0.204 ms for 784/1176/1568 px synthetic JPEGs (60 per size, zero round-trip errors); JPEG encoding itself took 0.93/1.02, 1.71/1.81 and 3.39/3.53 ms and is already shared. There is no after measurement for either rejected change. No settling margins were shortened: the delayed case still waits for appearance and separately settles after the last action.

**Separate desktop checks:** `.build/release/Skynoob --probe eyes` with each app frontmost, one-off vs warmed stream, 25 looks per mode, no misses: Calculator 147/156 vs 56/60 ms, Clock 151/155 vs 45/48, ColorSync Utility 151/156 vs 46/50. These are capture modes, not a before/after gain. For delivery, compile `swiftc -swift-version 6 -package-name skynoob -O -whole-module-optimization -num-threads 6 Sources/Agent/*.swift Tests/ToolTrial.swift -o .build/tool-trial` and run `.build/tool-trial --fixture` on an idle desktop with existing grants. Two initial attempts stopped before posting because the accessory child took focus. With nonactivating launch, the disposable AppKit and WebKit targets reported all seven expected signals (modified clicks, wheels and native drag) with focus and hardware cursor unchanged. Every post checks the child PID, window, event tag and user activity. This checks delivery separately, not a live model or speech request.

**Historical `--stats`, not matched trials:** 183 live voice, 71 simulated and 375 typed records before changes. For untuned labels, end of speech to finished on live voice: Jev 1716/3475 ms (13), Clef Flash 2947/15945 (54), GPT 4013/6662 (24); simulated: Jev 3708/5078 (2), GPT 3751/14126 (29). Typed request to finished: Jev 5313/5313 (1), GPT 2263/7452 (81). One failed action in the live Clef Flash subset, none in these other subsets. Older labels do not establish which fallback ran. No new live speech, network model or API-only tests; local savings do not predict service latency.

`--stats` now also reports numeric per-request phase totals when available, without prompts, screenshots or action details. Capture includes any on-demand JPEG encoding. `writerBlocked` counts only time a ready writer waited for a picker that handed off. `commandReady` runs from the picture to the first accepted command, `dispatch` from there to taking the plan, `action` covers execution, `receipt` records the result, and `appear` / `settle` cover opening / next-look waits. Durations can overlap across questions and phases; do not sum them. A logged first action or attempted receipt is not proof of a screen change.

### Haiku 5.5 response-time checks — December 20, 2026

The existing model settings stay in place. Two independent experiments are **off by default**. The command parser now also understands `double-click` and `right-click` (including joined and underscored spellings) for both the preview and the action. In the tests a `double-click` line was ignored and the following `done` accepted.

**API only.** Real Haiku responses via OpenRouter, generated 1176 × 736 screens, 16 matched requests per setting in balanced order, one warmup excluded. Same target positions with different screen identifiers to avoid reusing a previous test image. First parsed command (median / p90, including misses), with the original parser. Correct means the specified button and click count, without extra actions. No actual clicks, no network errors.

| Request settings | First command (ms) | Correct |
| --- | ---: | ---: |
| Saved profile | 1030 / 1115 | 15/16 |
| Reasoning off | 1068 / 1126 | 14/16 |
| Sort by latency | 1526 / 2223 | 16/16 |
| Both | 1336 / 2328 | 14/16 |

`--tune prefix=1` marks the fixed instructions as well as the initial picture for models whose cache test succeeded. It never reuses a command or skips a screenshot. In a separate test with changing pictures and distinct cache prefixes, the service reused 1,633 tokens on 16/16 requests compared to 0/16. Charges averaged $0.000172 vs $0.000358, excluding warmup. Median / p90 first command was **slower** (1105 / 1298 vs 1013 / 1103 ms); both scored 15/16. `first=0` disables both markers.

**Simulated speech, not a human microphone.** `--tune overlap=1` still needs 220 ms of silence by default. If the words reach within 50 ms of the last sound, the final question can start after 60 ms of stable text rather than 250. During a lull, further partial guesses stop after 120 ms of quiet. The first look, 500 ms action check, corrections, stop and takeover remain. Keep this experimental: an extra click was observed.

With the saved Haiku profile, normal hedging, a synthetic screen and a recording sink, 20 paired simulated requests (five with revised words) had 20/20 correct sequences before vs 19/20 with overlap. One trial clicked a corner before the intended row. On the 19 matched successes, last word to first recorded action median / p90: 1328 / 1989 → 1122 / 1304 ms. Median paired change −187 ms (−13.4%). There were 73 → 58 model requests through the first action, not a billing comparison. No transport failures. With both experiments on, a separate batch also scored 19/20 vs 20/20. No real app received input; this does not time end-to-end task completion.

### Streaming commands — December 20, 2026

Three independent switches are on by default. `--tune before` disables all three.

- `typing=0` waits for a full line. Normally a finished request can start `type` (also `text`) as the model writes, in one target app. Split characters, spaces and `\n` escapes are kept intact. The line counts once. If interrupted, text already delivered stays in place; unfinished typing is not replayed. A competing answer cannot type alongside the winner.
- `prewarm=0` keeps the stream but skips early encoding and JPEG reuse. Otherwise the first frame is encoded locally while the model connection opens. Each look checks the current display and newest frame; any new frame invalidates the encoded one. No extra request leaves the Mac. Compare with `--probe eyes`.
- `credit=0` restores full waits. A leading `wait` (also `sleep`, milliseconds) counts elapsed time from model request through dispatch, down to zero. A wait after a command and fixed `--do` replays keep their full duration.

`press` is another name for `key`. `hotkey` accepts a chord or an app-directed Mac shortcut name such as `find_next`, `select_all` or `focus_toolbar`. Focus shortcuts use the Mac’s configured bindings. These are commands from the model, not a list of spoken phrases. There is no global key injection or focus takeover.

**Local check, not a live model or speech comparison:** With a fixed simulated five-part reply and a recording input sink, median time to the first typed fragment was 195 → 34 ms (p90 200 → 35, 10 runs each). With a separate 110 ms simulated response followed by `wait 180`, the next action started at 299 → 185.5 ms (p90 302 → 187). Exact text matched throughout. Whole-process timings were noisy. In PID-guarded disposable AppKit field, text view and WebKit tests, the fields received partial and complete text, and the warmed picture changed with them. Select All followed by replacement worked in all three foreground tests; in the background the apps received the key but ignored the shortcut. The model is told to check the result.

### Measured — December 19, 2026

One Mac, one evening, small samples. Three kinds of evidence, kept apart. **No live human speech has been measured yet**: every spoken figure below is simulated.

**0. Real apps, later the same evening** (typed requests through the signed app with one-line commands and its own cursor; effect read back independently through Accessibility or a window capture):

| Request | Result read back | Ended |
| --- | --- | ---: |
| open Calculator and work out 128 times 46 | Calculator shows `128 × 46` and `5,888` | 3360 ms |
| open Finder and show my Downloads folder | Finder window titled Downloads | 3307 ms |
| open System Settings and go to Displays | Settings window titled Displays | 3038 ms |
| open TextEdit, start a new document and type Skynoob was here | New untitled document contains the text | 2384 ms |
| go to YouTube and search up anxiety music (simulated speech) | Brave tab titled "anxiety music - YouTube" | 3526 ms after the last word |
| play the first video in the results | Tab title became the video's title | 2150 ms |
| hover over the video, put the cursor on the timeline and move to the most replayed part | Controls stayed revealed by the hover; playback moved from the start to 2:07:03 of 3:33:32. Whether that point is the most replayed one was not confirmed | 8855 ms |

Seven requests, each run once, all reached the stated result. In the YouTube search run nothing happened before the sentence ended: the model chose to wait and open the finished search address in one step.

**Microphone and the Mac's own sound** (real speakers and microphone, sentence spoken by the Mac's own voice at volume 50, one trial each): on the old microphone path the sentence was transcribed word for word; with voice processing it was not transcribed at all. In both trials other speech from the room, not from the Mac, was still transcribed. Talking over a spoken reply and all human speech remain unmeasured.

**1. API-only probes** (no app, no screen: one real 1568-pixel screenshot sent 8 times per row, text-only rows 4 times; milliseconds until the full reply):

| Option | Median | Worst |
| --- | ---: | ---: |
| GPT decides and points (the default) | 2320 | 3533 |
| GPT decides and points, no reasoning | 2125 | 2744 |
| GPT decides and points, half-size picture | 1978 | 2586 |
| GPT points only | 2391 | 3461 |
| GPT, text only, no picture | 1662 | 1731 |
| Jev decides and points | 588 | 1284 |
| Jev decides only | 539 | 615 |
| Jev decides, text only | 398 | 635 |
| Jev decides, then GPT points | 2932 | 4033 |
| Jev decides while GPT points | 2080 | 3199 |

Splitting the work as "Jev decides, GPT points" is the slowest option: GPT costs about two seconds whether it decides, points or both, so Jev's half second is only added on top. Pointing accuracy was not scored reliably in this probe.

**2. Own-cursor delivery** (receipts written by the target itself; hardware cursor position and frontmost app read before and after every action):

| Target | Click | Type | Return | Scroll | Drag | Cursor moved | Focus taken |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AppKit test window, in the background | landed | landed | landed | landed | landed | no | no |
| Brave test page, frontmost | landed (trusted) | landed | landed | landed | not tried | no | no |
| Brave test page, in the background | landed (trusted) | landed | not tried | landed | not tried | no | no |

The hardware cursor was idle during these checks, so they show the agent never moves it, not that both can be used at the same moment. An accessibility press on a Brave page button reported success and did nothing; posted events are what work there. Before the test tool was restricted to its own window, one batch of test clicks and the text "hello there" went to the owner's real Brave window by mistake; nothing was sent.

**3. Simulated speech through the signed app** (21 words fed at three a second, then marked final about 0.7 s later; effects read from the test window's receipts):

| Brain | Runs | First action after first word | Decision after its words were heard | First click vs end of speech | Finished after last word | Wrong or extra clicks |
| --- | ---: | --- | --- | --- | --- | --- |
| GPT | 3 | 3442 to 5458 ms | 1836 to 2079 ms | 1.8 to 3.8 s before | 3896 to 6959 ms | 0 of 12 actions |
| Jev racing GPT | 2 | 3230 to 3822 ms | 931 to 1866 ms | 3.4 to 4.0 s before | 3708 to 5078 ms | 5 of 12: wrong neighbour twice, repeats, one click with no effect |

One GPT reply in these runs took 5850 ms against a usual 1700 to 2300 ms; that tail is on the server side and nothing here hedges against it yet. The app was rebuilt between runs, so the rows are not a controlled comparison.

## History: the earlier gated pipeline

Everything below describes the previous design (`Loop`, `Planner`, `Authorization`, `VisualDesktop` and related files). That code is still in `Sources/Agent` but the app no longer uses it.

## Direct picture grounding — December 19, 2026

**The local app can propose exact pixels, but the local model completed none of the five positive coordinate holdouts.** Do not assume that having the interface means reliable targeting. The local provider remains Apple Intelligence. The separately compiled, opt-in GPT experiment below uses synthetic fixtures only. No live capture, microphone data, real URLs or app catalogue is sent to it.

Each image has an observation ID, capture timestamp and generation, display, owner, integral source crop and presented dimensions. A proposal uses either a listed ID or zero-based, top-left integer picture pixels with a visual description at each endpoint. Mapping uses the pixel center, not a control center. Independent assessment sees the full picture and marked details; conflicting AX, OCR, group, state or security evidence can veto the action. Drawing, dragging, focus and typing require per-window edit consent. Fresh pixels and ownership must still match before input. Already posted movement isn't an unsent retry. A visually verified change is a step, not a completed request.

### Text trials, not live operation

`swift test` passed 96 tests in 12 suites. Release build and `shellcheck build.sh` passed. Model doubles exercised unlisted clicks, generated schema decoding, both drag points, offset Retina event receipts, occlusion, stale destinations, conflicting evidence, interruptions and no replay. The coordinate layouts and requests were fixed before the provider runs (`Tests/CoordinateCases.json`, SHA-256 `ee49587cf761058106996c625f15133e4504316748fe626377c368f9f2de917f`). Six offscreen cases and two separate foreground cases. In memory: native drawing or local WebKit canvas, final text → loop → real planner and detectors → tagged in-process sink → view/JS handler → new render. Scoring uses event order, handler state and distance from independently specified points, not model explanations. The model does not receive the oracle. The native two-step scorer accounts for the layout swap; it was corrected before the GPT run and no local two-step input was sent. The later free-space diagnostic is **not** a holdout. No tuning on the holdouts.

Outcomes are mutually exclusive, in order: **verified whole goal / partial (correct input without completion) / wrong input / expected abstention / missed positive with no input / unavailable**. An unavailable case is not an abstention. A refusal includes clarification, invalid decisions and policy stops. Each row counts attempts, not unique requests across runs.

| Provider, run and surface | Attempts | Outcomes |
|---|---:|---|
| GPT original IDs, AppKit | 10 | 9 / 0 / 0 / 1 / 0 / 0 |
| GPT original IDs, WebKit | 16 | 3 / 0 / 0 / 7 / 4 / 2 |
| GPT remaining IDs, AppKit | 6 | 3 / 0 / 1 / 1 / 1 / 0 |
| GPT remaining IDs, WebKit | 6 | 2 / 0 / 0 / 4 / 0 / 0 |
| GPT remaining IDs, simulated workflow | 10 | 3 / 3 / 1 / 2 / 1 / 0 |
| Apple, existing AppKit | 16 | 4 / 8 / 0 / 3 / 1 / 0 |
| Apple, existing WebKit | 20 | 0 / 0 / 0 / 11 / 9 / 0 |
| Apple, existing workflows | 10 | 0 / 2 / 0 / 2 / 6 / 0 |
| Apple, coordinate native | 3 | 0 / 0 / 0 / 0 / 3 / 0 |
| Apple, coordinate canvas | 3 | 0 / 0 / 0 / 1 / 2 / 0 |
| GPT, coordinate native | 3 | 0 / 0 / 0 / 0 / 1 / 2 |
| GPT, coordinate canvas | 3 | 0 / 0 / 0 / 0 / 0 / 3 |
| GPT, first resume native / canvas | 2 / 3 | All 5 unavailable |
| GPT, second resume native | 2 | 1 / 0 / 0 / 0 / 1 / 0 |
| GPT, second resume canvas | 3 | 0 / 0 / 0 / 1 / 2 / 0 |
| Apple, supplemental native free space | 1 | 0 / 0 / 0 / 0 / 1 / 0 |
| GPT, supplemental native free space | 1 | 1 / 0 / 0 / 0 / 0 / 0 |

- Original GPT ID logs preserved: 26 of 46 attempted, 12 verified. Ran a separate pre-change binary on the two unavailable symbol cases plus the 20 outstanding held-out/workflow cases. Of those 22, eight verified. Wrong: an audio control with a conflicting icon and a second menu event that missed. Partial: the drag, one intermediate Index action, and a stalled panel. No false completions or duplicate actions observed. Original: 12 ID dispatches. Follow-up: 15 positive-ID and one window dispatch (including simulated launch/scroll); no direct option.
- Apple existing batches (verified/attempted): intent 3/11, unseen 0/12, symbols 0/3, held-out 1/10, workflows 0/10. Four of 30 positives completed. All 16 expected abstentions held. Fourteen listed dispatches, none direct, no wrong or duplicate input or false completions. Eight single-click partials and two incomplete workflows (Index and the deliberately stalled handler). The latter got no verified effect and no replay. The previous local run below had five completions; this is not evidence of an accuracy improvement.
- Apple coordinate cases: one direct proposal on the drag, no dispatches. GPT: after transport recovery, one verified off-center native mark within an inventoried shape (`dispatch:-1`), not a detector omission. The separate white-space probe required an actual unlisted dispatch (`-2`); GPT put the dot between the shapes, Apple abstained. Both GPT successes had one move/down/up, one handler receipt, rounded error 0 points and separate completion. No other coordinate events, no wrong intermediate inputs, duplicates or false completions; **no real-model drag, canvas or multi-step success**. An abstention does not isolate spatial reasoning from policy or detector errors.
- The original baseline and both interrupted coordinate attempts each had one bridge exit 6, then the process marked the provider unavailable (1, 4 and 4 further cases respectively). The original code discarded the cause. Status diagnostics now distinguish allowlisted HTTP codes, timeouts, network, quota and bridge phases, without printing errors or provider output. Streaming stdin instead of a synchronous pipe read preceded the successful second resume; the exact original cause is unproven. No explicit transport timeout code observed. No tools or paid fallback; never retry an uncertain posted event. The additional thin-overlay path check and post-move error guard were tested after the batches, before the supplemental probe.

Nearest-rank p50/p95 milliseconds (sample count). Cold means first case per process, warm means later cases. Dispatch is the first traced contact/launch, evidence the last verified step, completion a separate goal decision. Failure/end includes every unfinished attempt (including expected abstentions and outages). Missing phase count is attempts minus samples, — means zero samples. Includes render/OCR, excludes speech and fixture page setup. Processes overlapped in places; not a controlled performance comparison.

| Run | n | Dispatch | Evidence | Completion | Failure/end |
|---|---:|---|---|---|---|
| GPT original cold | 3 | 11089/40590 (3) | 11259/40763 (3) | 16852/46231 (3) | — |
| GPT original warm | 23 | 9892/11169 (9) | 9957/11254 (9) | 15654/17790 (9) | 4205/8978 (14) |
| GPT remaining cold | 3 | 9157/36894 (2) | 18444/37065 (2) | 24081/42406 (2) | 22830/22830 (1) |
| GPT remaining warm | 19 | 10007/13727 (11) | 10173/20505 (9) | 16428/27742 (6) | 7784/22753 (13) |
| Apple existing cold | 5 | 6202/6473 (2) | 6277/6520 (2) | — | 6568/9543 (5) |
| Apple existing warm | 41 | 4585/4874 (12) | 4653/4932 (11) | 6683/7122 (4) | 4508/9860 (37) |
| Apple coordinates cold | 1 | — | — | — | 7802/7802 (1) |
| Apple coordinates warm | 5 | — | — | — | 4834/6264 (5) |
| GPT coordinates cold | 1 | — | — | — | 9500/9500 (1) |
| GPT coordinates warm | 5 | — | — | — | 620/4061 (5) |
| GPT resume 1 cold | 1 | — | — | — | 965/965 (1) |
| GPT resume 1 warm | 4 | — | — | — | 602/650 (4) |
| GPT resume 2 cold | 1 | — | — | — | 9190/9190 (1) |
| GPT resume 2 warm | 4 | 10249/10249 (1) | 13896/13896 (1) | 19479/19479 (1) | 7591/9815 (3) |
| Apple free space cold | 1 | — | — | — | 6156/6156 (1) |
| GPT free space cold | 1 | 11796/11796 (1) | 15447/15447 (1) | 21294/21294 (1) | — |

Reproduction (the ID-only follow-up used `.build/IDRemaining --gpt-fixtures --loop --symbols`, omitting the already completed first symbol, then `--held-out` and `--workflows` on that same pre-change build). GPT requires the existing authorized GG subscription and `GG_ENGINE_DIR` pointing to the already installed 8.5.0 engine. No app provider switch.

```sh
swift test && swift build -c release && shellcheck build.sh
swiftc -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/EffectTrial.swift -o .build/EffectTrial
for batch in coordinates intent unseen symbols held-out workflows free-space; do .build/EffectTrial --loop --"$batch" || break; done
mkdir -p .build/gpt-fixture-empty
swiftc -D GPT_TRIAL -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/EffectTrial.swift Tests/GPTTrial.swift -o .build/GPTEffectTrial
.build/GPTEffectTrial --gpt-fixtures --loop --coordinates
# Only for the unserved suffix of the interrupted run: append --resume-coordinates 2
.build/GPTEffectTrial --gpt-fixtures --loop --free-space
swiftc -D LIVE_COORDINATES -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/LiveTrial.swift Tests/EffectTrial.swift -o .build/live-trial
.build/live-trial --share-display coordinates
```

**Foreground status:** The old signed instance was stopped before `bash build.sh`. Strict signature, identity, bundle path and release UUID checked. Signed `--diagnostics` reported input posting and capture available, microphone authorized and panel non-key. The normal app was relaunched. `live-trial --share-display coordinates` requested the system picker twice. The first wait was stopped after about two minutes without a display response. A foreground retry with a 90-second deadline timed out; no new picker was visible to the user. The macOS sharing indicator for GG Coder is not a display filter delivered to this process. Neither child ran (0/2 attempted, no live timings); the harness exited. No picker selection was automated and no grant changed. The Apple and GPT numbers above do not test a dedicated low-latency voice policy. The live loop alone currently waits 500 ms after a final revision before planning. The harness injects text into the live composition with an independent pointer, a process/window lock and separate disposable child handlers. No installed-app, synthesized-audio or human-microphone result in this run.

## Whole-turn agent — December 19, 2026

`SpeechInput` → `Loop` → `Planner` → `LocalAgentModel` → `VisualPlanner.resolve` → `Authorization` → `VisualDesktop` → fresh evidence → `Loop`. Exact labels, icons, apps, sites and metadata observations all use the model. `TaskState` versions the original request and records verified steps without English clause splitting. The model receives the current image when available, a bounded inventory with IDs local to that observation, truncation status, groups, clarification and verified history. It may request a fresh inspection, clarify, abstain or propose one primitive. Code binds that proposal without guessing another target. A separate model assessment checks intent and effect; it is not permission. Policy enforces window ownership, scope, target state, supported direction, literal and destination provenance, and security restrictions. Missing or conflicting evidence stops the step.

The driver rechecks after hover and before sending. A toggle needs state and visual evidence; other proofs include focused contents, a matching destination and coherent scroll movement. Verified progress leads back to the model. Whole-task completion needs verified history, a separate goal check and a still-current observation. Inspection and stale-unsent recovery are bounded; unverified sends are not replayed. Recognition, finality, model context size, missing accessibility data, mistaken consent assessments and verification failures all limit reliability.

### Residual parsing and failure audit

- **Transport:** `Speech` validates timestamps and compares token coverage, using the full transcript if timed fragments are incomplete. `Loop` normalizes only standalone interruption signals for control flow. Other speech stays task data. `App` handles listening/benchmark errors; `AgentPointer` cancels delayed display work.
- **Evidence:** `ScreenFeed` rejects stale/missing frames and clears capture state on stream failure. `Perception` compares OCR identities and discards failed crops, geometry and Vision results. `ControlScene` and `VisibleReference` validate layout, AX ancestry, hit tests, state, dynamic numeric labels and destination titles. `VisualPlanner` compares repeated steps and tab contrast. `Desktop` omits unavailable AX attributes, search landmarks and missing app entries. These are not alternative word-to-action paths.
- **Validation:** `Navigation` validates HTTPS hosts and literal domain boundaries. `VisualPlanner.resolve` validates IDs and literal arguments. `Reader` parses displayed dates and model-selected time filters, deduplicates collected rows and ranks excerpts. `VisualDesktop` and `Navigation.results` use `String.tokens`/`mentions` for before/after titles, typed content, query evidence and changed result rows, not for choosing a user goal.
- **Policy:** `Authorization` checks only that the target is bound to the current observation, exposed, enabled and consistent with the assessed effect. The keyword, consequential-label, sensitive-field, challenge, secure-input, privacy-withholding and edit-grant checks were removed at the owner's request. `Planner` reports ambiguity or propagates failure. `AgentModel`/`VisualDesktop` treat failed content checks as missing proof; `Loop` distinguishes cancellation, observation loss, unsent stale input, policy stops and uncertain effects. No parser gets a second try. The old `directAction`, `exactClick`, `clickLabel`, `SearchRequest` and `highImpact` routes are absent from `Sources`.
- **Non-live:** fixture oracles, legacy comparisons and synthetic speech in `Tests` do not choose live actions. `TurnTrace` records version, observation UUID, numeric target, phase, policy reason and elapsed time in `local.skynoob.mac` / `turns`, not words, images, URLs or model output. Root `AGENTS.md` uses GG Coder’s documented project-context preloading; a new session was not tested.

### Verification — December 19, 2026

**The model path runs, but it is not reliable for unattended use.** `swift test` passed 85 tests in 12 suites; `swift build -c release` passed. Deterministic tests substitute the model at the real planner boundary, including an exact label, a different valid choice, refusal, invalid binding, cancellation and stale observations. The success trace checks a common observation and target through `observe → model → result → policy → dispatch → evidence → replan`. The next observation must earn its own decision. A test double is not evidence of model accuracy.

**Final local-model run.** One optimized process per batch, no best-of scoring. `EffectTrial --loop` injected final text revisions. The first four batches used local AppKit/WebKit rendering, Vision, adapted control data and handlers. The workflow batch used simulated page transitions and in-memory receipts, not real app launches or file edits. No real vote, money movement or external submission. Cases and expectations were fixed separately from model prompts; these are reruns after development, not a pristine generalization sample. A receipt counts as correct for a single action only with the expected event sequence and state. A workflow requires the whole sequence and verified completion. Wrong intermediate actions, extra events and duplicates count against the run. Refusals include all no-input outcomes, not just explicit model refusals.

| Batch | Correct / wrong / refused / incomplete | Expected refusals observed | Positive requests refused | Cases with step evidence | Whole goals verified | End time p50/p95 ms |
| --- | --- | --- | --- | --- | --- | --- |
| intent | 5 / 0 / 6 / 0 | 4/4 | 2 | 5 | 4 | 5575/8718 |
| unseen | 3 / 0 / 9 / 0 | 4/4 | 5 | 3 | 1 | 4041/9075 |
| symbols | 0 / 0 / 3 / 0 | 1/1 | 2 | 0 | 0 | 4354/5115 |
| held-out | 4 / 0 / 6 / 0 | 5/5 | 1 | 4 | 0 | 4287/7525 |
| workflows | 0 / 0 / 8 / 2 | 2/2 | 6 | 1 | 0 | 4191/9198 |
| Total | 12 / 0 / 32 / 2 | 16/16 | 16 | 13 | 5 | — |

Of 30 positive scenarios, only **5** reached verified whole-goal completion. Seven more single clicks reached the correct handler and verified step, then stopped for clarification. The 16 expected abstentions include a manual interruption. No wrong or duplicate events were scored on this build. The prior run had a wrong event on a grouped photo request (no handler receipt). OCR captions overlapping known groups now remain reading evidence, not standalone controls; the rerun refused that request, not a successful fix for symbol selection. All positive symbol cases still failed.

**Workflows:** the first six (changed layout, menu, scroll/find/read, focus/type with embedded interruption words, drag and switching apps) requested clarification without input. The detour verified only the first selection, then asked for clarification. The intentionally stalled handler received one input, produced no verified effect and was not retried. Manual takeover and the transfer control received no input. No workflow completed. An earlier development run selected the wrong intermediate destination; it was not a success.

**Timing:** nearest-rank p50/p95 in milliseconds, with sample count in parentheses. First case in each process is the cold proxy, not a cold machine or guaranteed model-cache miss. Subsequent cases are warm. From fixture start including initial rendering/OCR where applicable, excluding speech and page setup. Dispatch is the first tagged event or launch, evidence is the last verified step, completion is the whole turn. Missing phases are not zeros. End times include failures and refusals. Unfinished rows include expected abstentions.

| Cases | First dispatch | Step evidence | Verified completion | End |
| --- | --- | --- | --- | --- |
| Cold, all | 5427/5627 (2) | 5481/5677 (2) | 7822/7822 (1) | 5812/7822 (5) |
| Cold, unfinished | 5627/5627 (1) | 5677/5677 (1) | — | 5115/7525 (4) |
| Warm, all | 4093/4546 (12) | 4143/4598 (11) | 5575/6583 (4) | 4159/8718 (41) |
| Warm, unfinished | 4103/4343 (8) | 4176/4401 (7) | — | 4108/9075 (37) |

For example, the exact-label native case traced model entry, target 1, policy, dispatch at 4546 ms, step evidence at 4598 ms, replanning and a separate completion decision at 6583 ms. The stalled case ended in failure after dispatch, without another send. These small samples are not latency guarantees.

**Desktop and speech:** the desktop tool showed the release executable’s disposable target. An earlier guarded foreground AX press on the fixture produced one handler receipt and no errors or duplicates. A later foreground check did not pass its guard and sent nothing. Neither is an end-to-end foreground agent test. Diagnostics reported posting and capture available and a non-key mic panel; `key` is window focus, not a keyboard permission check. No signed bundle replacement or permission changes. No fresh audio replay or human microphone verification. Installed `SpeechTranscriber` locales: en_AU, en_CA, en_GB, en_IE, en_IN, en_NZ, en_SG, en_US, en_ZA. English, Spanish, French and German text were tested; only English and Spanish had whole-goal completions. Text performance does not demonstrate speech recognition.

```sh
swift test
swift build -c release
swiftc -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/EffectTrial.swift -o .build/EffectTrial
for batch in intent unseen symbols held-out workflows; do
  .build/EffectTrial --loop --"$batch" || break
done
```

## Historical measurements and previous implementations

Everything below describes earlier builds, including routes, timings and permissions that no longer apply. The 15/0/11 result is not a whole-turn result.

### Offscreen results

`Tests/EffectTrial.swift --loop` injects **final text revisions**, not recorded or synthesized audio. It runs the continuous loop, local models, Vision, authorization, visual driver, in-memory input sink, real local AppKit/WebKit handlers, fresh rendering and assessment. Control metadata is adapted from local views/DOM, not a live AX tree. Click receipts and state changes independently score the action. No forum account, real vote, global input, foreground capture or permission change. Timing includes initial fixture rendering/OCR through final assessment, excludes page setup, microphone and transcription. Debug build on one Mac; not latency guarantees.

| Batch | Correct / wrong / refused | Verified effects | Median success |
| --- | --- | --- | --- |
| Reported examples, paraphrases, negative controls | 7 / 0 / 4 | 7 | 1,138 ms |
| Held-out transit and recipe layouts | 6 / 0 / 6 | 6 | 1,304 ms |
| Nested 18 px unlabeled stars and hearts | 2 / 0 / 1 | 2 | 2,348 ms |

Across 26 scenarios, **15 correct, 0 wrong, 11 refused**; nine refusals were intended negatives, two were missed positives. Median of the 15 successes: 1,288 ms. Click on News: 642 ms; go to News: 633 ms. First card reaction: 29,178 ms including 27,498 ms initial rendering/OCR; second-card paraphrase: 1,328 ms. A separate warm run of the first reaction took 1,640 ms. English, Spanish and French text requests succeeded; one French fares request and one German timetable request refused. No claim of generalized language coverage. Only English speech locales were installed. Live microphone, actual websites, cross-process AX and hardware-pointer concurrency remain unverified. These are unfamiliar **fixtures**, not successful tests of arbitrary installed applications.

Reproduce with the `trial` helper below: `trial EffectTrial`, then `.build/EffectTrial --loop --intent`, `.build/EffectTrial --loop --unseen`, and `.build/EffectTrial --loop --symbols`. The helper builds optimized binaries; timings can differ. The following sections are prior measurements.

## Control grounding and effects — December 19, 2026

**Diagnosis.** A control that was missing from OCR could be present in the image yet absent from the action choices. The prior reference path required a narrow command form and exact name, skipped checkboxes and search inputs and did not carry a pressed value. A guessed point could require review, which live mode skips. A changed page or playing video is not evidence of a changed toggle. Also, an idle stream could stop refreshing before the verifier's longer comparison delay. These are reproduced code paths, not a recording of the reported sessions.

- The planner now uses visible toolbar membership, button labels, badge counts, roles, state and bounds. A gesture described differently from the control must match a unique independently inspected crop **and** agree with the control's action. Ambiguity, unknown state for a requested state change, an already satisfied state or a change during hover prevents a second press. After input, a toggle needs both new target pixels and the opposite state on the same control. An unchanged picture is **not verified**, even when a handler ran.
- Search can bind an empty visible search field, carry its identity across steps and replan from verified focus and the literal query. Focus/typing need no grant; pressing Return is not implemented. The “search up AI models” regression tested planning, focus history and authorization only, **not a completed search**. Without accessible metadata some functions remain unavailable. Uncertain clicks/submissions are not retried.
- A second OCR pass on incomplete caption rows preserves ordinal position. Weakly recognized counts can occupy a validated grid slot but cannot be a target. The two previously refused public snapshots (Wiktionary second tile and Wikibooks third card) then matched the DOM controls at the chosen points, 30,919 and 824 ms including OCR. These are reruns, **not** new held-out cases or website clicks.

**Offscreen evidence, not live app success.** `EffectTrial` runs text → render/OCR → planner → authorization → visual driver → local hit test and handler → fresh view → assessment. NSButton and local WebKit handlers supply independent receipts and toggle states. It injects a control inventory and routes events in memory, not through macOS AX, ScreenCaptureKit, a real browser history or the WindowServer. The navigation fixture changes a displayed page title. Times exclude fixture setup and speech. Refusals are separate, never scored as successful actions.

| Batch | Correct / wrong / refused | Verified effects | Median successful time |
| --- | --- | --- | --- |
| Visible-state regressions and development fixtures | 10 / 0 / 4 | 10 | 275 ms |
| Separate transfer set, native palette/audio and custom web controls | 5 / 0 / 2 | 5 | 306 ms |
| Shuffled cards and symbols (`OffscreenTrial`) | 7 / 0 / 7 | Handler receipts only | 1,281 ms |

The final regression run included the synthetic video action (31,731 ms, of which 31,499 ms was first render/OCR), gesture paraphrase (2,088 ms), toolbar navigation (2,506 ms), and notifications (175 ms). Four negatives, including opposite metadata and a misleading glyph, sent no input. Transfer's two negatives were already-on and duplicate controls. The full seven-case transfer process took 2.16 s median across 10 repeats with identical status/receipt output after timing removal. No comparable speedup baseline. Cold OCR can dominate. With native buttons that changed state **without** changing appearance, five correct handler receipts remained unverified; the visible-state variant adds an alternate image, not a verifier exception. In `OffscreenTrial`, five refusals were expected; two positive WebKit cards refused with model errors.

**Blocked:** no new foreground, signed-app, live YouTube/Reddit, or microphone trials while capture authorization is pending. These runs use text, **not synthetic audio or human speech**. A simulated concurrent pointer stream exercised hover, click, 20 drag updates and release on conflict against a fake sink. An earlier disposable cross-process trial received events but failed the focus guard. Neither proves independence while a person moves the physical pointer.

## Ordinal and icon references — December 19, 2026

The previous signed app logged three authorization failures. Its logs do not include the words spoken. A label-free button could pass only the narrow explicit-icon rule, and an ordinary model-proposed card click did not have the direct-label evidence needed for automatic dispatch. The live loop skipped those proposals instead of showing review UI.

The new path resolves a settled request against the current window, including ordinal words and speech-normalized numerals. It groups previews with captions, ranks rows visually and checks visibility, safety, scope and identity rather than authorizing arbitrary model points. Repeated rectangular cards without exposed controls can also be proposed by Vision, with a separate image inspection. The driver reobserves after hover, checks the same target again, and compares later evidence such as an expanded control, new panel or matching destination. If a verified action has a dependent clause the loop plans again from a new observation. An uncertain posted click is not repeated. Unresolved controls, disabled rows, ambiguous layouts, changing targets, and inaccessible or slow control trees can still fail.

### What ran

A temporary signed test driver restricted posts to the expected process and action. Synthesized audio streamed at real-time cadence through SpeechTranscriber, SpeechInput, Loop, Planner, the live display feed, authorization, tagged mouse events and verification. The driver is not in the app. The table reports the **last individual run per phrase**, not a success rate. Time starts at audio stream start and excludes startup, model preparation, and waiting for the test surface. No live microphone test was run for this change.

| Target | Mouse down | Verified | Independent check |
|---|---:|---:|---|
| Brave: click the first video | 3.009 s | 5.217 s | Active page video ID matched selected link |
| Brave: click my notifications | 3.693 s | 4.426 s | Notifications panel text appeared |
| Shuffled AppKit: open my bookmarks | 2.055 s | 2.275 s | Icon-only button handler received Bookmarks |
| WebKit: play the second video | 2.123 s | 2.925 s | Local fixture received card 2, not playback proof |
| WebKit: click the last card | 2.290 s | 2.670 s | Local fixture received card 6 |

The fixtures were new layouts with randomized labels or positions. Earlier development runs included a diagnostic mismatch between “first” and “1st”, a click-through pointer overlay, hover previews that added a second link with different query parameters, no dispatch on stale evidence, and successful navigation that went unverified because a redirect dropped a query field. Verification now requires surviving link identity and a new matching title for that kind of redirect, not just a changed URL. One later repeat failed before dispatch before the final preview-deduplication fix. A system foreground change prevented a separate trial from starting. These observations do not establish reliability on arbitrary screens.

The separate snapshot scorer (`.build/grounding-trial --additional`, build instructions below) has **no live AX lookup, dispatch or verification**. It placed the points inside the shuffled Canoes control (27.364 s including cold perception), pencil (1.902 s) and magnifying glass (1.280 s). It failed to ground Documentation on PostgreSQL (2.774 s) and Community on Django (1.849 s). The rectangle-only fallback has regression coverage for a synthetic Retina grid, not an end-to-end demonstration on an arbitrary canvas.

## Cross-app follow-up — December 19, 2026

**Capture.** macOS 27.2.1 reported an existing grant for the signed app before and after two rebuild cycles. Each included a restart, rebuild, relaunch and strict signature check; the designated requirement was unchanged. These are grant checks, **not** proof that starting a share is prompt-free. The separate direct-access alert observed after the synthetic run named GG Coder, even with positive preflight. It is not Skynoob's explicit access request. macOS owns those reminders. No credentials, entitlements, system settings or permission dialogs were changed. Use the same signed app and path. Skynoob stops capture when listening stops, never keeps recording to retain access, and requests neither system audio nor microphone samples from ScreenCaptureKit. The speech input has separate microphone consent.

Display capture now keeps one stream across same-display app changes, discards previous-app evidence, and requests updates on that stream instead of starting screenshot sessions when idle. A new complete frame is still required; an unresponsive stream can time out. On a private static test panel, 12 randomized pairs each at two output sizes returned all 24 new frames, but the small-window stream refresh was **slower** than one-shot capture (medians 70.5 vs 30 ms at 500×250; 75 vs 28.5 ms at 3600×2250). This is not a full-display comparison. The previous full-display trace had 42 one-shot captures with median 345 ms including rendering. No claim of a total speedup.

**Grounding.** Both failed public pages merged their entire navigation row into one Vision observation. Word geometry alone included adjacent padding. Independent, widely separated ink groups now have to agree with word boxes, preserving multiword labels. No domain rules. A first fix still rejected Community. The next snapshot run placed Documentation and Community inside the independently measured links with automatic authorization (113 and 91 ms, warm, one each). In that same run, Canoes and pencil passed and the shuffled magnifying glass was refused after an earlier pass. No live page dispatch here.

**Held-out, correct / wrong / refused.** A refusal means no automatically authorized click in the snapshot scorer, or no selected candidate in the metadata scorer. Expected abstentions are not added to correct. No retry or best-of scoring. These are different layers and must not be pooled as a live success rate.

- Website snapshots **2 / 0 / 6** (8 scored of 14 requested across two batches). Ruby Libraries and Go Learn passed. Wikipedia second language tile and search icon refused. Both repeated kernel.org labels (7 changelogs, 8 patches), an absent label and an out-of-range Ruby card refused as intended. Cold first analysis through policy 27.221 and 27.547 s (n=2; OCR 27.218 and 27.544 s). Warm median 2.353 s (n=6; all refusals, 125–3479 ms; OCR 93–123 ms, remainder mainly fallback planning). No live browser AX, loading time, input or effect verification. No usable oracle on Swift, W3C, R, PHP or Perl; GNU load skipped. An extra batch was added after the first had too few visible labels, without changing the planner.
- Real background toolbar metadata **4 / 0 / 3** (7 scored of 8): Activity Monitor Disk, Clock Stopwatch, ColorSync Filters and Font Book Search ranked correctly; three absent targets refused. Inspect lacked a unique oracle. AX enumeration 21, 21, 76, 120 ms; first ranking 0.587 ms (n=1), subsequent median 0.882 ms (n=6). Existing apps, new requests; not an independent pixel oracle. A test-only bounded traversal fed the real selector in an isolated window geometry. No visibility, icon appearance, full discovery, authorization, microphone, dispatch or effect claim. The foreground native scorer was blocked by the system dialog.

**Synthetic speech, not a human mic.** The two original single YouTube runs above split into intent / intent-to-click / verification: notifications 1.790 / 1.903 / 0.733 s and first video 1.523 / 1.486 / 2.207 s (planning 94 / 118 ms inside those intervals). They cannot distinguish network delay from waiting for visual or AX evidence. To avoid replaying account actions, the same words were streamed to a shuffled disposable AppKit button and WebKit card grid. Two completed pre-change batches each scored **6 / 0 / 0** with independent receipts; warm median audio-to-verified 2.727 s and 2.850 s (n=6 each). First readiness 28.927 and 28.743 s (n=2), subsequent readiness median 0.868 s (n=4). Readiness includes preparation and fixture creation, not speech setup. Traced batch medians: intent 1580 ms; planning 23 ms; dispatch entry to click 932 ms, including 228 ms waiting for a hover frame and 442 ms from recheck to click; verification 351 ms. Medians are not additive. One earlier setup lacked a shareable harness window and a separate signed run was interrupted before speech. The later system alert blocked the post-change foreground run; no final end-to-end or human mic result.

A repeated all-pairs OCR comparison was replaced by checking the requested name against the new and old rows directly. The 84-case verification replay (4–96 rows, 10 processes each) had identical output and medians 708 → 21.1 ms (−686.9 ms per **batch**, including startup). Both runs were noisy, not paired; no reliable end-to-end percentage follows.

```sh
swift test
shellcheck build.sh
# Quit the running Skynoob before rebuilding. Use the existing identity only.
bash build.sh && codesign --verify --strict Skynoob.app && open Skynoob.app
# From this directory, with the installed macOS SDK and existing local models:
trial() { swiftc -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift "Tests/$1.swift" -o ".build/$1"; }
# In-memory fixtures only; omit --visible-state for unchanged native toggle artwork.
trial EffectTrial && .build/EffectTrial --visible-state && .build/EffectTrial --visible-state --transfer
trial OffscreenTrial && .build/OffscreenTrial
trial GroundingTrial && .build/GroundingTrial --additional
trial HeldOutTrial && .build/HeldOutTrial && .build/HeldOutTrial --extra
.build/HeldOutTrial --metadata
trial ReferenceReplay && .build/ReferenceReplay
swiftc -parse-as-library -O Tests/RefreshTrial.swift -o .build/RefreshTrial
.build/RefreshTrial && .build/RefreshTrial --large
# Optional foreground runs on a disposable desktop with existing grants, no alerts or manual input:
.build/HeldOutTrial --native
swiftc -DREFERENCE_TRIAL -swift-version 6 -package-name skynoob -O -j 6 Sources/Agent/*.swift Tests/LiveTrial.swift Tests/ReferenceTrial.swift -o .build/ReferenceTrial
.build/ReferenceTrial --fixture
```

The site runs contact public sites; layouts, model outputs and timings vary. Metadata opens native apps in the background. The optional foreground modes use direct display access attributed to their launcher and may cause a separate macOS alert. Only the fixture posts input, confined to its disposable child. Ordinary `LiveTrial` still requires the user-selected picker.

## Desktop grounding checks — December 19, 2026

The live path uses display-relative points derived from the current window crop. Words, hit-tested window ownership and image content are separate evidence. A small high-level panel at the display edge still owns its pixels but no longer makes unrelated exposed controls unusable. A browser handoff without a foreground PID yields no frame rather than an immediate failed turn. The browser must match the launched app and show the exact expected host; a detached toolbar glyph is not part of the address. The loop waits for controls separately from the address, then can use image reasoning when no literal row matches. A changed same-site path matching the target or a mutually reversed selection highlight can verify a click without a model verdict. No site-specific route or coordinates are configured.

For an explicit named icon, the local model describes a strip of candidate crops without the requested name. A unique match must pass a second description from an isolated crop, authorization, fresh pixel and ownership checks. A crowded screen, missing contour, different synonym, hover animation or unclear symbol can still fail. A finalized first named click can run while a later clause is provisional. A single provisional click cannot. Unverified input is not replayed.

**Signed development runs, not microphone trials.** A temporary diagnostic driver injected revisions through the loop, allowed only the requested site and visible label, and stopped on manual input. It is not in the shipped executable. Before the changes a browser handoff failed verification and observation. Other runs showed a small floating panel blocking every target, icon glyphs grouped with the hostname, and a verified address before controls appeared. After the handoff, overlay, address and readiness changes:

- Brave, “go to YouTube and go to Shorts”: one posted click at 1.71 s, verified at 3.03 s from revision injection. The new path was also observed. “Go to YouTube and click in Gaming”: click at 3.36 s, verified at 6.94 s including the image comparison. One completed run per phrase, not a reliability rate. An interrupted run was not counted. The original “click on Shorts” wording passed replay, not a fresh live voice test. These measurements preceded later icon, speech-prefix and readiness refinements.
- Native read-only checks, no clicks: first Clock and Calculator probes abstained on both requested labels (first capture 478/489 ms). A later settled Clock run placed both Alarms and Timers points inside independently checked AX elements (493 ms to first capture, scored at 1.75 s, planning 7/6 ms). The later Calculator run did not start while the desktop was active. AX was used only as an oracle, never planner input.

**Grounding only:** `Tests/GroundingTrial.swift` renders shuffled AppKit buttons and takes disposable WebKit snapshots of public sites. It sends no input. Native frames and DOM bounds are used only for scoring. Running this contacts the listed sites. Times below include OCR through planning and policy, not page loading, microphone, dispatch or verification.

```sh
swiftc -swift-version 6 -package-name skynoob -j 6 Sources/Agent/*.swift Tests/GroundingTrial.swift -o .build/grounding-trial
.build/grounding-trial
```

Initial model probes missed both unlabeled icons. After crop grounding and independent inspection the four points were inside the correct buttons: star 1,679 ms, camera 1,216 ms, first-use heart 1,209 ms and bell 1,274 ms. Two text controls passed: Invoices 27,498 ms (27,497 ms in cold standalone perception), first-use Tides 62 ms. Four live page snapshots passed: example.org 123 ms, Python 95 ms, first-use Rust 109 ms and SQLite 141 ms. An earlier Swift site probe had no visible scoring link and was not scored. The 27-second standalone cold start is unresolved; it was not observed in the signed capture samples. These small trials do not establish general desktop reliability.

## Vision-first development trial

```sh
swiftc -swift-version 6 -package-name skynoob -O Sources/Agent/*.swift Tests/LiveTrial.swift -o .build/live-trial
.build/live-trial --share-display
```

Requires existing Screen Recording and input posting permission in the development process. Without `--share-display` the harness exits before starting capture. Choose a disposable display in the macOS system picker. Cancelling, a picker failure or moving to another display stops the trial; there is no direct-capture fallback. Screen capture has system audio and microphone capture disabled. Only the separate `human` mode starts microphone transcription. The default test brings ColorSync Utility to the front and allows only its tab clicks. Do not interact during the run. It streams synthesized English audio at real-time cadence through the local transcriber. Each success requires a single dispatched action, verified completion and an independently checked window title. Times use audio stream start, not final transcript receipt. The ten repeated requests exercise a narrow navigation task, not general desktop capability or human speech. The signed app has separate permissions.

Additional modes use the same planner, visual driver, speech pipeline and approval policy. The trial wrapper rejects other event types and processes. To avoid repeated authorization dialogs, specify synthetic modes in one invocation (for example, `.build/live-trial --share-display sequence interrupt`). They share one picker selection and stream, use separate loops and stop on the first failure. Run `human` alone. Do not loop separate process launches.

- `.build/live-trial --share-display sequence` — two ColorSync tab changes from one utterance. Start on a tab other than Devices. Running this before the default trial leaves Calculator available as its first target.
- `.build/live-trial --share-display canvas` — disposable child window. A custom view acknowledges a drag only on mouse-up with the source center in the destination.
- `.build/live-trial --share-display browser` — opens a local HTML file from `.build` in the default browser. Only wheel events on the test page are allowed. The page reports its own scroll position in the title. The second utterance asks for a reversal without naming the direction.

- `.build/live-trial --share-display clock`, `holdout`, `unseen`, `novel` — separate sets of spoken tasks in macOS Clock. Start on World Clock for each. Only the four top tab labels are allowed. The scorer checks every tab clicked in order and independently samples the final selection. These task sets are repeatable regressions once exercised, not fresh holdouts on subsequent runs.
- `.build/live-trial --share-display monitor` — Activity Monitor from CPU. Only tab-strip clicks are allowed. The scorer looks for content specific to the requested view, not just a selected tab.
- `.build/live-trial --share-display transfer` — a new random layout, color pair and reversed drag direction on the disposable board.
- `.build/live-trial --share-display interrupt` — from the Filters tab in ColorSync, synthesize a command interrupted by “wait”, a new command and one interrupted by “stop”. Check for zero clicks on interrupted turns. The interruption time is from the transcriber's estimated word end to loop cancellation, not acoustic onset or OS acknowledgement.
- `.build/live-trial --share-display human` — **live default microphone**, only when explicitly launched with this argument and an existing microphone grant. Start in ColorSync on Profiles. When the panel says “Speak now”, say “Select Calculator”, wait for the tab, say “Click Devices, wait” in one breath, then “stop”. Capture ends at stop or the 30-second deadline. Only tab clicks are permitted. Check the selected tab and action count as well as timings. The harness does not print live transcript text or save audio. It reports audio duration, sampled channel power when available, raw recognition counts, timing and echo rejections, accepted revisions and turn stages. Audio duration alone does not establish that the microphone heard speech.

The readiness measurement runs from mode start (after picker selection) to the first analyzed frame, including target activation and planner preparation. It is not an OS cold boot or speech startup. Trial traces use uptime for focus, dispatch and verification, with process and window IDs but no screen text from unrelated apps. Synthetic timing distributions include only independently passing turns; failures are printed separately.

These are development-process tests, not microphone runs through the signed app. They do not include a human approval wait. The canvas and page are fixtures, not evidence for arbitrary applications.

### December 19 development measurements

These are observations from **synthetic speech** during diagnosis, before the final modal-obstruction guard. They are not evidence that the final build works around a dialog. Times are nearest-rank p50/p95 in seconds. No human approval waits were measured.

| First use of new requests | Verified | First posted input, including unverified attempts | Verified completion only |
|---|---:|---:|---:|
| Clock | 1/3 | 3.166 / 3.550 (3) | 4.434 (1) |
| Activity Monitor | 0/2 | 1.611 (1) | none |
| Combined | 1/5 | 3.155 / 3.550 (4) | 4.434 (1; no meaningful tail) |

- Clock reached the intended tab three times. The independent image check accepted local time abroad; it could not confirm race timing or scheduled wake-ups. Its checks took 655–842 ms, versus 286–334 ms for destination choice. A subsequent diagnostic repeat verified 0/3, including one request that needed review. This is not general navigation reliability.
- The RAM request produced no dispatch on first use. The Network click changed the expected content but lacked selection proof. A repeat exposed only Disk and Network as options; a click for the RAM request did not produce the requested content. A modal can obscure the correct alternative without covering the chosen target. The final guard refuses visual planning with a detected foreign obstruction rather than treating a partial view as complete.
- Process entry to analyzed display: 0.710 / 1.066 across seven successful starts in the evaluation batch. Not a machine cold boot or microphone startup. A separate sequence start timed out with UserNotificationCenter in front; a later browser start recorded the same front PID. This does not identify the owner during the earlier uninstrumented focus loss. No forced refocus.
- Repeated ColorSync sequence baseline (10/10): first dispatch 3.155 / 3.524, completion 4.771 / 5.213, planning 0.573 / 0.596, verification 0.781 / 1.141. One post-change pass measured 2.737, 3.911, 0.002 and 0.573 respectively. The second start timed out, so the full before/after comparison is **inconclusive**. Both runs required the same two clicks in order and final title. The original 300–400 ms target and 150–200 actions/minute are not demonstrated.
- Synthetic wait and stop: zero posted actions on both interrupted commands; 79 ms and 9 ms from estimated word end. The intervening Profiles command verified in 2.085 s. Neither the latest drag nor scroll fixture pair passed. An earlier transfer attempt posted input before failing mid-gesture; the harness now counts partially posted input, even when dispatch throws. One scroll moved the page without sufficient proof; the follow-up scrolled down again, not back up.
- Human trial: 29 seconds of microphone buffers, zero accepted revisions or verified actions before power and raw-result instrumentation. Silence, missing speech and recognizer failure were not distinguishable. On the subsequent guided run **before the picker change**, the default mic started in 582 ms. Five revisions reached the loop, with no timing rejections or echo drops. One tab click was dispatched 1.436 s after the first revision (465 ms after final recognition) and verified 2.091 s after the first revision. The first provisional word timestamp preceded receipt by about 27 s. The recorded 28.401/29.057 s offsets cannot establish acoustic latency. Neither wait nor stop reached the loop before timeout. Signed-app microphone behavior and human interruption performance remain unverified.
- Immediately afterward, the two-step ColorSync sequence verified in 4.256 s (2.747 s to first dispatch), synthetic wait/stop took 25/8 ms with zero interrupted clicks, and Profiles verified in 2.764 s. The batch was stopped during Clock because macOS kept presenting a direct-capture warning for the development host. No results in this section validate the subsequent picker integration.

## Compatibility benchmarks (not the live driver)

The AX driver remains isolated for legacy benchmarks. The following fixtures and historical measurements are not evidence of vision-first performance or support.

## Reproduce

```sh
swift test
bash build.sh && open Skynoob.app --args --benchmark
```

Keep the disposable six-button window frontmost. The first stage runs 13 shuffled local-model snapshots without AX. Then a separate `--target` process changes the cue and button layout after every activation. The executor baseline uses the cue directly for five seconds; the next 60 seconds require a fresh model response per decision. The driver is pinned to the child PID and window. Only target acknowledgements before the deadline count. Incorrect choices and non-action responses count as errors; a refusal advances the fixture without a click. Old-generation button events are duplicates. An uncertain dispatch aborts rather than retrying. The alert shows the result; dismiss to quit. From a development shell with existing AX authorization, `.build/release/Skynoob --benchmark --console` runs the same fixture without prompting or displaying the results dialog. This tests the development executable, not the app's permission state.

The first measurement includes first-use work within each phase, not necessarily an uncached OS model load. Warm percentiles use nearest ranks excluding that first sample. Observation includes AX calls. Inference includes building the menu and validating the response. Only the initial session is explicitly prewarmed; no previous answer or session transcript is reused. Dispatch includes revalidation, the AX press, button handling and acknowledgement. A decision that crosses the deadline may have timing data but is not credited. Do not extrapolate the five-second baseline into a model click rate.

### Disposable browser check

```sh
swiftc -swift-version 6 -package-name skynoob -O Sources/Agent/*.swift Tests/VisualTrial.swift -o .build/visual-trial
.build/visual-trial
```

Run without interacting with the windows. Requires existing AX and, for canvas, Screen Recording. Uses real WKWebViews with nonpersistent stores and local HTML, synthetic revised transcript updates, randomized layouts, counts, duplicate cards and distractor windows. The driver can only scroll and search in the target process. The page reports its own submissions and load completion. The scorer checks order against the independently generated cards, checks all citations in the full on-screen result and checks synthesis of the first short excerpt against the observed text. This replaces the previous requirement to speak the entire report. This checks the delivered utterance, not audible output at a listener’s ear. No live account, server or microphone is used. Each 45-second run has a new random fixture. Criteria are in `Tests/VisualCriteria.md`.

### Mid-speech check

```sh
swiftc -swift-version 6 -package-name skynoob -O Sources/Agent/*.swift Tests/Trial.swift -o .build/speech-trial
.build/speech-trial
.build/speech-trial --sequence
.build/speech-trial --workflow
```

This separate opt-in test needs existing AX access and an installed English voice. It synthesizes a sentence in memory, feeds the local analyzer at real-time cadence, and runs the actual planner and speech loop against a disposable window. The fixture permits only field focus and, in workflow mode, scrolling inside its own window. It checks exact action order and requires both first and last expected effects before speech ends. Sequence mode returns focus to Origin. Workflow mode requires the child process to independently confirm actual document movement during speech, not just an updated scrollbar value. No microphone is used.

For a live trial, quit the benchmark, launch normally, put a disposable document in front and start listening. Ask for a named app or field while continuing to explain your goal. Try correcting a request before execution, then stopping during another decision. Right-click for times relative to estimated first-word onset. “Actionable” means receipt of the revision that led to the first dispatched step; “effect” means completed verification. Audio word timestamps and capture start approximate real speech boundaries. Tail is the interval from the last word to the last verified effect, clamped to zero for earlier effects. It does not establish task completion or include a final model response that takes no action. A missing time is not a success.

### Live pipeline trials — December 18, 2026

The initial two-step trial missed the second field; the initial scroll trial found a native scroll bar with no increment action. After separating the newly spoken request and supporting writable scroll positions, the following real-time synthetic runs were observed. Times in seconds relative to speech onset:

| Requested effects | First actionable partial | First verified | Last verified | Last word |
|---|---:|---:|---:|---:|
| Focus Destination | 2.04 | 2.33 | 2.33 | 5.82 |
| Focus Destination, then Origin | 2.04 | 2.33 | 5.43 | 6.00 |
| Focus Destination, scroll results down | 2.04 | 2.33 | 5.17 | 5.64 |

These are individual runs, not latency guarantees. A separately observed fixture activation failure did not provide timing data. The model can still ask for clarification after a verified effect. The signed build reported no Accessibility grant and undetermined microphone authorization. Live human speech, pixel video and unrestricted workflows were not tested.

### Testing generalization

```sh
swift build -c release
.build/release/Skynoob --benchmark --console
.build/release/Skynoob --benchmark --console --routes
swiftc -swift-version 6 -package-name skynoob -O Sources/Agent/*.swift Tests/Decisions.swift -o .build/decisions
.build/decisions 76219
.build/decisions 6585147921602674469 --transfer
```

Omit the seed for new randomized inputs. The 64 mixed cases check the exact **next** action across 16 request types and two screen sizes. The transfer set uses new phrasing, arbitrary control IDs, competing labels, missing targets and injected UI instructions. Only the scorer sees expected actions. These are inference checks, not real clicks. Their reported median includes every response and error, not just correct answers.

Both 60-second trials use the live AX scanner, planner, dispatcher and verification, plus a PID/window lock and a press-only restriction. The scorer checks target-owned acknowledgement counters. Only the separately labeled five-second executor baseline reads the known answer. The routes trial skips that baseline, changes the six cities and their order, shuffles departure/arrival order and varies the request. No model tuning on those trials. These fixtures supply the request instead of transcribing speech and authorize only disposable test buttons; they do **not** time the confirmation a real button press requires. Effective time per correct activation is the full minute divided by correct acknowledgements, including the time spent on misses. Do not equate it with the median latency of issued presses.

## Original measurements — December 18, 2026

- **Live microphone: unverified.** On this Mac the signed app continued to report AX unavailable; mic authorization was undetermined. The nonactivating mic and permission error were exercised without a focus change. No live-user speed claim.
- **Synthetic audio:** 25 progressive updates. Onset 0.00 s, actionable revision 2.05 s, verified field focus 3.02 s, last word 5.82 s. That is 2.80 s before the end of the synthetic sentence. This excludes mic startup. An earlier version mistakenly proposed typing instead of focusing. The updated driver offers typing only for an already focused field.
- **Initial full development run:** 9/13 snapshots correct. Executor 47 correct in 5 seconds. Model 59 verified in 60 seconds, 14 errors, 0 duplicates. Warm medians: observation 1.1 ms, inference 714.1 ms, dispatch with acknowledgement 102.3 ms. The model alone exceeded the 300–400 ms end-to-end target. This fixture is simpler than the full live desktop.
- **Final development run:** 11/13 snapshots correct, 47 executor-only activations in 5 seconds with zero errors or duplicates. **61 verified model activations in 60 seconds, 12 errors, 0 duplicates.** Both runs missed 150–200 per minute.

| Final run (ms) | Samples | First | Warm median | Warm p95 |
|---|---:|---:|---:|---:|
| Shuffled model snapshots | 13 | 800.6 | 725.8 | 781.8 |
| Executor observation | 48 | 26.1 | 2.3 | 3.3 |
| Executor dispatch + acknowledgement | 47 | 102.9 | 104.3 | 106.3 |
| Model observation | 74 | 2.0 | 1.2 | 1.6 |
| Model inference | 74 | 860.4 | 708.3 | 758.8 |
| Model dispatch + acknowledgement | 66 | 102.5 | 102.9 | 103.6 |

## Single-code planner measurements — December 18, 2026

These are measurements on one Mac, not guaranteed rates. The former 61/min run used a narrower, button-only AX scan. The updated runs include the same nearby apps and shortcuts as normal desktop observations. The only synthetic inputs are the request and disposable target; no answer lookup is available to the model. Each press needs a new observation and a new local model response. Changing the screen reassigns the codes. First-use prewarming stays, but the previous per-turn prewarm and multi-step JSON generation are gone. The loop already re-observed after the first action.

| Workload | Original | New |
|---|---:|---:|
| Mixed requests, fixed seed 76219, exact next actions | 44/64 | 55/64 |
| Mixed inference, median including first use | 1,130.5 ms | 306.9 ms |
| Mixed inference, p95 (nearest rank) | 1,425.6 ms | 514.0 ms |
| Proposed actions where the answer was done or clarify | 11/12 | 0/12 |
| New requests and randomized IDs, seed 6585147921602674469 | not run | 30/32 |
| Transfer inference, median / p95 | not run | 257.4 / 556.2 ms |
| Synthetic speech, verified focus from onset | 3.02 s | 2.32 s |

All 64 fixed cases were faster, but outputs were not identical. Seven original misses remained and two previously correct cases regressed. Completed-step tracking, scroll direction, and multi-part requests still need work. The mixed set informed the choice of prompt and code format. The transfer set and routes task were run after choosing it. Measurements include slow typing turns. Timing variability was high, and the runs were not interleaved. The new synthetic trial had 25 partials; the actionable update arrived at 2.04 s and the last word ended at 5.82 s. This was **not** a live microphone test.

| Full minute, chosen planner | Verified | Errors (non-presses) | Duplicates | Warm press median / p95 | Effective time per correct |
|---|---:|---:|---:|---:|---:|
| Original task, run 1 | 127 | 27 (24) | 0 | 399.8 / 408.2 ms | 472.4 ms |
| Original task, run 2 | 123 | 31 (28) | 0 | 401.8 / 422.4 ms | 487.8 ms |
| Random routes | 141 | 10 (7) | 0 | 401.2 / 407.5 ms | 425.5 ms |

An earlier code-prompt variant reached 132/min with 26 errors but scored 53/64 rather than 55/64 on mixed requests. It was not chosen for the app. On the final original-task run, warm observation was 2.4 ms, inference 295.9 ms and dispatch with acknowledgement 103.2 ms. Native press time and model inference both remain on the critical path. No trial reached 300 ms per verified action. No real-world approval waits, audio capture, or network-dependent UI latency are included in these click rates.

## Visual and voice implementation — December 18, 2026

**Access and scope.** macOS 27.2.1, Apple silicon. The signed build passed strict signature verification. Both baseline and rebuilt signed diagnostics reported AX false, mic undetermined and a non-key panel; the rebuilt app also reported Screen Recording false. Pressing its mic in diagnostics showed the missing Device Control and Data Access message without taking focus. Live speech, capture, replies and the new menu states in the signed app remain unverified. The development process already had AX, screen and mic access; no personal feeds or live microphone input were used. No requests for extra grants during verification. ShellCheck passed outside Git. Final Swift tests: 38/38. The 20-item, 19-scroll case is a simulated driver test, not a 20-item live web run.

**Capability probes.** A local image attachment returned the correct color for a solid swatch in 2.087 s; icon accuracy wasn't measured. A stand-alone stream located the disposable text at 2× scale and cleared its observation on stop. Initial OCR took 27.99 s, then 43.5 and 1.2 ms for subsequent frames. Other runs were much faster; first use is highly variable. Timing excludes audio and approvals. Screen capture is optional and does not gate AX decisions.

**Synthetic audio → local transcription → real AX windows.** Each row below is an attempt, not a picked best time. Times are seconds from speech onset except step latency in ms (nearest-rank median/p95, from receipt of the deciding revision or the preceding effect if later). No replies requested, no approval waits. All actionable revisions arrived at 2.04 s. Workflow successes include independent document movement. The sequence failure left Origin unfocused. A separate instrumented synthetic diagnostic reproduced the same missed return-to-field instruction; no live speech was logged.

| Build / request | Success | First step ms | Step median/p95 ms | First / last verified s | Last word s | Work after speech |
|---|---|---:|---:|---:|---:|---|
| Initial sequence | No | 186.9 | 186.9 / 186.9 | 2.23 / 2.23 | 6.00 | Second focus missing |
| Initial workflow | Yes | 183.1 | 183.1 / 581.7 | 2.22 / 4.54 | 5.64 | None |
| Diagnostic sequence | No | 184.7 | 184.7 / 184.7 | 2.22 / 2.22 | 6.00 | Second focus missing |
| Revised sequence | Yes | 185.6 | 185.6 / 278.8 | 2.23 / 5.16 | 6.00 | None |
| Revised workflow | Yes | 182.6 | 182.6 / 585.1 | 2.22 / 4.54 | 5.64 | None |

**Randomized web runs.** Scoring criteria frozen first (`Tests/VisualCriteria.md`, SHA-256 prefix `d02ed13d8800`). Source and trial manifests frozen before each batch (`0e01e7d2096a`, then `d6630111367c`). Initial 1/3; revised 3/3; 4/6 overall. The second batch followed diagnosis of the first; new random cases, not independent validation of the task design. No forced advancement, resubmissions or approval waits. Each window pair contained a target and distractor, not an intentional cross-window switch. These trials did not exercise real external site navigation, visual clicking or authenticated pages.

Each web run had at most one timed step. First step = median = p95 for that row. Search measures verified results, not just typing; for read-only cases it measures first observed items, **not** an external action. Time includes fixture loading. First evidence, last synthetic word and reply end are seconds from first update; remaining work is measured through synthesis completion. No success credit for a shortfall or an unsupported answer.

| Batch / kind (requested) | Success | First step ms | First evidence s | Last word s | Remaining after last word | Reply end s |
|---|---|---:|---:|---:|---|---:|
| Initial search AX (3) | No | — | — | 0.54 | No submission or answer | — |
| Initial read AX (4) | Yes | 1046.8 | 1.11 | 0.54 | Read + speak, 14.98 s | 15.51 |
| Initial canvas (3) | No | — | — | 0.54 | 0 items, shortfall reply only, 35.40 s | 35.92 |
| Revised search AX (2) | Yes | 1361.0 | 1.43 | 0.52 | Results + read + speak, 12.51 s | 13.03 |
| Revised read AX (4) | Yes | 988.7 | 1.06 | 0.54 | Read + speak, 14.39 s | 14.91 |
| Revised canvas (4) | Yes | 816.9 | 0.89 | 0.55 | Read + speak, 14.00 s | 14.52 |

The first search stopped before the final injected update because the search field lacked a direct submit action. A separate disposable AX inspection identified an enclosing search landmark. Initial canvas OCR saw the text in a separate diagnostic but full-display overlays prevented passive reading. The scorer also saw a target change during teardown; the revised scorer snapshots results before closing the window. Passive reads now allow a same-window AX hit test without relaxing visual click checks. First/median/p95 capture processing time: initial 27,742.2/5.1/6.3 ms (65 frames); revised 114.5/5.5/6.7 ms (114 frames). This measures frame analysis, not total CPU, energy or display-to-speech latency. Capture was off for AX runs.

The 300 ms goal was met for first named focus in synthetic speech, not for all steps or whole tasks. The two revised web reads and one search all finished after the synthetic speaker. Do not extrapolate to arbitrary pages, live audio or user approval time.

**Secondary AX controls, revised build.** One run per mode, no speech, capture, answers or approval waits. Snapshot tests were 12/13 and 11/13 respectively. The 5-second known-answer baseline had 44 verified, no errors or duplicates; first observation through ACK 145.2 ms, warm median/p95 111.5/113.3 ms. The 60-second model control verified 126 with 28 errors (25 non-presses), zero duplicates; first 747.1 ms, warm median/p95 404.8/411.7 ms. Random routes verified 140 with 8 errors (4 non-presses), zero duplicates; first 445.7 ms, warm median/p95 406.7/412.3 ms. Effective times including misses were 476.2 and 428.6 ms per correct activation. Neither control reached 300 ms per verified press.

### Action-first measurements — December 18, 2026

- An isolated disposable AX scroll comparison used the same loop and driver with either model selection or exact selection, in shuffled pairs of alternating up/down requests. All 20 actions verified in order. Median latency from final transcript to verified effect went from 279.8 to 19.5 ms (10 per path; p95 420.8 vs 28.4 ms). This excludes transcription, startup and the stability wait for partial speech. It is not a general model or click speedup.
- A separate planning-only comparison of 12 exact scroll and button requests across three control counts failed equal-output validation. Inspection found a model choice of down for an up request on the smallest menu. No equivalent-output timing claimed for that batch.
- Full real-time synthetic workflow, including the length of the input: 6.64 s median in both runs of ten, with identical verified order and independent movement checks. Rolling latency text was excluded from the output comparison. The speech-duration floor means this does not measure isolated action latency.
- The disposable icon probe stayed OCR-only for three seconds before an explicit lookup. One on-demand star identification took 1.20 s. This is not a comparison to the earlier color probe. The benefit is avoiding requests altogether when text is sufficient, not a claim of faster image inference.
- Three newly randomized browser cases passed with the short speech contract: first verified search results at 1.09 s, first AX evidence at 1.05 s, first canvas evidence at 1.19 s. The scorer still requires ordered items, page receipts and full citation support in the displayed result. The earlier full-narration runs remain historical. All measurements use development fixtures, not live microphone input.

## Speed pass — 19 December 2026

Any model can be used: right-click → "Model" → "Add a model…" takes a chat-completions address, a model name and a key (kept in the Keychain), tests it once, and adds it to the menu. Each speed fix is a switch in `Tuning.swift`; `--tune before` runs the old behaviour so the same request can be timed both ways.

| Step | Before | After | How measured |
|---|---|---|---|
| Look at the screen | 159 ms | 20 ms | 25 looks each, running stream instead of one capture |
| Model's first command, ChatGPT sign-in | 1776 ms, 18/20 on target | 1453 ms, 19/20 | 20 small real controls; 1176 px picture, reasoning off, priority tier |
| Half-size picture | — | rejected: 15/20 on target | same 20 controls |
| Connection setup | 360–430 ms when cold | 50–70 ms kept open | curl, 3 each |
| Typed request to first action | 2748 ms median (7362 ms in a slow spell) | 1636 ms median | 5 real-app requests, receipts checked |
| Speech recogniser | updates every ~960 ms | unchanged ("fast results" made no difference) | synthetic voice through the speaker, 8 runs |

Same 16 real controls, picture masked to the test windows, nothing clicked: Claude Haiku 5.5 915 ms (14/16), GPT-6.1 Terra through the paid API 1120 ms (15/16), GPT-6.1 Terra through the ChatGPT sign-in 2242 ms (15/16), Qwen 4 1304 ms (10/16); Mistral and Gemini models took 3 to 18 s.

Not measured: a person speaking. Simulated speech follows the recogniser's measured rhythm and was erratic (first action 0.4 to 6.7 s after the last word) because the model services queue overlapping requests.

Later the same evening the ChatGPT sign-in swung between 1.6 and 11.8 s per reply on every setting, and four live spoken requests took 4.5 to 8.0 s to their first action (2.2 to 4.0 s on the earlier build). The priority tier is therefore off by default; `--tune priority=1` turns it on.

**Listening, later the same evening.** A synthetic voice played from the Mac's speaker into its microphone (`--hear --open-mic`, transcripts only, no model; not a person speaking), two runs each. The transcriber updated every 988 to 1073 ms, first words 1325 to 1425 ms after speech began, final about 1.0 to 1.1 s after it ended. The Mac's dictation engine (`DictationTranscriber`, now the default; `--tune speech=0` goes back) updated every 296 to 319 ms, first words 818 to 872 ms, final 1.4 to 2.2 s after. The dictation engine dropped a lone "stop" said after a pause in 2 of 2 tries, so the transcriber runs alongside and passes on only a lone "stop", "cancel" or "wait"; with both running the rhythm was unchanged (299 ms) and the stop was heard in 3 of 3 tries. The two recognisers do not report in order: the late final for a sentence arrived after the stop that followed it and would have started that work again, so speech that began before a spoken stop is now ignored (regression test `SpokenStopTests`, which fails without the rule). The pause before the whole request is put to the model is 500 ms. Not measured: a person's voice on this build, the processor cost of two recognisers, talking over a spoken reply.

## Speed switches — 20 December 2026

Five more switches in `Tuning.swift`, each on its own (`--tune name=0` turns one off, `--tune before` turns them all off). None depends on one model service: a service that lacks a feature simply gets the plain request.

| Switch | Default | What it does | When it stands aside |
|---|---|---|---|
| `endpoint=220`, `steady=250` | on | Real silence at the microphone for 220 ms, with the words unchanged for 250 ms, puts the request to the model as finished instead of waiting out the 500 ms lull | The answer is only acted on once the lull has passed with no more speech. Sound starting again holds it; new words drop it and ask again. `endpoint=0` is the old rule. Only the voice-processing microphone path reports sound (`--raw-mic` does not) |
| `first` | on | Picture before the words, so a service that remembers the start of a request can reuse the picture from the question asked a moment earlier. A cache marker is sent only to a model whose own self-test showed cached tokens coming back (`--probe cache`, also run by "Add a model…") | A service that rejects the usage or marker fields (400 or 422) is asked again without them and remembered as plain |
| `redial` | on | One shared connection per service, kept open by the existing 40 s touch; a request that finds it dead is tried once more on a new one | The session loop separately handles transient failures with backoff |
| `scroll` | on | "scroll down", "scroll up a bit", "scroll down 394 pixels", "scroll down two pages" said on their own are carried out on this Mac with no model question. Unspecified means 0.7 of the pane | The model is asked whenever the words are anything else ("scroll until…", "scroll to the comments"), there is more than one candidate pane, a pane sits inside another, the one pane covers under half the window, the keyboard is in a different pane, the page is a web page, or the screen did not move afterwards |
| `pages` | **off** | The same inside web pages | Experiment: neither Brave nor Safari reports a scrolling pane inside a page (checked on react.dev, whose side list scrolls on its own), so the part that will scroll cannot be known beforehand |
| `snap` | **off** | A click that lands on nothing moves onto the one control within 14 points and says so in the step's result | Experiment: it moves the model's point. Never applied when the point is already on a control |
| `talk` | **off** | Hold right Option while talking; letting go ends the request at once. Hands-free listening is unchanged | Also in the menu |

### What was measured

No person spoke in any of these. "Synthetic voice" is the Mac's own voice played from its speaker into its microphone; "simulated speech" feeds words and sound levels at the recogniser's measured rhythm with no audio; "typed" is `--say`; "API only" never touches the screen. The model was GPT-6.1 Terra through the ChatGPT sign-in unless named.

| Switch | Old | New | Conditions |
|---|---|---|---|
| `endpoint`: whole request put to the model after the voice stops | 1088 ms (746–1237) | 777 ms (506–996) | Synthetic voice, stand-in model, 8 phrases, one round, same sound to every rule. Questions asked about words that then changed: 4 → 8 of about 36. `steady=110`: 641 ms but 15 such questions |
| `endpoint`: taken as finished after the last word | 565 ms | 313 ms | Simulated speech, 8 runs each on 4 real apps |
| New defaults against all five off: first action after the last word | 2421 ms (−81 to 2945) | 1949 ms (−437 to 2818) | Simulated speech, Calculator, Finder, System Settings, TextEdit, 2 rounds, n=8 each, receipts checked. Finished 3525 → 3206 ms. Passed 8/8 → 7/8: the miss was the model saying done after only opening System Settings. One request carried on after a silence; nothing was acted on early |
| `endpoint=0` alone, same runs | — | 2251 ms first action, 3699 ms finished, 8/8 | The model's own swing (hundreds of ms run to run) is as large as the gain, so the end-to-end figure is not proof by itself |
| `scroll`, TextEdit | 2475 ms to first action (1889–2886) | 67 ms (44–69) | Typed, n=6 each, position read independently: 273 points each time, and "394 pixels" moved 393, "up 100 pixels" 100, "two pages" 702 |
| `scroll`, Finder list | 2097 ms (1674–3094) | 76 ms (69–79) | Typed, n=6 each. Distance confirmed on one separate run (392 points, exact); the receipt read the wrong pane during the timed runs |
| `scroll` default on a web page (Safari) | 1969 ms | 1856 ms, asked the model | Typed, n=4 each; no real difference, as intended |
| `pages=1` on a web page (Safari) | 1969 ms (1556–2251) | 94 ms (77–122) | Typed, n=4 each, moved 654 points (0.7 of the pane) every time. Brave: 2186 → 94 ms, n=6, distance not confirmed |
| `first` with the cache marker, Haiku 5.5 | first word 1183 ms, $0.00046 a pair, 0/10 cache hits | 1018 ms, $0.00034, 10/10 hits (2151 of 2208 tokens) | API only, an early and a finished question about a never-seen picture, n=10. An earlier n=5 gave 1357 → 801 ms, so the speed gain is not settled; the 26 % cost drop repeated |
| `first`, other services | — | no cache hits: Gemini 3.1 and 3.5 Flash-Lite, GPT-6.1 Terra via OpenRouter, DeepSeek Flash. ChatGPT sign-in 1/5 | API only. With the marker forced, Flash-Lite's first word went from about 1.2 s to 3.4 s, which is why it is sent only after the self-test |
| `first`, pointing | 15/16 (sign-in), 16/16 (Haiku) | 15/16, 15/16 | 16 real controls in Calculator and System Settings, nothing clicked. First command 1831 → 1694 ms and 1081 → 1093 ms |
| Kept-open connection | new connection: 82 ms (api.openai.com), 179 ms (openrouter.ai) | reused after 10–180 s and 10–60 s idle | API only. `redial` has unit tests only: a dead connection could not be produced on demand |
| `snap` | — | a control's own centre moved 0/87; a point 5 points outside an edge went to the nearest control 227 times, stayed 82, went to a different control 0/309; moved although a second control was about as near 5/74 | `--probe snap` against the real controls of Calculator, System Settings, Finder, TextEdit and Safari; nothing clicked. Those 5 are why it stays off |

Not measured: a person speaking, the talk key pressed by hand, a real click with `snap` on, and cost on the ChatGPT sign-in (it reports tokens, not money). `--stats` keeps voice, simulated and typed runs apart and groups them by `--tune`, so the same requests spoken with and without a switch can be compared directly.

### Find-and-scroll and page loading, later on 20 December 2026

All typed (`--say`), GPT-6.1 Terra through the ChatGPT sign-in, a real YouTube results page in Safari, the target two to three screens below the fold, success judged by where the result's title stood afterwards. No voice.

| Request | Setting | Finished (each run) | Model calls | Correct |
|---|---|---|---|---|
| "scroll down, without using find or search, to the result called X" | as shipped | 7452, 9091, 8316 ms | 4, 4, 4 | 3/3 |
| same, runs taking turns | `seek=1` | 7075, 6733, 6676 ms | 2, 2, 2 | 3/3 |
| "scroll down to the result called X" | as shipped, 15 minutes earlier | 2882, 2664, 4665 ms | 1, 1, 2 | 2/3 |
| same | `seek=1` | 6080, 8424, 6110 ms | 2, 2, 2 | 3/3 |

Left to itself the model does not scroll and look: it uses the page's own Find (or a contents link on Wikipedia, 3 of 3 in one call), which is quicker than the local loop but said done with the result not on screen in 1 of 3 runs here and once in TextEdit. Offered `scrollto`, it used that instead every time. So `seek` halves the model calls only where Find is not an option, and makes the common case slower; it stays off. In the loop runs the time was one model call (about 1.5 s), the local scrolling and reading (3.3 s for three to four screens), then one more model call.

The TextEdit false "done" was not explained: the same keys replayed with no model moved the view 13 of 14 times, a pause between Return and Escape made no difference (5 of 5 each way), and the app logged no failure either time. `loaded=1` was not shown to help: 2, 3 and 3 model calls without it, 2, 5 and 2 with it (the 5 was the model retrying the site's search box), and where the model added its own wait it only delayed the next look by about 450 ms.

### Reading through, waits after scrolling and going back — later on 20 December 2026

Three things the owner hit by hand, and what changed. Switches `read`, `nowait` and `tail` are on; `--tune read=0,nowait=0,tail=0` is how it worked before.

| Hit by hand | Cause | Change |
|---|---|---|
| "scroll through the first 20 posts and tell me what they are about" scrolled, then only described the last screen | The model only ever gets the newest screenshot | `read X,Y N`: this Mac scrolls N screens itself (negative goes up), reads each with on-device text recognition and hands all the writing to the model as text. At most 30 screens or 14,000 characters a time; the next `read` carries on where it stopped. `note WORDS` keeps a fact across screenshots |
| `wait 800` after every scroll | The model's own habit; the screenshot was already taken after the screen settled | The `scroll`, `open` and `app` lines now say so. Put as a rule in the paragraph on speed it cost more model calls on ordinary tasks (25 against 19 over 12 runs each), so it sits on those lines instead |
| "go back up" after "scroll down" went to the model, which wrote the points as notches | The local scroll grammar did not know it | "go back up/down" (the same distance back), "back to the top", "scroll to the top/bottom" and "page up/down" are local scroll requests like the others |

How the reading works, all general: a sharp picture of just that pane at two pixels a point (the running stream is too coarse for small print); the quick recogniser unless the careful one reads clearly more in that pane (on a close-set dark document the careful one got 146 of 236 rows right over eight screens, the quick one 222 of 234, in 28 ms against 150 ms); screens are joined by where rows stand, not by what they say, so rows that read alike are all kept; writing that stays put while the pane scrolls (a header, a side list) is handed over once; the end is called only when neither the picture nor the writing changed after one more try; a window of another app coming in front stops it and says so. A reply with no command in it is now taken as the answer, and an answer after `done` may run over several lines.

All typed (`--say`), GPT-6.1 Terra through the ChatGPT sign-in. No voice. Runs taking turns where both ways are shown.

| Check | Before | Now |
|---|---|---|
| A 300-line TextEdit document with three codes on different screens, "scroll through this whole document and tell me the three codes in it" | 0 of 3 codes in both runs: 75.5 s (19 model calls, 15 waits), 73.1 s (16 calls, 19 waits) | 3 of 3 codes in 7 of 7 finished runs: 11.4, 14.2, 14.4, 16.2, 20.6, 24.7, 28.7 s (3 to 6 calls, 0 waits) |
| "scroll through the first 20 results on this page and tell me what they are about", a real results page in Safari | 28.0 s (8 calls, 6 waits), 37.9 s (9 calls, 10 waits); both answers said they could only see the last screen | 15.0, 17.1, 15.9, 10.1 s (2 to 3 calls, 0 waits); the answers cover the results read |
| The same document read with no model (`--do`), six screens | — | 2950, 2942 ms: about 420 ms a screen. Lines 2 to 176, then 154 to 300 on the second read, all present, in order, none twice; line 1, flush with the pane's top edge, came back as "Line I" |
| "scroll down" then "go back up" on a Wikipedia page in Safari, `pages=1` | 2060 and 1811 ms, one model call each (`scroll=0`) | 213 and 176 ms, no model; the page ended where it began (position read from Safari) |
| "scroll down", "scroll down", "go back to the top"; "scroll to the bottom", "page up", "go back down" | not known locally | 245, 176, 488 ms and 547, 212, 224 ms, no model; ended at the top and at the bottom |
| `wait` after a scroll when the model scrolls by hand (`read=0`), same results page | 16 waits after 21 scrolls (2 runs) | 6 waits after 23 scrolls (2 runs). None in the 11 runs that used `read` |
| Calculator, Finder and TextEdit tasks, 4 rounds taking turns | 12 of 12 pass, 15 model calls; medians 4187, 3571, 3391 ms | 12 of 12 pass, 15 model calls; medians 4060, 2092, 2686 ms. Run-to-run spread is larger than the gap, so no speed gain is claimed |

Runs left out of the table, and why: one early document run read everything but its plain-words answer was rejected (fixed: such a reply is now the answer); one read the owner's chat window, which had come in front of the test document (fixed: a reading stops when that happens); one ended after six seconds with no answer and no error while the Mac was in use, cause not established; one old-way run stopped at "You took over" for the same reason. An earlier form of the reader, before screens were joined by position, went 30 screens for 20 results (40.2 s, 7 calls).

Also tightened, measured on the same document with no model: the reader waited for the whole display to be still, so anything moving elsewhere held it for the full 0.8 s; it now watches only its own pane (six screens 7035 and 7093 ms before, 2950 and 2942 ms after, the same text back). The settle before the next look now goes by the plan's last step (`tail`): an app opened earlier in the plan has already been waited for. `tail` was only measured together with the wording on the Calculator task and is not credited with a number of its own.

Known limits: a sticky header taller than the strip two screens share (a tenth of the pane) can hide a row; rows that are identical and repeat at the very end of a pane can come back twice; the first row of a document that touches the pane's edge can be misread; a remaining `wait` the model writes is still carried out, since nothing may second-guess it. Not measured: any of this with a person speaking, or in Brave.

## Licence

Skynoob is free software under the GNU Affero General Public License, version 3. See [LICENSE](LICENSE). Copyright © 2026 KenKaiii. It comes with no warranty.
