# Engineering notes and benchmarks

Archived from the [Skynoob README](../README.md). These notes cover several versions. Older measurements and experiments don’t describe the current defaults.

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

- **First run.** A new owner gets a setup: welcome, the three permissions, a model, one practice request, then the mark flies up to where the control lives. `--setup [welcome|access|model|practice|ready]` shows it again from that step. An ordinary launch without Screen Recording or Device Control opens the access step alone, without music, and goes back to work from there. Allow opens that permission's list in System Settings with the app's icon in a small panel under it (`DropGuide`), to drop on the list; the Mac's own request is only used with VoiceOver on, because dragging needs a pointer. A running app can go on hearing no after Screen Recording is given, so a fresh copy is asked (`--allowed`); when it says yes, System Settings is closed, because its own “Quit & Reopen” would close the new copy, and Skynoob reopens at the same step and place. macOS may still ask for Touch ID or a password after the drop. It also asks a second question (“requesting to bypass the system private window picker”) when an app first opens a screen stream, whatever Settings says; only an entitlement Apple grants to screen-sharing apps skips it. The access step opens and closes the stream once as soon as Screen Recording is on, so the question comes there and not during the practice. The restart opens a new copy (`open -n`): on 26 December 2026 a plain `open` was seen to bring forward the copy that had just quit and start nothing, when System Settings closed at the same moment (once in a real setup, then once in 12 repeated restarts); with `-n` 40 of 40 came back, 15 of them with System Settings closing. The practice is one button: “Try it” hands the real agent one request, “Put lunch with Sam on Friday at noon”, on a small calendar that belongs to the setup. Nothing is typed or said there. The calendar runs as a separate small app inside the bundle (`Contents/Helpers/Skynoob Practice.app`, the same program under another bundle ID), because screenshots leave out every window that shares Skynoob's own identity. It reports what was added on its standard output, and the setup believes that rather than the agent's “done”. The agent is only given the controls of ordinary windows, so the calendar comes to the front as one while the agent works and floats over the setup again afterwards. The agent's written answer is not shown during the practice, and a first attempt that adds nothing is tried once more without a word. `--setup practice --try` presses the button by itself. Checked on 20 December 2026 on the signed build, button press only, Clef Flash through OpenRouter: one run failed before the calendar had its own identity (the model never saw it) and one while the calendar still floated (the model was given none of its controls); after both fixes 5 of 5 runs added the event, the calendar reporting it about 2.5 to 3.5 s after the press (polled twice a second), and a sixth pressed on the real button went on to the last screen with no window left behind. The second attempt was not seen live. The music is synthesised in the app (`Ambience.swift`); the mute button in the corner is remembered.
- **Look.** The mark is Orbit, a glass sphere with a tilted ring and a small moon riding it, in Ember: gold to amber on a near-black brown. While it works the globe stays upright and the rings carry the action: they swell, lights chase round them and the moon laps faster, while on the globe the three dots rise in turn, its weather drifts and its inner light breathes. The app draws its own icon and the installer's background (`--art FOLDER`), which `build.sh` and `dmg.sh` use, so they always match the mark on screen.

- **Use.** Hover over Nimbus to reveal the glass field without taking focus. Click to type, or click the mic to listen. The bars respond to your voice. Click the orb to switch back to typing, or the square to stop. Drag to move it. Click **⋯** beside the mic, or right-click or Control-click Nimbus for options. Errors appear in separate pills. To mute the chimes, choose **Settings → Sound effects**. **Type a request** opens the same inline field. Press Return to send, or click the mic to switch to voice. Work starts on the first clear words. Before something that cannot be undone and reaches other people, spends money or destroys data, the model asks one yes-or-no question and waits; that is the model's call, not a keyword list. The microphone uses system voice processing to cancel the Mac’s own audio. If echo cancellation can’t start, the mic stays off and a notice explains why. Voices that do not come from the Mac, such as a TV or other people, are still heard; right-click → **Voice → Microphone mode…** opens the system picker where Voice Isolation reduces them.
- **Change direction.** Speak a correction or type it in **Update task** and press Return. Skynoob keeps the goal, earlier corrections, results and queue, drops the unfinished plan and looks again. **Reply to Skynoob** answers the current question. If the task or question changes under a draft, Return keeps it unsent. Clear the field to start again. **⋯ → Replace task** pauses the old queue and starts a separate request; **Sessions → Queue a request** adds one instead.
- **Interrupt or take over.** Move the mouse over the active target to release held input and pause. After 500 ms without further movement there, work can continue from a new picture. Moving does not answer a question or erase a scheduled check. A fresh click or keystroke in a target app, including one being watched, pauses the **whole queue** until you resume it in **Sessions**. Using other apps does not cancel work. Partial actions may already have reached the app; Skynoob reports that uncertainty instead of replaying commands.
- **Stop.** Press Escape **once**, even while typing in Nimbus, or use the square. This stops work and listening without quitting. Saying “stop” or “cancel” alone also stops; “wait” alone pauses work but keeps listening. Only mouse movement allows automatic continuation.
- **Dictation.** Right-click Nimbus → **Voice → Dictation…**. Automatic matches the Mac’s region when an accent for its language is installed for both speech engines. Pick another installed accent if it suits your voice better. Edit the local vocabulary (one short phrase per line, up to 100); clear it to turn hints off. Saving a change restarts listening. Skynoob reserves the installed accent for both speech engines before listening. Speech the Mac does not have yet is downloaded once, in the setup or when listening first starts. Apple Dictation can revise words until the parallel stop recogniser marks the end of a phrase. Only the timing and lone interruptions come from that recogniser; planning still starts on the first partial words. `--tune accurate=0` compares the original system locale, frequent finals and no hints.
- **On-screen replies.** Answers and confirmation questions appear on a card next to what they refer to: dark on a light part of the screen, light on a dark one, and gold for a question. A longer answer grows downwards as it is written, and a one-line answer shows once it is whole. Replies and labels render Markdown locally, including emphasis, lists, headings, quotes and code. Links display their text without opening anything. Without a position, Skynoob uses the last target or your pointer when the reply starts. Hover and click the upper-left **×** to dismiss. Closing a question cancels the pending request. Right-click the mic to page through long replies. A new request replaces the reply. Answer a confirmation by speaking, with **Reply to Skynoob**, or by pressing Tab for yes, which the card shows as a key of the keyboard. Tab counts from one second after the question shows and stays an ordinary Tab within two seconds of other typing. What you plainly ordered is not asked about (`--tune ordered=0` asks as before). When you close an answer, the model is told with your next request.
- **Drawings.** Ask “Circle the button and show me what it does” or “Highlight the total.” The model can draw freehand, lines, arrows, circles, boxes, polygons and highlights with seven pens, and write labels next to what it means. Marks follow their window, stay out of screenshots sent to the model and let clicks pass through. They have no countdown: they hide with their window, and while what they were drawn on is out of sight after a scroll, another tab or another page, and come back once it stands still again, wherever in the window it now is. They are removed when the window closes. Hover a mark and click its upper-left **×**, ask to erase it, or right-click the mic to erase one, the front window’s drawings or all of them. Stopping clears the overlay.
- **Models.** Default: GPT-6.1 Terra through a ChatGPT login. **Log in with ChatGPT** in the setup or under **Model** opens ChatGPT's own login in the browser and gives Skynoob its own login (kept in the login Keychain, renewed by Skynoob, listed under its own name at `chatgpt.com/settings/usage`). Since December 26 it is the only ChatGPT login used; before, the one GG Coder keeps stood in for a missing one. The setup offers two ways in and no model choice: ChatGPT, or an OpenRouter key (marked Recommended). With a key, no ChatGPT login and your yes to paying, Jev picks and GPT-6.1 Terra writes through OpenRouter, so a key alone does everything. A login that ends never leads there by itself (December 28). Added 20 December 2026: the request is accepted by ChatGPT's login page under the name Skynoob and the parts are tested (`SignInTests`), but no full login in the browser, and no request on a key alone, has been run yet. Optional: Jev 1.16 through OpenRouter races the selected model on every look and wins when a click or scroll is enough; it is faster and has clicked the wrong neighbouring button in every check so far. Clef Flash is a different picker with the same handoff. Added 20 December 2026: right-click Nimbus → **Model** lists the models as one choice and, below them, Jev and Clef Flash as on or off beside whichever model is chosen, GPT-6.1 Terra or one you added (`--picker clef-flash`, with `--brain model:Name` for the model; the older `--brain clef-flash` still means Clef Flash with GPT). Such a run is recorded as, for example, `Clef Flash + Haiku`, and both services receive every look. With GPT-6.1 Terra paid through OpenRouter, Jev stays on, because that writer is only reached behind a picker. Clef Flash sees the screenshot and chooses among controls located by the Mac for that picture, rather than predicting a box. Uncertain or missing targets go to the selected model. **Last request** shows which model supplied the steps, and `--stats` counts why a picker handed over (`think`, `unsure`, `no target`, `not listed`: labels only). Use `--probe point --with clef-flash --mask` to test the picker without a writer or actual clicks; each of its lines also gives the input tokens the service reported and the size in bytes of each part of the request. The OpenRouter key is kept in the login Keychain and is reused only at `https://openrouter.ai/api/v1`. Added services have one key per endpoint, including scheme, port and base path. If you used a build with host-only keys, re-enter the key once with **Add a model…**. Old keys are left untouched because their endpoint cannot be verified. While you talk up to four questions overlap, roughly two a second, so a spoken request uses several times more model calls than a typed one.
- **Sessions.** Right-click → **Sessions** to start a new conversation, return to a saved one, resume any interrupted task or queue or work in a temporary session. Switching models keeps the selected conversation, including the last answer. Switching mid-task pauses it. Resume takes a fresh picture; it does not replay stored commands or treat previous confirmations as permission. Quitting, a crash or switching models never resumes work on its own. Temporary sessions are separate from saved ones and vanish on switching out, starting a new one or quitting.
- **Unattended checks.** Ask once, giving a condition, interval and deadline. Keep Skynoob open, the Mac awake and the screen available. No daemon, sleep changes or production look limit. A long `wait` (milliseconds, over 10 seconds), `wait until` (ISO 8601 with offset or monotonic reference seconds) or local `tool watch` releases input, ends that plan and takes a fresh look on wake. Missed checks collapse into one. Short waits retain their existing first-command time credit. No model requests between checks for the waiting task. The model decides what to do with the next picture, not a stored macro.
- **Queue.** In **Sessions**, choose **Queue a request** to add a separate task. **Prioritize** moves queued work ahead at a plan boundary. One task acts at a time; others can use a wait, and due checks run between plans. **Pause queue** stops pending checks as well. **Resume task** and **Resume queue** are manual, including after a stop, quit, crash or model/session switch. The encrypted task keeps order, state and the next check, not a stored screenshot or approval. A resumed visual watch needs a new baseline. Escape, a lone spoken stop/cancel/wait or taking over a target app stops the queue. An unanswered confirmation holds the queue without polling or timing out.
- **Decision models (21 December 2026).** Under **Model**, choose a preset (including Gemini Decision 2), or **Other decision model…** with an OpenRouter `provider/model` ID (`--picker gemini-decision-2` or `--picker provider/model`). Custom models must support images, choice and noul; they use this look’s Mac controls rather than requiring boxes. The ID is not probed on entry. All use the same `DecisionActions` for shortcuts, history, tabs/windows, editing, playback, volume, pointing, held input, adjustable scrolling, short waits, literal URLs and region copying. The model chooses; there is no new request parser. Repeats take fresh looks. History shortcuts return to the model that chose them for a check. A writer may still start speculatively. Focused-player shortcuts and window shortcuts depend on app support; when a target or argument is unavailable the writer takes over.
- **Connection loss.** Temporary network failures, timeouts and temporary server errors retry with delays from one second up to a minute. From the second failure in a row, or the first timeout, a notice says what is wrong and stays until an answer comes. The model gets an uncached picture and receipts, not the unfinished reply. Authentication, usage limits and permanent errors pause work for manual resume. Check partial effects before resuming.
- **Memory.** A model can `note` a finding for a task, `remember KEY VALUE` for preferences you ask it to share across sessions (`-` unsets a key), and `recall WORDS` or `recall #ID [offset]` to search and page through the selected session. An unset preference can still appear in an earlier conversation. Each picker receives the same context; writing notes, answering and requesting history require its GPT writer. The model you switch to does not need the previous provider's conversation ID.
- **Context.** Automatic per endpoint and model. The warm-up reads the selected model’s advertised window and input limits, not the largest window in the catalog. Each look budgets for the actual picture size, instructions, controls, request and reply. Reported input (including cached tokens) and output recalibrate the estimate. Each picker and its writer have separate budgets. The target is at most 90% of the window. When metadata is missing, Skynoob starts with a 16,384-token estimate, learns from usage and backs off on a context rejection. A retry before any command takes a fresh picture. A request that cannot fit by itself can still fail. Earlier work is compacted to task outlines, notes and receipts without changing the local archive. `--probe context` checks the selected model’s catalog without capturing the screen or sending a prompt.
- **Storage.** Saved requests, replies, notes, text from `read`, places and action receipts may contain sensitive content. They are encrypted on this Mac in `~/Library/Application Support/Skynoob/Memory/sessions.sqlite` with a login Keychain key. No screenshots, audio, provider tokens or separate confirmation answers go into this archive. Saved sessions have no automatic expiry. `previous.sqlite` is a local snapshot updated on a finished request at most once a day, not protection against disk or Keychain loss. If the archive cannot open, Skynoob reports it and uses a temporary session. A damaged task, file list or set of preferences is left out and never written over, **Sessions** says how many there are, and the last snapshot from before the damage is put aside as `before-damage.sqlite`. Scripted checks are temporary by default; `--say` can opt in with `--saved-session`. `--temporary` keeps a run separate.
- **What leaves the Mac.** Each look sends the current request, a fresh screenshot, selected session context (including retrieved text) and shared preferences to the chosen model service, with the decision model receiving the current task view described in PRIVACY.md when it races the selected model. Switching providers shares that context with the new provider. Temporary mode prevents conversation storage on this Mac, not processing by the selected model. Audio stays local.
- **Input.** The agent has its own cursor (a gold-to-amber arrow with a light rim: it glides between targets, shrinks and leaves a ring on a click, and draws a gold tail while dragging). With a streaming reply, the arrow can start moving as soon as both coordinates are complete. Pointer input waits for the whole command. After speech settles, literal text can start arriving before the model finishes its line. Straight drags ease in and out, taking 30 ms and then 6,000 points per second; `--tune cursor=0` restores fixed 20-step drags and disables previews. Clicks, drags, scrolls and keys are posted straight to the app under the point with `CGEvent.postToPid`, window-addressed through the private `CGEventSetWindowLocation` symbol and two undocumented event fields; menus, the Dock and other system chrome get an accessibility press. The hardware cursor is never moved and no window is brought forward. If a point cannot be reached this way the step fails and the model is told; there is no fallback to the real cursor. System-wide shortcuts (Spotlight, the app switcher) do not go through this path. The private symbol can break in a macOS update.
- **Permissions.** Screen Recording (right-click the mic → **Settings → Allow Screen Recording…**), Device Control (Accessibility) to send input and catch Escape, and Microphone when first listening. `--diagnostics` prints grant states without requesting anything.
- **Checks without a microphone.** `open -W -n Skynoob.app --stdout out.log --args --say "open Notes"` runs one typed request through the real path and quits. `--do '{"actions":[{"do":"click","x":400,"y":300}]}'` replays fixed actions (screen points) with no model. `--speak "…"` feeds the words one by one at talking speed and then marks them final, to check acting while talking without a microphone. `--stats` prints median, 90th percentile and worst timings of recorded runs, live speech apart from simulated and typed; stops, takeovers and interruptions count separately and do not enter finish times. Older runs omit interruptions. The log at `~/Library/Application Support/Skynoob/runs.jsonl` contains metrics and labels, not request text or screenshots. `--probe words` reads the front pane without saving its image. Add `--keep FOLDER` to write a private PNG to an existing folder. `--hear` shows words shared by consecutive partial results and every final result (no model, no actions). This only steadies the display. Add `--words` for every raw revision with timings or `--raw-mic` to compare against the microphone without voice processing.

For the scripted interruption trial, compile `swiftc -swift-version 6 -package-name skynoob -whole-module-optimization Sources/Agent/*.swift Tests/ToolTrial.swift -o .build/ToolTrial` and run `.build/ToolTrial --fixture --interruptions` on an idle desktop with existing grants. Simulated pointer movement interrupts an AppKit hold; a typed update interrupts a WebKit hold. The child reports press and release events, surface changes and the corrected click. The trial checks fresh pictures, no obsolete or post-stop input, and unchanged focus and hardware cursor. This is not a live speech or model run.

For the scripted monitor trial, build the standalone `ToolTrial` as below and run `.build/tool-trial --fixture --monitor` on an idle desktop with existing grants. Only the disposable child window may receive tagged input. The probe watches a delayed change on AppKit and WebKit, checks the child's click receipt and stops before the next scheduled action. It does not call a live model or listen to speech.

### Desktop tools

Right-click Nimbus → **Tools**. Decision models can send input and copy regions directly. They hand off via `think` for other tools and private results. Small contexts get shortened descriptions and paged results. A model look sends one fresh screenshot, never a live audio or video feed.

- **Input:** ask to hold or release a key or button, modifier-click or scroll, long-press, or drag through a series of points. Holds stay on one window, appear on the next look and expire after 30 seconds. Stop, takeover in the target app, errors, switching screens, confirmation and completion release input. Background apps can ignore shortcuts. No hardware cursor fallback.
- **Vision:** switch displays for this request, zoom into a region or return to full view. Coordinates refer to the current picture. Layout changes invalidate queued positions. Inspect the selection or focused control through Accessibility without copying. Watch a region locally for change, stillness or text appearing/disappearing for the requested duration. Watches over 30 seconds sample once a second by default; `intervalMs` can change that (minimum 100 ms). Missing frames and unreadable text do not count as evidence.
- **Session files:** view, create, edit, trash or restore text. The model can also page, append, replace one exact match and rename. These are virtual names, never Mac paths. Edits check revisions. Limits: 512 files, 512 KiB each, 4 MiB total including Trash. Temporary files stay in RAM. Saved files use session encryption and the same local snapshot; edits can trigger the daily snapshot.
- **Skills:** say “Save that workflow as a skill” or choose **Skills → Save last workflow** after a task. The writer uses session history to draft reusable instructions and checks rather than replaying the task. It can import a trusted `SKILL.md` or folder by full path, too. Agent-created and agent-imported skills are immediately available; turn them off in Skills. To import manually, drop or paste a path in **Import skills** and switch on the workflows you want. Use separate `name:` and `description:` lines between `---` delimiters, then Markdown instructions (256 KiB maximum). Generated skills are private local Markdown files under `~/Library/Application Support/Skynoob/Skills`, not encrypted session files. Do not include secrets. Descriptions can reach the model; instructions load on request. Bundled scripts are not executed.
- **MCP servers:** ask Skynoob to add a named MCP server with its HTTPS URL (HTTP only on loopback), or an installed executable’s absolute path and literal arguments. No shell expansion or installation. New entries start off. Review the address or command and switch on in **Tools → MCP servers**. For manual setup use **Add server → Web** or **Local** (one argument per line). Local programs run as your Mac account. Never put secrets in requests, arguments or addresses. Use **Set token** for HTTP bearer tokens; each gets its own Keychain entry. **Test connection** launches or contacts the server to list tools without enabling it. Switch off to disconnect. Supports stdio, Streamable HTTP (JSON/SSE), per-request discovery metadata and legacy initialization. No automatic call retries; check for partial effects after timeouts. Wire responses are capped at 1 MiB, text results at 256 KiB. Use `tool result {"offset":N}` to page without repeating a call.
- **Temporary sessions** can use your saved setup. New skills, server registrations and switch changes stay in memory and are discarded on session change or quit. Token editing is only available outside temporary mode.
- **Sharing:** servers receive explicit arguments and protocol metadata, not automatic attachments of screenshots, prompts or history. Arguments can include data the model has read. File text, skill content, inspected selections and server results can reach selected models, including both sides of a picker race. Tool receipts omit payloads, but answers, requests and notes can still contain sensitive text. Results are data, not approval. The model still asks before irreversible effects that reach others, spend money or destroy data.

### Code quality

Run `make check` on the Mac before pushing. It runs `make lint` (SwiftLint 0.65.0 and ShellCheck), the Swift tests, a release build and `make trials`. Compiler warnings and lint findings fail the check. CI runs both linters on Linux, and the tests (one at a time), release build and trial checks on GitHub's macOS 27 runner with Xcode 27.2. That runner is a virtual Mac without on-device speech, so the test that needs it is skipped there and the exact lateness of a pause is only checked on a real Mac.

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

### Single route versus the Clef Flash race — December 20, 2026

**Off by default (`--tune route=1`).** After the usual look, a standalone Tab or arrow-key request can run locally. An exact click on a unique visible foreground control goes to the picker if one is configured. Only a handoff or picker failure then starts the writer. Other requests, including turns with prior steps, answers and recovery, go straight to the writer without hedging. Matching chooses who to ask, not which model actions to run. The existing confirmation, cancellation, speech revision and failure paths still apply.

**New API comparison, not voice or desktop timings.** Four generated task pairs, the same board and scorer as above, no separate warmup. Each side ran first twice. Both finished 4/4 correctly. Nearest-rank first command median/p90: 967/1421 → 996/1752 ms. Completion: 967/1476 → 996/1871 ms. The middle pair of completion differences was −83 and +196 ms. With two wins each, no speed or reliability advantage is established. The history case lost the fast pick and took 904 ms longer.

| Matched task | Race completion (ms) | Single route (ms) | Change (ms) |
| --- | ---: | ---: | ---: |
| Exact click, first layout | 1050 | 812 | −238 |
| Focused field | 1476 | 1393 | −83 |
| Exact click, second layout | 800 | 996 | +196 |
| Click with prior steps | 967 | 1871 | +904 |

GPT sends 4 → 2, Clef sends 4 → 2, reported Clef charges $0.000427842 → $0.000166516 (−61%). GPT reported 3605 in / 9 out on **one** race call versus 9581 / 21 on both routed calls. The race canceled three GPT calls with unknown usage. Fewer sends do **not** prove fewer GPT tokens or lower total cost. This used the remaining seven plan requests (one catalog, six inference), six Decisions and $0.000594358 of reported charges. Cumulative ledger: **180/180 plan, 117/120 Decisions**, $0.748850 reserved, $0.011318551 reported, nothing pending. No more plan calls under this allowance.

**Historical projection only.** On the earlier fixtures, keep the recorded winning pick time for exact clicks and substitute the independent GPT-only time for writer requests. Exclude one reveal task with a hedged writer. Among 19 eligible pairs, estimated completion median/p90 was 591/2562 → 1512/2161 ms, nearest-rank paired change +50 ms. This reuses prior outcomes, not a second reliability test. All six history cases were slower in the projection.

`Tests/ModelLatencyTrial.swift` adds `--live route` for an authorized comparison under the same ledger. The following only score existing recordings, with no network calls:

```sh
node Tests/ModelLatencyReport.mjs < .build/model-latency-route.jsonl
.build/model-latency-route --project-route < .build/model-latency-pairs.jsonl | node Tests/ModelLatencyReport.mjs
```

### Lean picker context — December 21, 2026

**Removed on 21 December 2026 after the result below; it was off by default (`--tune lean=1`).** Jev and Clef Flash choose a single next action on the current screen or hand off. This experiment sends the request, picture, controls, current app, speech and input state, and current-task action receipts instead of the rest of the session. It also shortens the handoff instructions. The full writer prompt, target lists, confirmation path and race are unchanged. Prompt wording and history changed together, so a difference cannot be attributed to history alone.

**Jev API only, one generated screen, 30 synthetic prior tasks.** On the same four-button target, the first lean call handed off in 822 ms. On the paired run, the original picked the correct button and finished in 417 ms; lean handed off as unsure in 403 ms. Input fell from 6,301 to 3,308 tokens ($0.000132321 to $0.000069468 per call). A handoff isn't a finished request. There were no GPT calls or desktop actions; no end-to-end speed improvement was established. These were the last three Decisions calls: cumulative 180/180 plan and 120/120 Decisions, $0.781883 reserved, $0.011589808 reported, zero pending.

**Offline only.** With 32 generated layouts, each repeated with zero and 30 synthetic prior tasks for each picker, all 128 old/new pairs decoded the scripted selection correctly. With 30 prior tasks, mean request bytes fell from 50,284 to 38,512 for Jev and 50,772 to 38,782 for Clef. This tests encoding and handling synthetic replies, not model accuracy, live voice or network performance.

### Picker-first speech routing — December 21, 2026

**Off by default (`--tune pickerfirst=1`).** The selected picker goes first on each look, including partial speech. It can supply the next step itself. A handoff or picker error starts the selected writer with the original context and picture; confirmation replies still go directly to the writer. This path takes precedence over `route=1` and uses no local request parser. No changes to the default race.

**Local simulated speech, not live models.** The direct loop used a generated image, recording hands, two transcript revisions and scripted responses. Jev delays 300/532/610 ms and Clef Flash delays 275/442/591 ms were paired with writer delays of 1350/1570/1800 ms, alternating the first variant. Four scenarios: navigation, navigation followed by writing, writing only, and correcting an unfinished request. No API calls or microphone audio. All 24 matched pairs produced the expected moves without stale input. This tests scheduling, not inference accuracy or actual spend.

| Nearest-rank median / p90 from final words | Race | Picker first |
| --- | ---: | ---: |
| First action | 626 / 1801 ms | 621 / 2400 ms |
| Completion | 1361 / 1803 ms | 1667 / 2415 ms |
| Mixed: first action | −397 / −228 ms | −393 / −227 ms |
| Mixed: completion | 1573 / 1805 ms | 2015 / 2418 ms |

54 captured looks and 54 picker calls per variant. Writer starts fell from 54 to 36, including calls canceled before a result. All six mixed tasks started before final words on both paths. The median within-pair completion penalty was 312 ms overall and 442 ms for mixed tasks. The writer now waits for a handoff before starting, so this is not a fix for a stalled picker.

### Adaptive picker — 21 December 2026

The default pair gives the picker up to 550 ms alone on partial speech, not on settled words or recovery. A handoff or failure starts the writer immediately if needed. Once the first non-draft writer command arrives the picker has a 40 ms tie window; losing commands are discarded, even if canceling the HTTP request takes longer. This bounds waiting for a picker, not waiting for the writer itself. `--tune adaptive=0` restores the earlier race and context. No local language classifier.

Jev and Clef Flash choose single clicks (including right and double), scrolling, drags, Return, Escape or a named app, indicate completion or hand over. During speech only single left clicks, scrolling, named apps and handoff are offered. They see the current request, picture, controls, active app, input state and action receipts. Earlier requests, saved preferences, notes, tool catalogues and raw tool output stay with the writer. Writing, memory, skill creation and use, files, MCP, reading, advanced input and confirmations are writer commands. Confirmation replies and looks immediately following tool, reading, preference, recall or note receipts go to the writer without a second model call.

**Live API spot check, generated typed fixtures only.** GPT-6.1 Terra via ChatGPT sign-in or OpenRouter, both paired with Jev 1.16. Same four generated inputs per condition. Time from submitting a prepared turn to the first non-draft command (including streamed typing), in ms. The scorer checked each whole response for the requested action, without touching real apps, memory or skills. No microphone or desktop effects measured.

| First command | Login before | Login final | OpenRouter before | OpenRouter final |
| --- | ---: | ---: | ---: | ---: |
| Click | 1647 | 1999 | 61345 | 1486 |
| Type | 1441 | 1418 | 2362 | 1179 |
| Save preference | 1653 | 1322 | 1299 | 1863 |
| Create skill | 2433 | 2008 | 2282 | 6211 |
| Median | 1650 | 1708.5 | 2322 | 1674.5 |
| Slowest | 2433 | 2008 | 61345 | 6211 |

The first comparison alternated the old race with a candidate that delayed the writer on finished requests as well (median 2145.5 / 2053.5 ms). That delay was dropped. The final version, with a clearer next-action prompt, was measured afterward on the same tasks, not interleaved with a new baseline. Median within-task change: −177 ms signed in and −309.5 ms via OpenRouter. The difference of medians is +3.5% and −27.9%, respectively. Four samples do not establish a speedup. The 61 s baseline had response headers at 616 ms; it was not blocked on Jev. The final OpenRouter skill response also took 6.2 s. No claim that routing cures network or service delays.

24/24 correct command sequences across the three conditions. Jev handed all 24 to the writer; in the final run it was unsure on both clicks and chose to hand over the other six. No writer calls saved here; the partial-speech optimization and stall fallback were tested locally, not exercised by this API sample. Reported OpenRouter charges in the before/final samples: $0.000287070 / $0.000286335 for Jev beside sign-in, $0.006908333 / $0.006857430 for both models via OpenRouter. Sign-in does not report a dollar cost. The OpenRouter writer used the same 512-token ceiling and price limits for both arms.

`ModelLatencyTrial --live spot` and `--live recheck` share the separate locked `.build/adaptive-spot.calls` allowance. Used 14/14 plan requests including two catalogue checks, 12/12 OpenRouter writer requests and 24/24 Jev requests. Total reported OpenRouter cost $0.024483931; $0.984264 reserved against $1. Neither allowance has calls left. The trial defaults to offline checks.

### Mixed requests — 21 December 2026

Jev can now identify the current click by a listed control when its box is missing or uncertain. Existing action and box thresholds are unchanged; an uncertain control, an absent ID or no match still hands off. A separate choice predicts whether the operation **after** this one is a screen action. A confident prediction attached to the first delivered action gives Jev up to 650 ms before the writer starts on the next look. This does not reuse a target or command: the new screen is always observed and evaluated. A handoff starts the writer immediately. Failure, another action, an interrupted plan or a new task cannot carry that priority into a later step. `--tune forecast=0` returns to the preceding adaptive mode. The speech head start, 40 ms tie window and writer-only context remain.

**Real API, generated screens, not live speech or desktop input.** `Tests/ModelLatencyTrial.swift` ran `--live mixed-before` and `--live mixed-after` with the same two requests on each writer connection, reversing connection order. Each request kept its text and accumulated confirmed receipts. The next picture appeared only after the scorer verified the click against the intended button's bounds or verified the exact text (including streamed fragments). Extra, incorrect and prematurely finished actions fail the case. Neither model was forced to win. The old build ran first. All 24 actions were correct: every click came from Jev and every typing action from GPT, before and after. The uncertain-box fallback was exercised locally, not needed on these live clicks. This does not establish a fix rate for the previous single-click uncertainty.

| Writer + sequence | Before, ms | After, ms | GPT starts before → after |
| --- | ---: | ---: | ---: |
| ChatGPT sign-in, Jev → GPT → Jev | 2576 | 2065 | 3 → 3 |
| ChatGPT sign-in, GPT → Jev → GPT | 3486 | 3173 | 3 → 2 |
| OpenRouter, Jev → GPT → Jev | 3511 | 3306 | 3 → 3 |
| OpenRouter, GPT → Jev → GPT | 5648 | 49149 | 3 → 2 |

Times sum the three API turns through their returned commands, including the end of streaming, not dispatch, confirmation of completion or any further look for `done`. The last reply contained `done` on one of four baseline sequences and none of the four updated sequences. Median time to first non-draft command per look (six each) was 954 → 857 ms signed in and 1222 → 1330 ms via OpenRouter. Slowest commands were 1418 → 1452 and 2938 → 46516 ms respectively. On the outlier the first OpenRouter writer upload took 54 ms, response started at 591 ms, the command arrived at 46516 ms, and Jev had handed over at 411 ms. This is not a 46-second wait for Jev. No claim that provider latency improved; the sample is too small, and the total time rose.

GPT starts fell from 12 to 10, including canceled races. Reported OpenRouter charges were $0.005719502 before and $0.005854632 after; canceled writer costs are unknown, not zero. The separate locked `.build/mixed-spot.calls` allowance used 13/14 ChatGPT requests (two catalogues), 11/12 OpenRouter writer calls and 24/24 Jev calls; $0.924264 reserved against $1. No further paired calls available. Local loop coverage includes both switch directions, actual streamed typing receipts, cancellation and failure recovery.

### Compound requests and interruptions — 21 December 2026

Back and Forward shortcuts end the plan, including any queued `done`, and use an uncached look after settling. A click immediately followed by a switch to an app or address also gets a new look before leaving. The model decides what remains from the new picture and receipts. The adaptive pair gives a decision up to 400 ms before starting a speculative writer when the current screen offers enabled controls and none is focused (`--tune screenlead=0` disables this new lead). A handoff starts the writer immediately. Existing priorities for partial speech, forecasts, corrections, verification and private context take precedence. No request or control text is matched to choose a route.

**Local scripted comparison, not provider performance.** Five batches of 30 concurrent looks, three presets, short and 32-step histories, constant 120 ms writer. All 150 moves matched before and after. Writer starts went from 150 to 90. Median milliseconds (slowest in parentheses), 30 observations each: fast action 71 (74) → 72 (76), later action 139 (143) → 140 (144), focused field 127 (134) → 129 (133), recovery 127 (135) → 128.5 (132). The tradeoff was an unfocused handoff: 126.5 (135) → 191 (196) with a scripted 55–57 ms decision. Separate 12-run batch times including startup were 151 → 207 ms median, 157 → 213 ms p95, identical commands. This saves calls on fast screen actions, not a general speedup.

**Real models, generated screens and simulated final transcripts, not real apps or speech.** Before the change, all four workflows finished correctly. Median first action 382 ms, slowest 1388 ms. Draft created at 2824 ms (finished 5669 ms); title correction to draft 1805 ms (finished 2855 ms after correction); goal replacement to click 381 ms (finished 1031 ms after replacement); stop to stopped 305 ms. Nine of twelve writer starts were canceled. In one sequence Back and opening the editor came from the same picture.

A subsequent live replacement test saw the intermediate screen, but clicked the wrong adjacent control, then the correct one, and hit the writer limit before completion. **Failed**, not a paired speed result. Four further decision-only probes with generated history reproduced the miss once. The listed control was correct in all four; in the miss its confidence was 1.0 while the predicted box hit a neighbour at confidence 0.35. Clicks now use the model's confident control when a weaker box (below 0.7) lands outside its bounds. The final resolution was checked locally, not rerun live. No account actions, posts, real screenshots or prior sessions used.

The separate `.build/compound-routing.calls` allowance is spent: 24/24 decisions, 14/14 ChatGPT starts, $0.264264 reserved against $0.30. Eighteen decision responses reported $0.002848356 in total; six canceled requests retained their full reservations and have unknown charges.

### Dynamic writer timing — 21 December 2026

Fixed head starts are the default. With `--tune dynamic=1`, the existing 400/550/650 ms limits are ceilings and remain the cold start for two decisions. A lead of zero stays zero. A handoff starts the writer immediately if it hasn't already started. The only thing learned is when to launch the writer; no response, location or intent is reused.

The app keeps separate decision and writing windows on the endpoint/model profiles already used for context sizing. Switching away and back within the app recovers recent samples. Each window uses at most five results younger than ten minutes; nothing new is written to disk. The decision clock runs from the start of the race to the choice. The writer clock starts when the writer actually runs and ends on its first non-draft command, not the end of the reply. An outrun decision is a loss, not a measured latency. Canceling a request, a failed decision, and a writer canceled before producing a command contribute no fictitious speeds.

After two consecutive handoffs or losses the next race starts both models together. Otherwise the lead can cover the median decision plus 25% (at least 25 ms of margin). If writer samples are available the lead is also capped at twice the difference between the writer's earliest expected win (median plus the 40 ms tie window) and the decision median, floored at zero. The fixed limits, ordinary recovery and focus rules, immediate writer continuations, and single-route experiments still apply.

**Controlled response times, no live services or desktop input.** `Tests/RoutingTrial.swift` uses the actual adaptive race with sleeping response fixtures. It checks every command and fails on extra writer starts within a look. Run with `--samples` for milliseconds and writer starts, adding `--fixed` for the control. Standalone build: `swiftc -swift-version 6 -package-name skynoob -j 6 Sources/Agent/*.swift Tests/RoutingTrial.swift -o .build/routing-trial`. The measurements below linked the SwiftPM debug Agent module to this trial. Ten randomized before/after pairs, each with seven patterns × four decision identifiers (three presets and one custom) × nine sequential looks, fresh profiles each batch, cold starts included. The same scripted speeds were used for every identifier; these numbers do not rank providers. All 2,520 commands per side matched. Passive requests were not sent to any provider and no paid allowance was used.

| Local fixture (decision / writer ms) | Fixed median / p95 ms | Dynamic median / p95 ms | Writer starts fixed → dynamic |
| --- | ---: | ---: | ---: |
| Fast action (90 / 240) | 96 / 102 | 96 / 103 | 0 → 0 |
| Repeated handoff (175 / 240) | 431.5 / 443 | 248 / 440 | 360 → 360 |
| Alternating action and handoff (130 / 240) | 379 / 394 | 378 / 395 | 200 → 200 |
| Slow decision (850 / 150) | 612 / 631 | 201 / 620 | 360 → 360 |
| Correction with slow decision (1100 / 150) | 862 / 894 | 201 / 866 | 360 → 360 |
| Focused typing (130 / 240) | 250 / 260 | 251 / 259 | 360 → 360 |
| Slowdown and recovery (90 → 850 → 90 / 150) | 97 / 619 | 97 / 330 | 120 → 160 |
| All scripted looks | 389.5 / 870 | 203 / 610 | 1760 → 1800 |

The overall median fell 47.9% for this mix, at the cost of 2.3% more writer starts. The extra start was on the first fast look after each slowdown. Cold slow looks still pay the old wait. The concurrent whole batch including launch took 7.84 → 3.15 seconds median (paired −59.8%, interval −60.0% to −59.2%, p95 7.89 → 3.20 seconds, sparse); this reflects the longest parallel workload, not end-to-end task speed. No evidence here about live network speeds, model accuracy or human speech.

### Paired live workflows — 21 December 2026

**One live pair per task, generated screens only.** Same selected decision and ChatGPT writing models, same Direct loop, separate in-process timing profiles across tasks, no actual accounts or desktop input. Fixed means `dynamic=0`, not a different model. Randomized first arm, then alternating order. One screenshot and control list per generated look, temporary memory, generated app names, no external tools or UI settle delay. Inputs advanced the in-memory fixture, not the model's claim to be done. Times are from submission to terminal status in ms, not physical dispatch. Interrupted cases used simulated final transcripts with the update about 125 ms into the relevant in-flight request, not human speech.

| Task | Fixed ms | Dynamic ms | Independent outcome |
| --- | ---: | ---: | --- |
| Replace goal after Back | 2157 | 1223 | Both clicked Favorites, not the editor. Update to finish: 1433 / 735. |
| Compare three rooms | 2510 | Failed at 5489 | Fixed marked Dune ($144); dynamic marked Oak ($155). Pine seats six, not seven. |
| Change title during writing | 3774 | 3627 | Both created North Star only. Update to finish: 2429 / 2445. |
| Unexpected tour modal | 1677 | 2312 | Both opened Juniper, dismissed the tour and pinned Notes. |
| Stop during writing | 1476 | 1399 | Neither typed after stop. Stop to stopped: 302 / 304. |
| Creative headline draft | 1693 | 2429 | Both created four-word headlines containing ride and dawn. No scoring of visual quality. |

Simulated interruptions: 3/3 each, median/max total 2157/3774 fixed, 1399/3627 dynamic. Typed: 3/3 vs 2/3, successful median/max 1693/2510 vs 2370.5/2429. Across the five matched successes only, median/max total 1693/3774 vs 2312/3627. Starts across all tasks: 20/22 decision and 11/15 writer. The decision model supplied both first room picks. The initial fixture did not allow changing a selection, so later attempts cannot establish recovery. The reversible follow-up passed local scorer checks but was stopped waiting for Keychain before any model calls. No conclusion about which scheduler caused the miss or improves live latency from one pair per task. Separate local stress checks: 29 tests passed.

Locked `.build/paired-workflows.calls`: 42/64 decisions, 26/48 ChatGPT starts. $0.462462 reserved against $0.75 total; 40 reported costs total $0.006327699, two canceled decisions unknown. No additional calls for the diagnostic.

### Reasoning handoffs — 21 December 2026

Head starts are fixed again. This does not disable overlap, current-task context or the model's forecast. The decision model is asked to distinguish locating an already known target from deciding which alternative satisfies the request. It can hand off now (`think`), designate the next fresh look for the writer (`next: writer`), or do both. A confident writer follow-up takes one look, including after a multi-command writer reply. A direct screen forecast still affects scheduling only. Missing or uncertain forecasts do not assign the writer. An updated request or failed step drops the hint. History and held-input checks keep their existing ownership. There are no new request parsers or app-specific actions.

**Local typed inputs, generated JPEGs, scripted responses, no provider or desktop interaction.** `SKYNOOB_HANDOFF_PAIRS=5 swift test --no-parallel --filter HandoffTests` in debug, one warmup pair then five randomized pairs for each of three preset decision configurations and one custom configuration. Recheck means `next: other` followed by another decision returning `think`; direct means `next: writer`. Same current code, no artificial inference delay or UI settle time. Popup is an unchanged control. Times from submission to terminal status (median / nearest-rank p95 ms); `HANDOFF` output is in microseconds. The fixture checks delivered actions and selected rows, not just `done`.

| Workflow | Correct outcomes, recheck / direct | Decision calls per run | Recheck ms | Direct ms |
| --- | --- | --- | --- | --- |
| Select a qualifying option first try | 20/20 · 20/20 | 2 → 1 | 3.20 / 3.60 | 2.59 / 2.85 |
| Correct an injected wrong selection after rows move | 20/20 · 20/20 | 3 → 2 | 4.62 / 5.55 | 3.81 / 4.83 |
| Open a field and draft a caption in fragments | 20/20 · 20/20 | 2 → 1 | 3.28 / 3.94 | 2.64 / 3.08 |
| Dismiss a surprise popup and pin the requested item | 20/20 · 20/20 | 3 → 3 | 3.97 / 5.56 | 4.38 / 5.41 |

Zero fixture errors per arm. The independent typed interruption check changed the goal during the writer's check; the stale caption was never entered. These numbers measure local routing, not whether a live model will request the handoff, compare correctly or recover. No new inference calls or speech measurements.

### Finish checks and the run log — 21 December 2026

Three switches, each off with `--tune name=0`, and a fuller run log. `last`: whether a step is the last one is asked in the short form again; the wording added earlier that day ("more work remains, the result needs verification") is the off setting. `finish`: a step the decision model calls the last one ends the request even when it also forecast a writer look. `checks`: a writer check takes the stream's newest frame like any other look after an action; a navigation check still takes a one-off picture.

**Paired live rounds on generated screens: typed requests, the selected decision model and ChatGPT writer, the real Direct loop, no desktop, no speech, no screen capture.** Before is `last=0,finish=0,checks=0`, after is the default. Alternating order, in-memory board that scores delivered input and not the model's "done". Submission to finished, ms, nearest-rank median / worst. Harness in `.build/finish-check/`.

| Task | Pairs | Correct before / after | Before ms | After ms | Finished in one look, before / after |
| --- | ---: | --- | ---: | ---: | --- |
| One click on a named button | 4 | 4/4 · 4/4 | 677 / 950 | 411 / 775 | 0/4 · 3/4 |
| One click described, not named | 4 | 4/4 · 4/4 | 762 / 1133 | 707 / 740 | 0/4 · 1/4 |
| Three steps with a surprise popup | 1 | 1/1 · 1/1 | 1499 | 1996 | same 4 looks |
| Compare three options, then mark one | 1 | 1/1 · 1/1 | 4030 | 4720 | same 2 looks |

The "last step" score on the acting look was 0.53 to 0.68 with the longer wording (never the 0.8 needed, so always one more look) and 0.67 to 0.88 with the short one; steps that were not the last scored 0.03 to 0.2 either way. The two multi-step pairs took the same looks and decisions in both arms, so their difference is the services' speed on that run, not the switches. When the look after the last action was answered by the decision model it took 308 to 603 ms (16 looks); when it handed that look to the writer the writer added 1330 to 2441 ms (8 looks, all on the compare task). The forecast "next look: writer" never reached the 0.7 it needs in 56 answers (highest 0.68), so `finish` and `checks` were not exercised live: `finish` is covered by a test, and the picture cost behind `checks` is the eyes probe's 155 ms one-off against 54 ms from the stream.

**Tried and not kept.** Dropping "Check the actual selection on the next picture before done" from the writer's instructions: 3 pairs on the compare task and 1 on a drafting task, all correct, the same two looks in both arms (with the sentence 4169, 4172, 5130 ms; without 4018, 3838, 3409 ms), within the spread of one writer answer (1.2 to 3.0 s). The sentence stays as it was.

Calls for both rounds, locked in `.build/finish-check.calls`: 56/64 decisions, 30/48 ChatGPT starts, $0.0089 reported, 616616 of 750000 micros reserved. Nothing here measures live speech, real screens or capture.

**Run log.** Each row of `runs.jsonl` now carries `at` (when the request began, local time), `build` (version, build time, start of the binary's UUID; `--stats` prints the running build and medians per build), `views` (one per look: when it was asked, a fixed label for why, whether a one-off picture was forced, picture and control-list time apart, the kinds of command written, and whether it was used, dropped and why, or overtaken) and `steps` (one per action: when, kind, how long, failed or not, which look planned it). Each model attempt adds when it started and, for a decision model, the listed operation it chose with its confidence, its "last step" score and its forecast. Labels and numbers only.

### Both models at once, a carried plan and the one-reply finish — 21 December 2026

**What the run log showed (live speech, finished requests).** With one model the first action came 2.46 s after the words and the request ended at 2.53 s (rows 6–524, n=80). With a decision model beside it the first action came at 2.23 s and the end at 3.25 s (rows 525–734, n=177); the last 17 took 2.43 s and 3.37 s. Two causes, both found in the log and in the history of the instructions:

- **The relay.** The decision model acted on 25 of 83 answered looks in the last 31 spoken requests and handed over 58 times (41 "unsure", 8 "think", 8 deferred, 1 "not listed"). When it acted the first action came at 1.13 s; when it handed over, at 3.18 s, because the writer was only started after a head start or the handover and then needed its own 1.9 s (median; p90 3.0 s).
- **The finish.** The first version told the writer "End with done as soon as the request is handled; do not spend a turn only to check." On 20 December that became "as soon as the requested outcome is clear" beside the rule about revealing a target. Since then the writer acts in one reply and says `done` in a second one: every request it finishes costs one more whole reply (1.2 to 2.7 s here).

**Three switches, each on by default and off with `--tune name=0`.**

- `together`: once a request is finished the writer is asked at the same moment as the decision model, on every look. A handover then costs nothing of its own, and a pick is as fast as before; the writer's unused reply is cancelled. While words are still arriving the head starts are unchanged.
- `carry`: after a plain step from the decision model (a click, scroll, key, app or address, not a history key) the writer's reply from the same picture stays in play while the next look is taken. If it begins with that same step (`Move.matches`: the same act on the same listed control, or within 16 points where none is listed) the rest of it is used, often just `done`; whichever of the two answers first is taken and the other is dropped. While such a plan is pending the next look's writer gets the short head start again, so a second writer is spared when the decision model answers in time.
- `once`: the first version's wording is back: "End with done as soon as the request is handled: when your last command completes it, write done in the same reply and do not spend a turn only to check." The rule that a command meant to reveal a target ends the reply without `done`, and the check of an actual selection, both stay.

**How it was measured.** `--probe race` (in `Sources/Agent/Race.swift`): typed requests through the real Direct loop with the selected decision model and the ChatGPT writer, on ten generated screens held in memory. No desktop, no speech, no screen capture, no settle time; an in-memory board scores the delivered input (exact sequence, nothing extra) and not the model's "done". Arms are run in a new order for every task and round. `single` is the writer alone as the app runs it without a key, with the wording of 20 December; `paired` is the build of that morning (`together=0,carry=0,once=0`); `new` is the default. Milliseconds from the request to the end, nearest-rank medians; correct runs only, with correct/run counts.

| Task | Single | Paired | New | First action: single / paired / new |
| --- | ---: | ---: | ---: | --- |
| Click a named button | 2896 (4/4) | 786 (7/7) | 713 (7/7) | 1177 / 378 / 398 |
| Click one described, not named | 2909 (4/4) | 622 (7/7) | 760 (7/7) | 1496 / 356 / 417 |
| Three steps with a surprise popup | 5903 (4/4) | 1520 (7/7) | 1475 (7/7) | 1654 / 387 / 416 |
| Compare three options, then mark one | 2807 (4/4) | 4031 (5/7) | 3370 (7/7) | 1262 / 1798 / 1282 |
| Write a headline of its own, save a draft | 3549 (4/4) | 3746 (7/7) | 1846 (7/7) | 1400 / 1399 / 1578 |
| Back, open an app, type a title, save | 6044 (4/4) | 3303 (7/7) | 2417 (7/7) | 1573 / 393 / 368 |
| Answer a question about the screen | 1262 (4/4) | 1839 (7/7) | 1470 (7/7) | no action |
| Type a search and submit it | 2763 (4/4) | 3110 (7/7) | 2039 (7/7) | 1429 / 407 / 375 |
| Open "the third one" | 3018 (3/4) | 1990 (3/7) | 1521 (7/7) | 1428 / 356 / 385 |
| Click a drawn button no list names | 2831 (4/4) | 751 (7/7) | 817 (7/7) | 1249 / 387 / 406 |
| **All runs: median, p90** | 3132, 6134 | 1839, 3974 | **1547, 2701** | 1496 / 407 / 417 |
| **Correct** | 39/40 | 64/70 | **70/70** | |

Summed task medians: 34.0 s single, 21.7 s paired, 16.4 s new. The writer alone with the first version's wording (`single` with `once=1`, two rounds, 19/20 correct) summed to 24.0 s against 36.0 s without it in the same rounds, and needed one look where it had needed two on the six single-step tasks. Writer starts per request went from 1.40 (paired) to 1.54 (new), decision calls from 2.31 to 2.04. The wrong runs in the table: the writer marking the dearer room (paired, twice) and, on "the third one", a second look that clicked again after the right item was already open (paired four times, single once); the one-reply finish removes that second look. In the earlier rounds of the same night the dearer room was also marked by the writer alone, once with `once` on, so that mistake is the writer's arithmetic and not the switches.

**Tried and changed.** A pending carried plan first held the next look's writer back for up to 3 s; a decision call that stalled would have delayed the writer by that long, so it now uses the ordinary head start (at most 650 ms). The numbers above are from before (4 rounds) and after (3 rounds) that change, which moved nothing measurable.

**A kept plan is heard first.** One run from the rebuilt daily copy went wrong on "the third one": the plan from the first picture was slow, the writer asked about the second picture answered first and clicked again on a page that no longer showed the list. So a writer's reply to a newer picture now waits for the earlier kept plan to show what it adds or to end, for at most 1.5 s; a decision model's answer is still taken at once (steps carry where they came from, `Step.quick`). Forty more runs of the default after that: 39/40 correct (the miss was the dearer room again), "the third one" 4/4, finished median 1467 ms, p90 3488 ms, summed task medians 15.9 s, 1.62 writer starts and 2.00 decision calls a request.

**Not changed that morning, and why (changed later the same day, see the next section).** The thresholds for acting on a decision (0.7 for the action and the control, 0.8 for "last step") stay: the scores that would justify moving them are only in the run log from this build on (`chose`, `sure`, `last`, `next` on each attempt). The priority tier stays off (see 19 December).

Calls for all of it, locked in `.build/overnight.calls`: 664 decision calls, $0.1062 reported in all (the dearest $0.00017; one cancelled call reported no charge and is counted at its 200-micro hold), 736 writer starts on the ChatGPT sign-in, under a cap of 20 cents held. **Nothing here measures live speech, a real screen, capture or settling; the spoken numbers at the top are from before these changes and are the ones to beat in the run log (`--stats`).**

### A cut-off that learns, a second attempt, two live stalls and a clean-up — 21 December 2026, evening

**Live speech on the morning build (the owner's own 11 requests, 19:19 to 19:22, run-log rows 735 to 745).** Nearest-rank medians, milliseconds after the last word. These are the first live numbers for `together`, `carry` and `once`, and they are not faster than before:

| Live, spoken | Requests | First action | Finished |
| --- | ---: | ---: | ---: |
| Two models before these changes (rows 525 to 734) | 177 | 2230 | 3250 |
| Morning build, all | 11 | 2184 | 4712 |
| Morning build, GPT as writer | 6 | 1981 | 4035 |
| Morning build, an added model as writer | 5 | 3867 | 5125 |

Eleven requests of the owner's choosing are not the 177 before them, so this says "no gain shown", not "slower". What the log shows the time went on:

- **A late word after the endpoint: 7 of 11 requests.** The request was taken as finished on silence, the recogniser then changed a word, and the question was asked again. That restart took a picture of its own instead of the stream's newest frame: 297 to 1103 ms on the look that was then used, against 14 to 72 ms for an ordinary look. Nothing had been done in any of them.
- **The sign-in was renewed in the middle of the first request.** Four questions each waited 965 to 1948 ms for GG Coder's storage code before the writer's request was sent, each starting its own renewal.
- **A decision call takes about 1.2 s live** (median 1176 ms, n=33; 1141 ms before, n=253) against 0.36 s in the race that morning: a picture of a real screen is about 10,000 input tokens. The race flatters the decision model and its results must not be read as live times.
- **A handover costs the writer's whole reply**: 2.6 to 3.9 s with GPT at that hour, 3.3 to 4.9 s with the added model. The decision model acted on 10 of the 17 looks that were used (25 of 83 before); six of the seven it handed over were "unsure", at 0.29 to 0.69 on the weakest answer, and one of those had the action itself at 1.0.

**What was changed for it, each on by default and off with `--tune name=0`.**

- `restart`: when the words change after a request was taken as finished and nothing has been done yet (no action counted, none in flight, nothing held), the next look takes the stream's newest frame like any first look. Work that has touched the screen still gets the picture taken on its own. The log still marks the look "restart".
- The ChatGPT sign-in kept by GG Coder is renewed between requests, from the warm-up that already runs every 40 s (`GGLogin.renewAhead`), and several questions that find it stale share one renewal (`OneAtATime`). No switch: it changes when the renewal happens, not what is sent.
- `trust`: how weak a decision model's answer is still acted on is learnt from use (`Trust.swift`). Whenever the writer answers the same picture, whether its first command was the step the decision model named is kept as yes or no, per decision model, by how sure it said it was (steps of 0.05 from 0.5 to 0.7), with acting and saying "finished" tallied apart. Acting starts at 0.6 and saying "finished" at 0.7 (see the everyday requests below for why 0.6). A step at or above the start is taken on trust until the writer has differed twice there; a step below it is earned only by 20 answers in that step with 19 in 20 agreeing, and is lost again when agreement drops. An "unsure" answer that would have named a step at 0.5 is held against the writer's first command in the same way (`low` and `agreed` on the attempt in the run log), which is where the tally comes from. `--tune floor=0.6` sets the mark by hand; `--stats` prints where it stands; `trust=0` is the fixed 0.7 of before.
- `backup`: the writer beside a decision model gets the second attempt on a late reply that the writer alone already had (`HedgedBrain`).
- `distance`: a scroll the decision model is sure of goes by the usual five notches when it is not sure how far. Before, a weak answer to "how many notches" sent the whole step to the writer, which is what the owner's slow web-page scroll was (action 1.0, handed over as unsure, 3.5 s for the writer).
- On a handover the run log now names the question whose answer was missing or too weak (`weak`: `action`, `source`, `control`, `distance`, `url`, `app`), never its content, so the next slow request can be read off the log.

**Raced that day (typed requests on generated screens, real models, no desktop; not live).**

| Arm | Correct | Finished: median, p90 | Summed task medians | Writer starts a request |
| --- | ---: | ---: | ---: | ---: |
| Pair without the second attempt (`backup=0`) | 19/20 | 1691, 4222 | 17.2 s | 1.70 |
| Pair with it | 20/20 | 1803, 5459 | 16.6 s | 2.00 |
| Pair with the cut-off at 0.5 by hand (`floor=0.5`) | 20/20 | 1528, – | 17.5 s | – |
| Writer alone, second attempt on (`single`) | 50/50 | 1811, 5562 | 27.1 s | 1.70 |
| Writer alone, second attempt off (`hedge=0`) | 49/50 | 2012, 5836 | 27.1 s | 1.50 |

The second attempt showed no clear gain for a whole request. Reply by reply on the writer alone (75 and 74 looks) it trimmed the slow end: median 1533 against 1628 ms, p90 2545 against 2820 ms, worst 3413 against 3964 ms, replies over 3 s two against five. It stays on for that, at 0.2 to 0.3 more writer starts a request. The cut-off at 0.5 was quicker where it applied ("the third one" 949 against 1691 ms, the search 1528 against 2962 ms) and no run went wrong, on 20 runs; of 13 answers held against the writer that day, the 10 clicks at 0.87 to 1.0 agreed and three "finished" answers at 0.58 to 0.61 did not (the writer was the one clicking again), which is why finishing is tallied apart from acting.

**Everyday requests, raced after the owner's tries (same rule: typed, generated screens, real models, not live).** Four one-line tasks were added to the race for the kinds of request in the owner's log: scroll a page, go back, hover over a picture and press the button that shows, open an address. `morning` is the build the owner had tried (`backup=0,distance=0,trust=0`); both arms ran in the same hour, two rounds of all fourteen tasks:

| Task | Morning build: finished, first action | New default: finished, first action |
| --- | ---: | ---: |
| Scroll down | 1524, 1475 | 1031, 519 |
| Go back | 3047, 1689 | 1168, 551 |
| Hover, then the button that shows | 1396, 434 | 1726, 679 |
| Open an address | 1220, 771 | 1160, 628 |
| **All fourteen: median, p90** | 1836, 4411 | **1674, 3550** |
| **All fourteen: first action median, p90** | 676, 2301 | **693, 1759** |
| **Summed task medians** | 25.8 s | **23.3 s** |
| **Correct** | 28/28 | 28/28 |

Two runs a cell, so single cells are noisy (the hover row is within that noise); the two rows that moved are the two with a cause. The scroll was the weak distance answer (three of three in an earlier round of the same evening: 2199 against 1097 ms). "Go back" was the cut-off: the decision model named `back` at 0.57 to 0.70 every time, was right every time, and under 0.7 the step went to the writer, which also then checked the result alone (1.4 to 2.4 s for a `done` the decision model gives in 0.6 s after its own step). With everything from 0.5 acted on (`floor=0.5`) the six everyday and click tasks were 18/18 right at 6.3 s summed against 10.4 s for the morning build; with the 20 runs above that is 38 of 38 right at 0.5, which is why acting now starts at 0.6 rather than waiting for twenty live answers a step. Finishing stays at 0.7.

After the clean-up below the default was raced once more that evening: 19/20 correct, finished median 2079 ms. The decision service was answering in 646 ms a call that evening against about 360 ms that morning (the writer was unchanged at 1.9 s), which accounts for the difference; nothing in how the models are asked had changed. The miss, and one more in five repeats of that task, was the writer marking the wrong room on the comparison and then correcting itself on the next look: the same first mistake as in every arm that morning.

**Removed.** The older gated pipeline, which the app had not used since 19 December: 18 source files, 11 test files, 12 standalone trials with their data, and the `--benchmark` mode; `Sources/Agent` went from 61 files and 17,347 lines to 49 files and 12,712. The five small pieces the live code still used moved to files of their own (`Fragment`, `WindowKey`, `InstalledApp`, `Accessibility`, `DecisionTransport`). Names that meant any decision model no longer say Jev (`DecisionTransport`, `DecisionFailure`; the `JevBrain` alias is gone); the preset keeps its name and its stored value. Six switches for experiments recorded above as lost are gone: `overlap`, `prefix`, `developer`, `requestfirst`, `latency`, `lean`. `pickerfirst`, `route` and `dynamic` stay: other tests and the single-route work lean on them. One timing test that failed about one full run in two (`silenceAtTheMicrophoneAsksBeforeTheLull…`) now uses a 2.5 s lull so its two moments stay apart on a busy machine.

Calls for the whole day, locked in `.build/overnight.calls`: 1785 decision calls, $0.2680 reported, 1946 writer starts on the ChatGPT sign-in (live-session looks of 22 December are counted among the starts). The cap on what may be held went from 20 to 40 cents that evening, when the owner asked for more runs; 38.0 cents were held by the morning of 22 December. The owner then asked for every open idea to be tested and the cap went to 80 cents (3,900 decision calls, 5,200 writer starts): by the end of that day 3467 decision calls, $0.4747 reported, 2631 writer starts, 71.6 cents held, room for about 400 more decision calls.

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

**Removed on 21 December 2026: slower, as recorded here.** `--tune prefix=1` marked the fixed instructions as well as the initial picture for models whose cache test succeeded. It never reuses a command or skips a screenshot. In a separate test with changing pictures and distinct cache prefixes, the service reused 1,633 tokens on 16/16 requests compared to 0/16. Charges averaged $0.000172 vs $0.000358, excluding warmup. Median / p90 first command was **slower** (1105 / 1298 vs 1013 / 1103 ms); both scored 15/16. `first=0` disables both markers.

**Removed on 21 December 2026: an extra click was observed, as recorded here. Simulated speech, not a human microphone.** `--tune overlap=1` still needed 220 ms of silence by default. If the words reach within 50 ms of the last sound, the final question can start after 60 ms of stable text rather than 250. During a lull, further partial guesses stop after 120 ms of quiet. The first look, 500 ms action check, corrections, stop and takeover remain. Keep this experimental: an extra click was observed.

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

Everything below describes the previous design (`Loop`, `Planner`, `Authorization`, `VisualDesktop` and related files). That code, its tests, its standalone trials and the `--benchmark` mode were removed on 21 December 2026 (commit b68f3b9 is the last that has them), so the commands below are a record and no longer run.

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
- **Non-live:** fixture oracles, legacy comparisons and synthetic speech in `Tests` do not choose live actions. `TurnTrace` records version, observation UUID, numeric target, phase, policy reason and elapsed time in `local.skynoob.mac` / `turns`, not words, images, URLs or model output.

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

### A picker beside any model, and what Clef Flash is sent — late on 20 December 2026

Two things were tried. The first is kept: a picker is now on or off beside whichever model is selected (setting `picker`, `--picker jev|clef-flash`), where before it could only race GPT-6.1 Terra. The second is not: three ways of sending Clef Flash less on each look were measured and none is in the code, so what Clef Flash is sent is unchanged.

**What Clef Flash is sent.** API only: `--probe point --mask` on Calculator, Clock and Font Book, 30 labelled controls, 77 controls in the list, nothing clicked, Clef Flash alone through OpenRouter. Each round asks about the same 30 controls in the same picture, one request after the other. One request as sent today is 8,109 to 8,114 input tokens: the question about the operation 1,485 bytes, the list to pick from 3,512, the same list again for where a drag ends 3,562, the controls a third time in the state 2,035, and the picture about 95,000 bytes as text.

| Request | Picked, on target | Input tokens (median) | Confidence in the target (median) |
|---|---|---|---|
| As sent today, four rounds | 9, 16, 18 and 14 of 30 | 8,109 | 0.66, 0.72, 0.74, 0.69 |
| Controls once: states moved into the list, the state keeps one line a window | 8 of 30 | 6,988 (−13.8%) | 0.66 |
| Where a drag ends chosen by name, two rounds | 15 and 9 of 30 | 7,409 (−8.6%) | 0.70, 0.59 |
| Both | 2 of 30 | 6,276 (−22.6%) | 0.33 |

The same request picked between 9 and 18 of 30 from one round to the next, so a difference of a few picks means nothing; a fall to 8 and to 2 does. In every round each pick that was made landed on its control. In the four unchanged rounds every hand-over was a confidence under the 0.7 a pick needs, mostly in the target (in the first round, for 12 of 21, in the operation): none was `think` and none said the target was not listed. Saying the controls more than once is what holds the confidence in the target up. The threshold was not changed.

A third cut, a fixed small share for step results, memory and tools, could not be shown to save anything: typed, live, five one-press Calculator requests in one session with Clef Flash and GPT-6.1 Terra, each look was 7,963 to 8,154 input tokens without it and 7,961 to 8,157 with it, because that history never reached the cap. It was not tried on long tasks, where Clef Flash's recorded requests are a median of about 1,600 input tokens larger for each further look (48 runs; how much of that is history and how much a fuller screen is not known), and it is not in the code.

**The pair, live.** Typed (`--say`), Calculator only, the added model named Haiku through OpenRouter, `--brain model:Haiku --picker clef-flash`. No voice. Success is the agent's own receipt ("clicked on “9” button in Calculator"); the display was not read independently.

| Request | Who supplied the step | Looks | Ended after | Reported cost |
|---|---|---|---|---|
| press 7 | Haiku (Clef Flash handed over: `unsure`) | 2 | 4512 ms | $0.00213 |
| press 9 | Clef Flash | 1 | 1499 ms | $0.00103 |
| press 6 | Haiku (`unsure`) | 2 | 4010 ms | $0.00208 |
| press 3 | Clef Flash | 1 | 1839 ms | $0.00105 |
| press 2 | Clef Flash | 1 | 1477 ms | $0.00106 |
| press 8, Haiku alone | Haiku | 4 | 13187 ms | $0.00322 |

All six finished and the five paired runs are recorded as `Clef Flash + Haiku`. On the three looks Clef Flash won, Haiku's own first command was ready 78 to 166 ms earlier and waited for the picker, and its reply, not used, was still billed (about $0.0007 of each $0.0010). One run of Haiku alone is not a comparison: no speed gain is claimed for the pair. Not measured: Jev beside an added model, a pair with a model on this Mac, a pair with a person speaking. All of this, the probes included, cost about 9 cents of OpenRouter credit (the probe's share is worked out from the price of the live calls of the same size).

## Late on 21 December 2026: why live voice stayed slow

**The owner's 16 spoken requests that evening (live voice, two builds).** Finishing fell from 4.71 to 2.79 s on the new build (5 requests) and the first action did not move (2.2 s after the voice). Read from the run log:

- 37 looks were taken while words were still arriving. None of their answers was used; 18 of them also asked the writer.
- 11 of 16 requests were taken as finished on silence before the recogniser had reported their last words (the late words arrived 116 to 220 ms later), so the finished request was asked, thrown away and asked again.
- Each request had sent 4 to 7 requests with a picture before its first action. The winning look's model time was 1.2 to 2.5 s, against 0.6 s for the same decision model in the race that hour.

**What sending costs (typed requests, drawn screens, real models, not live).** The app sends a 1176-pixel JPEG at quality 0.7: 132 KB for a page of text on the owner's screen, 176 KB as base64. The race's flat grey screens are 36 KB, so `grain` was added to roughen them. Same tasks, same hour, 16 runs an arm, all correct:

| Request size (median) | Decision upload | Decision call | First action | Finished |
| --- | ---: | ---: | ---: | ---: |
| 61 KB (flat) | 78 ms | 606 ms | 610 ms | 1217 ms |
| 160 KB | 197 ms | 660 ms | 642 ms | 1404 ms |
| 264 KB (304 KB picture) | 327 ms | 884 ms | 902 ms | 1848 ms |

About 1.2 ms a KB on that line (28.9 Mbit/s up by `networkQuality`, 24 to 35 ms to both services, Wi-Fi jitter of 3 to 86 ms to the router). A smaller picture is therefore worth about 0.1 s a look on a page of text and 0.2 s on a page of photographs. `quality` makes it a switch; the drawn screens use large type, so they say nothing about whether small text survives harder compression, and the default stays 0.7.

**Spoken requests in the race (simulated speech, drawn screens of 190 KB, real models, not live).** `speak=1` speaks the request in the rhythm the app's own `--speak` uses and counts from the end of the voice. Two races pooled, 32 runs an arm:

| | Today's default | `caught=1,ahead=0` |
| --- | ---: | ---: |
| Correct | 31/32 | 32/32 |
| First action after the voice: median, p90 | 1142, 1309 ms | **866**, 1369 ms |
| Finished: median, p90 | 1878, 2469 ms | 1833, 2716 ms |
| Paid decision calls a request | 3.3 | 2.0 |
| Requests sent with a picture | 6.4 | 4.0 |

Faster to the first action in 7 of 8 tasks. The eighth is the hover: with questions asked ahead it started 0.1 s before the voice ended, and now starts 0.8 s after. Either switch alone showed nothing in 16 runs (first action 1075 and 1246 ms against 1102). Both are the default now and neither has been tried live. The simulated recogniser always reports the last word after the voice stops; when it has already reported it, `caught` waits for the lull instead and asks about 0.18 s later than before.

The race did not reproduce how slow live was (1.1 s to the first action against 2.2 s live with the same switches), so something live is still unaccounted for: bigger requests from real pages, the speech pipeline, or the line while a browser is loading. `bytes` in the run log is there to tell.

**What is left to try without a live session.** Do not send what will not be used (done above), send the picture while they talk so only the words are left when they stop (not built: a request body held open), and a small picture with a sharper one on demand (not built: needs the model's instructions changed and raced).

## 22 December 2026: a live session through OpenRouter's realtime endpoint (Gemini 3.8 Live)

The owner asked whether one connection kept open to a live model works here and is faster. `Live.swift` is that as one more `Brain` for the race alone (`--arms 'live-gemini…'`; `SKYNOOB_LIVE_TRACE=1` prints the session's events). The app does not use it. Everything below is typed requests on drawn screens of 175 to 260 KB, not live use.

What the service does (alpha, `wss://openrouter.ai/api/alpha/realtime`): the instructions go up once per connection, then each look is a picture and the usual request text. Gemini Live cannot write: it answers by calling one function (`act`, whose argument is the command lines) or aloud. A connection took 0.7 to 4.2 s to be ready (median 2.5 s over 23), so one has to be kept open ahead of the request; the service holds $0.50 against the key for each open session. Every reply is billed for the whole conversation again with nothing cached: about 7,300 tokens, 0.66 cents, a look.

Three ways of sending the picture, none of them both sighted and dependable:

| How the picture goes | First look | Later looks |
| - | - | - |
| inside the message, turns ended by the app | seen: found the unlabelled round button 2 of 2, 0.72 to 0.75 s | unreliable: repeated its click twice in one run, answered aloud (2.3 s) in another |
| as a video frame, turns ended by the app | answered 3 of 5 | never answered (the 8 s give-up was added for this) |
| as a video frame, turns ended by the service | 0.55 to 1.8 s, dependable | dependable, but the frame is not looked at: 0 image tokens billed, and the one task that needs sight failed 2 of 2 |

The race, third way (so the model was working from the list of controls in the text), 8 everyday tasks, 2 rounds, 16 runs an arm:

| | correct | first action, median | finished, median | cost a request |
| - | - | - | - | - |
| today's pair | 16/16 | 772 ms | 2108 ms | 0.03 cents on the key, the writer on the sign-in |
| Gemini 3.8 Live | 14/16 (both misses the sight-only task) | 959 ms | 1540 ms (1468 ms over its correct runs) | 1.4 cents |

So: one look is not quicker than the decision model (0.55 to 1.0 s against 0.5 to 0.8 s); it finishes about half a second sooner because it writes the step and `done` together where the pair takes a second look; and it does that for about forty times the money while, in the only way that ran dependably, not seeing the screen. Not adopted. What was not tried: the owner's voice going straight into the session, which removes the recogniser and the end-of-speech wait where live voice loses most of its time. That sends the voice off the Mac and would need `PRIVACY.md` and the owner's say first. About 35 cents were spent on live sessions.

### Leads from other projects, read on 22 December 2026 and not yet tested

1. **A kept-open connection to the writer.** OpenAI's Responses API has a WebSocket mode (their guide "WebSocket mode"; `openai/codex` uses it on `wss://chatgpt.com/backend-api/codex/responses`, and the Sign in with ChatGPT notes allow continuation inside one connection). Each look sends only what is new with `previous_response_id`, and `generate: false` prepares the instructions and a picture before the words exist. OpenAI reports agent loops up to 40% faster. Today the writer gets a whole new request per look. A Codex issue (#13041) reports the server closing such a connection for one account, so today's path has to stay as the fallback. Same service as now, no dependency.
2. **An end-of-speech model on the Mac.** `pipecat-ai/smart-turn` v3.2 (BSD-2) judges from the last 8 s of audio whether the speaker has finished; a CoreML build is 16.8 MB and reports 3.5 ms a check on an M5 Pro at 92.9% accuracy (its own figures). It aims at what the live log showed: requests taken as finished before the last word, and the wait after it. Needs the model file, so the owner's say; nothing leaves the Mac.
3. **Controls first, picture second.** Aim at control names from the accessibility outline, or give a text-only model the outline alone. The live arm above did 14 of 14 list-solvable tasks without seeing the picture. Raceable here: the decision model asked from the list alone beside the pictured call.
4. **Gemini Live directly.** The same project and `BOT-HARI-01/opendive` send frames as `realtimeInput.video` and answer tool calls with a scheduling hint on Google's own socket, where frames are seen; the blindness above was in OpenRouter's translation. Needs a Gemini key, a third service.
5. **Acting while the words arrive, on one running reply** ("Speculative Interaction Agents", arXiv 2605.13360: 1.3 to 1.7 times faster on cloud realtime APIs): harmless steps start early, the rest are held until the words end, and new words are injected instead of asking again. It becomes possible with lead 1; asking again per update gave 0 used answers of 37 here.

Read and set aside: local click models (`exla-ai/offstage-macos-ground` 4.4B, 672 ms by its author's count and 4.8 GB, slower than the decision model), `katipally/openlive` (a speech-to-text-to-model cascade like this one).

### Leads 1 and 3 tested, 22 December 2026

**The race had been flattering both models.** Its drawn screens were the same bytes every round, and both services remember a picture they have just read. `Race.picture` now takes a `shuffle` and every attempt draws its own grain, as a real screen is new every time. With that, today's pair takes 1.2 s to its first action on a typed request, not the 0.77 s measured the day before, and a decision answer that reads a picture takes 1.08 s at the median (49 answers), not 0.6 s. That is a good part of the gap to live use that the notes above could not account for. Numbers from before this change are not comparable with numbers after it.

**Lead 1, a kept-open connection to the writer: it works and it is not faster.** `wss://api.openai.com/v1/responses` with `OpenAI-Beta: responses_websockets=2026-02-06` (from `openai/codex`) accepts the ChatGPT sign-in; a frame is the usual request body with `"type": "response.create"`; `generate: false` returns an id to continue from; events are the ones the event stream sends, plus `responsesapi.websocket_timing`. API-only, one drawn 190 KB screen made new for every question, 8 rounds, median and range to the first command:

| | first look | second look |
| - | - | - |
| today's request | 2126 ms (1629–2951) | 2009 ms (1517–2398) |
| same request on the kept-open connection | 1839 ms (1432–1946) | 2207 ms (1798–2659) |
| … instructions read beforehand | 1783 ms (1196–2078) | |
| … picture sent beforehand, words alone at the end | 2004 ms (1267–2628) | |
| … carrying on from the first reply | | 2331 ms (1807–3357) |

Nothing there is outside the spread. A first run that seemed to save 0.6 s had sent the same picture each round. The service's own timing says why there is nothing to win: 1.4 to 1.6 s of each reply is spent on its side (about 0.75 s in the model for a dozen tokens, 0.2 to 0.5 s before it, the rest around it) however the request arrives, picture already there or not. The probe was removed; this paragraph is enough to rebuild it.

**Lead 3, controls first: the one that pays.** The decision model's question without the picture is 10 KB instead of 190 to 270 and is answered in 0.32 s at the median (67 answers) against 1.08 s.

- `listonly` (the picture never sent to the decision model): quick and wrong. It still answered the "tight bounds" question and guessed a place it could not see: 14 of 16, both misses the same task. Removed.
- `listfirst` (kept, off): both questions at once. A step from the list goes ahead only when it is sure and its place is a control from the list; "finished" is never believed from the list; the answer that saw the picture follows, and when it names the same step and says the request ends with it, that ends the request (otherwise the writer's carried reply or the next look does, as before). When the list answer is `think`, unsure or `done`, the pictured answer is waited for as today.

Typed requests on drawn screens, 8 everyday tasks, 2 rounds, 16 runs an arm:

| | correct | first action, median (p90) | finished, median (p90) | decision calls a request |
| - | - | - | - | - |
| today's pair | 16/16 | 1198 ms (1443) | 2252 ms (3470) | 2.1 |
| `listfirst` | 16/16 | 339 ms (1228) | 1736 ms (2505) | 4.3 |
| `listonly` | 14/16 | 350 ms (1732) | 934 ms (1733) | 2.1 |

Simulated speech in the dictation rhythm, the same tasks once, 8 runs an arm, counted from the end of the voice: today's pair 8/8, first action 1306 ms (1181–2029), finished 2270 ms; `listfirst` 8/8, first action 698 ms (634–2071), finished 2004 ms; sooner to the first action in 5 of 8 and sooner finished in 6. Of the three that were not sooner, one needed sight (the list answer was `think`), one had both decision calls stall for 1.5 s, one had both unsure.

Where a step was taken from the list and the pictured answer also arrived (9 of 16 such looks in the typed race), it named the same operation every time. What this does not show: drawn screens have complete, truthful lists. A real window whose list is stale, partial or mislabelled is where a step from the list can be wrong, and web pages are the usual case. So `listfirst` stays off until it has been tried on several unrelated real apps; the extra call costs about 0.008 cents a look.

Still open from the list above: lead 4 (needs a Gemini key), lead 5 (lead 1 showed the writer's time is on the service's side, so less to gain than hoped). Lead 2 follows.

### Lead 2, the end-of-speech model, tried offline — 22 December 2026

The owner said to try it. Smart Turn v3.2 (Pipecat's open model, BSD-2) in a third-party CoreML build (`aufklarer/Smart-Turn-v3.2-CoreML`, 16.7 MB; the official release is ONNX only) was run from a scratch folder under `.build`: nothing was added to the app and nothing in the app loads it. Input is the last 8 s of 16 kHz sound, output one number, "finished" above 0.5.

Test sound was synthetic, made with the Mac's own voices (Karen, Samantha, Daniel and the premium Zoe), never a person: 14 finished requests of the kind Skynoob gets, the same 14 as unfinished text ("Send that email to", "Close this window and, um,"), and the finished ones stopped at the quietest moment of their middle, 153 clips. Each was judged with 100 ms to 1.5 s of quiet-room silence after the voice.

| | result |
| - | - |
| one check on this Mac (M4 Pro) | 1.8 ms with the Neural Engine (max 2.2), 3.8 ms on the CPU alone; loads in 0.04 to 0.8 s |
| finished requests called finished, 200 ms into the silence | 42 of 56 (75%); short ones are the misses: "Go back." 1 of 4 voices, "Pin the notes." 1 of 4, "Scroll down." 2 of 4 |
| unfinished text wrongly called finished, 200 ms | 25 of 56 (45%); fillers are caught ("and, um," 0 of 4), a dangling "to" or "for" is not (4 of 4 wrong) |
| stopped mid-sentence wrongly called finished, 200 ms | 10 of 41 (24%) |
| the same, 500 ms into the silence | 32 of 41 (78%): the longer the silence, the more it says finished, so it is one check at the start of a pause, not a running one |
| stricter (0.9 instead of 0.5) | finished recognised 36 of 56 (64%), unfinished text wrong 14 of 56 (25%) |

Its makers report 93% on their own test set; these voices are flatter than people, so this is a floor, not a verdict on the owner's voice.

What it could buy, from the simulated-speech race above (no new calls): the question already starts about 0.23 s after the voice stops. With today's pair the answer takes another 1.0 to 1.8 s and never waits for the lull, so a verdict has nothing to shorten. With `listfirst` the answer was there at 0.52 to 0.61 s and then sat 0.06 to 0.18 s waiting for the lull; add what an earlier question could save and the ceiling is 0.2 to 0.3 s on the first action, only when the verdict is right. Against that: on this evidence it would hold back one finished request in four (short commands most) and pass one unfinished one in three. Not adopted. The test that would settle it is the owner's own voice: the verdict written beside each request in the run log with behaviour unchanged, and whether more words followed as the truth. That changes what the run log keeps, so `PRIVACY.md` first.

### The open ideas tested and controls first turned on — 22 December 2026, later

The owner asked for the rest to be tested and for whatever proved better to go in. Four things were open: turning on `listfirst`, a shorter wait after the voice stops, a smaller picture where only "is it finished?" is being asked, and the end-of-speech model on the owner's own voice. Everything below is one of three kinds and none of it is live use: **the race** (the real loop and the real models on drawn screens of 190 KB, a fresh picture each attempt; typed, or simulated speech counted from the end of the voice), **the real-app check** (`--probe list`, below: real apps, nothing clicked), and **the owner's run log** (timings only).

**The real-app check.** `--probe list --apps "A,B=title words" --ledger FILE [--web] [--sight] [--tune …]` asks the decision model to click each labelled control of a real app's front window three ways: with the picture, from the list alone, and from the list with that control left off it, where the only right answer is to leave the step to the picture. The answer is held against the control's real frame. Nothing is clicked or typed. The window is photographed by itself (`Eyes.alone`: a ScreenCaptureKit picture of that one window on an empty screen, whatever lies over it and whichever desktop it is on), so nothing else of the owner's is in the picture; `--web` keeps the page alone, without the browser's bars; an app written `Name=words` is skipped unless its front window's title has those words. Its calls are counted in the race's ledger (`Race.Meter`). The apps were opened for the check with generated files and closed after it: Calculator, Dictionary, Font Book, Preview with a drawn picture, TextEdit with a generated note, and Safari with a generated page of links, buttons and a form. The requests name a control by its accessibility label, which is the list's best case.

| six real apps, 53 controls | asked | right | left to the picture or the writer | wrong |
| - | -: | -: | -: | -: |
| from the list alone, control on the real list | 42 | 39 | 3 | **0** |
| from the list, control taken off it or never on it | 64 | — | **64** | **0** acted anyway |
| with the picture (1176 px), the same controls | 53 | 36 | 1 | 16 |

So on real lists the list was the better judge of the two, and without the control on it the model never acted. Where both gave a step they disagreed 9 times of 39, and the list was right each time: the decision model names the right control and then draws its box a little off a small one. Real lists were also incomplete as expected: Font Book's came back empty on one read and with 11 controls on another (the list is read for 75 ms at most), and then the step simply waits for the picture as it does today.

**What the check did not cover, and the third rule.** A list keeps naming a control that something in the same window is drawn over. A second generated page with a banner fixed over its top showed it: the list still gave all 31 controls, and from the list the model clicked four that were under the banner, where with the picture it scrolled instead. So a step from the list now goes ahead only when the control it names is what lies at its own point in its window (`WindowControls.onTop`: the app itself is asked which element is at that point, one call of a few milliseconds, and the element must lie inside the control). Otherwise the answer that saw the picture decides. That chooses between two answers of the model; no step is refused. On the banner page it flagged the 20 covered controls and none of the 11 visible ones; on the six uncovered windows it passed 130 of 133 listed controls, and the three it did not pass only wait for the picture.

**`listfirst` is on by default from here** (`--tune listfirst=0` is yesterday's behaviour). The final race, yesterday's default against the new one:

| | correct | first action, median (p90) | finished, median (p90) | decision calls a request |
| - | - | - | - | - |
| typed, all 14 tasks twice — before | 27/28 | 1409 ms (1876) | 2463 ms (4913) | 2.0 |
| typed, all 14 tasks twice — `listfirst` | 27/28 | **628 ms** (1790) | 2304 ms (4707) | 4.3 |
| simulated speech, 8 everyday tasks twice — before | 16/16 | 1785 ms (2231) | 2711 ms (4088) | 1.9 |
| simulated speech, 8 everyday tasks twice — `listfirst` | 16/16 | **789 ms** (1614) | 2133 ms (2930) | 4.2 |

Both arms got the same `compare` run wrong (the dearer room marked). The services were slow that hour (a list answer 0.56 s, a pictured one 1.3 s); four earlier races the same day, on the 8 everyday tasks, had the list answer at 0.31 to 0.36 s and the first action at 0.34 and 0.36 s typed against 1.18 and 0.85 s, and 0.70 s against 1.32 s under simulated speech, 63 of 64 `listfirst` runs correct (the one failure was a "go back" that failed in every arm of that race, today's default included: with the picture the model chose a weak click on nothing, which the list answer was rightly unsure about). **What it costs:** a list question is a twentieth of the bytes but not of the price (about 111 millionths of a dollar against 153 with the picture, the questions themselves being most of either), so the decision model costs about 0.057 cents a request instead of 0.032. **What is not shown:** the owner's live use. The real-app check asks one question at a time and clicks nothing; the race draws its screens.

**A shorter wait after the voice stops (`silence`, kept off).** The wait before a finished request's plan is believed (500 ms) counts from the recogniser's last change, which comes some time after the voice. `silence=1` counts the same 500 ms from when the microphone went quiet, once the recogniser has reported since. Simulated speech, `listfirst` on both sides, 16 runs an arm, all correct: first action 695 ms to 603 ms, finished 1640 to 1545. (A first race showed no difference because of a mistake in the switch: a request's first report starts it afresh and clears the time of the last report, so a two-word request, whose one report comes after the voice, never qualified. Fixed, with a test.) It stays off because of the owner's own log: of 251 live spoken requests, 157 were taken as finished on a silence at least once and then carried on. The time the report takes is what keeps a pause of 0.5 to 0.7 s in the middle of a request from being acted on, and 0.09 s is not worth giving that up without live evidence.

**A smaller picture for the decision model (`glance`, kept off).** The service reads a picture in time that grows with its size. In the race, the decision model's pictured answer took 1163 to 1271 ms at 1176 px (193 KB), 837 ms at 784 px and 742 ms at 588 px in one hour, and 828 to 871, 728 to 760 and 720 ms in a faster one. `glance=N` sends the decision model alone a picture of that longest side (`Shot.scaled`; the writer keeps its own); with `listfirst`, 16 runs an arm, all correct: finished 1616 ms, 1250 ms at 784 and 1383 ms at 588, the first action unchanged because it comes from the list. The real-app check decided against a default: how often the pictured answer landed on the control was 64% at 1176 px (75 of 117 over three runs of the five native apps), 44% at 784 (34 of 78), 69% at 660 (27 of 39) and 83% at 588 (97 of 117), but on the web page, whose links are small type, 60% at 1176 (25 of 42) and 43% at 588 (12 of 28). Better on toolbars and worse on small text is not a default. The one place it could be used safely is a question that needs no position ("is it finished?"), and nothing here shows a small picture judges that as well: the drawn screens use large type.

**The end-of-speech model** was not added. It needs the owner's own voice to say anything more than the offline trial did, it would add a 17 MB third-party model to the app and a line to the run log, and the same log now says the owner pauses mid-request in three requests of five, which is the case it got wrong most.

**Also changed.** The race takes `side` in an arm's switches (the drawn screen made smaller, as the app would send it). The race's ledger had its caps raised as above. Older tests that script one decision reply a look and count the calls are kept on `listfirst=0`, the single question they were written for; the two-question path has its own tests.

### Three areas from the first live runs with controls first — 22 December 2026, evening

The owner used the rebuilt copy, said it felt faster and asked for three areas to be worked on, paid tests allowed: later steps in longer requests, heavy screenshots, and the looks thrown away while they pause. Four kinds of evidence below, kept apart: **the owner's run log** (live speech, timings and labels only), **the race** (the real loop and both real models on drawn screens of 190 KB, typed), **the real-window check** (`--probe list`, real apps opened for it with generated content, each window photographed by itself, nothing clicked) and **a count of controls** (`--probe top`, no model).

**The live log on that build.** 8 spoken requests, all finished, 17 actions, none failed, every call answered. First action a median 1314 ms after the voice (860 to 2184, 7 timed requests) against 2300 ms (10) and 2217 ms (5) on the two builds before. The list answer came back in a median 612 ms (21 answers), the pictured one in 1544 ms (12), the writer's reply in 2000 ms (15). The list answer led the step 4 times, and those requests acted 0.86 to 1.0 s after the voice; 15 of 21 list answers handed over (11 unsure of the action, 4 `think`). Time from one step ending to the next, all 24 requests of 21 and 22 December: 2389 ms when the writer led it (12 steps), 1540 ms when the pictured decision did (8), 825 ms from the list (1).

**Later steps.**

- *The writer was asked late after a quick step.* While a kept plan is still being written (`carry`), the next look's writer got the 650 ms head start instead of being asked at once. With controls first the list answer comes back before that, hands over, and nothing starts the writer until the timer: on the new build it happened on 3 looks, all 3 needed the writer, each waited 651 ms. `beside` (on by default) asks that writer at once as well. A writer's reply to the newer picture still waits for the kept plan, as before.
- *Whole turns spent on `wait`.* 4 of the 25 later steps in the live log were a `wait`, 11% of the time between steps: the look is taken 150 ms after a step when nothing has changed by then, a page that only starts to change later is photographed too early, and the writer spends a turn to say so. Not changed. Retaking a look when the screen changes after its picture would cost about a second wherever the first picture was good enough, which on pages that keep loading pictures is most of the time, and asking speculatively would pay for a second set of calls on those same pages; the browser's own "loading" state is the `loaded` switch, which stays off by the owner's earlier word.
- *A hint for the next step, tried and removed.* The writer could end a reply with `then WORDS`, the step it expects after the next screenshot, and the decision model was told so on that look. In a trial of six runs the writer wrote none: its replies either end in `done` or are overtaken by the decision model. And where the next target can be named ahead, the decision model finds it from the request anyway (in the race it leads later steps from the list at 0.53 to 0.61 s); where it hands over, the target depends on a screen nobody has seen yet. The command, the instruction line and the switch are gone again.

**Heavy screenshots.** Live requests with a picture were a median 281 KB (350 at the 90th percentile, 378 the largest) and took 318 ms to send (534 at the 90th). The line that evening: 24 Mbit/s up, 40 ms idle latency, and 2.1 s of latency once the uplink is saturated, so anything queued behind a picture waits. In the race the time to send did follow the size: 256 ms for 202 KB and 114 ms for 104 KB.

| typed, 11 tasks three times, every run correct (33/33 an arm) | request | sent in | decision with picture | writer's reply | first action | finished, median (p90) |
| - | -: | -: | -: | -: | -: | -: |
| `quality=0.7`, the default until now | 202 KB | 256 ms | 1307 ms | 1829 ms | 591 ms | 2066 ms (3785) |
| `quality=0.5`, the default from here | 104 KB | 114 ms | 1093 ms | 1632 ms | 655 ms | **1820 ms** (3428) |
| the same with `beside` | 104 KB | 135 ms | 1100 ms | 1562 ms | 609 ms | **1734 ms** (2963) |

Summed task medians 26.6 s, 23.0 s and 22.0 s. The first action does not move because it comes from the list, which carries no picture. `beside` cost 2.27 writer starts a request against 2.06. An earlier race the same evening (6 multi-step tasks four times, 24/24 correct an arm): finished 2510 ms at 0.7, 2095 ms at 0.5, and 2240 ms for `beside` at 0.7 with a worse 90th percentile (3925 against 3505) and 2.67 writer starts against 2.12; `beside` is the smaller and the noisier of the two gains.

What had kept `quality` at 0.7 was that nothing showed small text stays readable. The real-window check, both weights in turn, on a generated page of 36 links and 12 small buttons in 11-pixel type (Safari, the page alone) and on Calculator, Dictionary and Font Book; "right" is a first command that is a click inside the control's real frame:

| asked to click a named control, with the picture | `quality=0.7` | `quality=0.5` |
| - | -: | -: |
| writer, small-type page | 48 of 48 | 32 of 32 |
| writer, three apps | 64 of 69 | 43 of 46 |
| decision model, small-type page | 25 of 64 | 44 of 96 |
| decision model, three apps | 91 of 161 | 68 of 130 |

No difference either way that these counts can show. What they do show again is how weak the decision model's pictured answer is on small real controls, about half right at either weight and less on small type, which is what the list going first and `Trust` are for. **What is not shown:** the pictures in this check are one window on an empty screen (19 to 53 KB), lighter than the owner's screens, and nothing here is live use. `--tune quality=0.7` is the older weight.

`--probe list` takes `--writer` with `--sight` since that day, which asks the writer through the owner's sign-in instead of the decision model.

**The looks thrown away during pauses.** 7 of 8 requests on the new build were asked about before the words had settled, 19 looks in all, because a real silence of 0.11 to 0.2 s ends a request and people pause that long between phrases. Measured, it costs little: the look that is used starts a median 153 ms after the voice stops (201 at the 90th percentile), a thrown-away look ran a median 193 ms, and of the 48 calls started for them 4 were answered. Requests sent right after two or more cancelled pictures did take longer to send (524 against 352 ms to the decision model, 343 against 212 ms to the writer, six cases each), which fits the line's behaviour under load. Holding the pictures back for a moment at such a silence would save that and cost the same moment on every real end, so nothing was changed. The earlier idea of an end-of-speech model has nothing left to win here: the end is already found in 0.15 s.

**A sure list step that waited for the picture.** One live request had a list answer of 0.98 for a click and still acted only when the pictured answer came, 0.76 s later: the third rule (`WindowControls.onTop`) had not passed it. `--probe top` counts, in the front window of each running app, how many listed controls pass and what kind of thing the app named instead; counts and kinds, never a label. In the owner's Brave window 84 of 100 passed: 9 tabs and 4 toolbar menus did not, the app naming a group or link 12 to 16 times their size at their point. Letting a step through when what was named is a small strip around the control and holds the control was tried: it let none of them through, because the group Brave names is neither above nor below the tab in its tree, and it was taken out again. On the generated page the rule as it stands flagged all 20 controls under a banner whether or not accessibility could see the banner (one with text and a button, one hidden from it, one plain box) and passed 99 of 101 without one. So tabs and toolbar menus in that browser wait for the picture: slower, not wrong. An attempt in the run log now carries `covered` when that happens, so the owner's own use will say how often.

**The ledger.** Two dollars may be held since that evening, 300 millionths a decision call, 6,600 decision calls and 13,000 writer starts: one call for the small-type page cost just over the 200 held for it and stopped the check, and the open hold was written off as `unknown`. At the end of the day: 4766 decision calls, $0.6381 reported, 3031 writer starts, 106.3 cents held.

### Another kind of picture file — 22 December 2026, late

The owner asked whether the screenshot could go as a smaller kind of file. On one real pane of the owner's screen at 1176 pixels (kept on the Mac and deleted afterwards, nothing sent): the JPEG at 0.5 that is sent today is 102 KB and takes 2 ms to make; at about the same sharpness (luminance PSNR 37.4 dB) AVIF is about 40 KB in 32 ms, HEIC 48 KB in 25 ms and WebP 51 KB, in 13 ms at the encoder's quicker setting. PNG is 506 KB.

**What the services take**, asked with real calls (`--probe list --sight`, Calculator, nothing clicked). The decision model's service refuses AVIF and HEIC with HTTP 400 and says it "accepts only base64 data URL images in PNG or JPEG format", which rules out WebP there as well. The writer through the ChatGPT sign-in refuses AVIF and HEIC ("unsupported image format") and accepts WebP. macOS writes JPEG, PNG, HEIC and AVIF itself and does not write WebP.

**WebP for the writer alone, raced** (typed requests, drawn screens of 190 KB grain, 33 runs an arm, all 99 correct; the decision model kept its JPEG and the lighter copy was made off to the side; `JPEG again` is the default a second time, to show the noise):

| arm | writer's request | its upload (90th) | writer's reply | finished (90th) | first action |
|---|---|---|---|---|---|
| JPEG, the default | 105 KB | 124 ms (273) | 1464 ms | 1792 ms (2800) | 605 ms |
| JPEG again | 105 KB | 120 ms (246) | 1527 ms | 1836 ms (2960) | 616 ms |
| WebP for the writer | 37 KB | 51 ms (115) | 1350 ms | 1792 ms (2753) | 638 ms |

The writer's upload is about 70 ms shorter and its reply about 0.1 s sooner, where the two identical arms differ by 63 ms. The finish does not move at the median and neither does the first action: both mostly come from the decision model, which keeps its JPEG. The trial made the WebP with a command-line encoder on this Mac, which adds the cost of starting a process to every picture; a library inside the app would not.

**Small text on real windows**, the writer asked to click a named control, each window photographed by itself: a generated page of 36 links and 12 buttons in 11-pixel type, 24 of 24 with JPEG and 24 of 24 with WebP; Calculator, Dictionary and Font Book, 24 of 27 against 23 of 27, the misses in both being disabled or already selected controls that it declined to click, and Font Book's search field, which it clicked beside.

### WebP for the writer, built in — 22 December 2026, late

The owner chose to add the encoder. It is libwebp 1.6.0 through the package `SDWebImage/libwebp-Xcode` at exactly 1.6.0 (`Package.resolved` holds the commit; its submodule is Google's own v1.6.0 commit, 4fa2191), linked into the app, which grows by 0.37 MB. Its licence is in `Licenses/` and `build.sh` puts it in the app. `Sources/Agent/LightPicture.swift` makes the file; `--tune webp=0` is the JPEG as before.

**How it runs.** The WebP is started before the JPEG is made, off to the side, so part of its time passes while the look is still reading the controls. Only the ChatGPT writer is sent it; a decision model, an added model and the writer through OpenRouter keep the JPEG. A WebP that cannot be made is a JPEG. A request turned down as a whole (`GPTBrain.turnedDown`), before any command came through, is asked once more with the JPEG, and if that is taken the JPEG is sent for the rest of the run. That second path is tested with scripted refusals, not with the service.

**The encoder's settings**, timed in a release build on two drawn pages of small type at 1176 by 764 (15 runs, medians, 1.4 ms of preparation not included; sharpness is luminance PSNR):

| setting | everyday page | busy page |
|---|---|---|
| JPEG 0.5, what was sent | 127 KB, 2.0 ms, 38.0 dB | 332 KB, 3.8 ms, 33.3 dB |
| WebP 60, method 0 | 86 KB, 9.9 ms, 40.5 dB | 236 KB, 18.4 ms, 35.8 dB |
| WebP 60, method 2, the default | 73 KB, 18.3 ms, 39.4 dB | 224 KB, 30.1 ms, 35.4 dB |
| WebP 60, method 4 | 70 KB, 33.4 ms, 39.9 dB | 211 KB, 53.7 ms, 35.9 dB |

At about 1 ms a KB, method 0 and method 2 come out about even and method 4 loses. The encoder's own two-thread mode would save 2 to 3 ms; the package does not switch it on and a build flag for it was not added.

**Raced in the real build** (typed requests, drawn screens of 190 KB grain, 33 runs an arm, all 99 correct):

| arm | writer's request | its upload (90th) | writer's reply | finished, median (90th) | finished, mean | first action |
|---|---|---|---|---|---|---|
| JPEG | 105 KB | 161 ms (308) | 1646 ms | 1895 ms (3031) | 2120 ms | 630 ms |
| JPEG again | 105 KB | 116 ms (279) | 1552 ms | 2043 ms (3047) | 2166 ms | 618 ms |
| WebP, the default | 37 KB | 29 ms (123) | 1524 ms | 1778 ms (3349) | 2176 ms | 612 ms |

The upload is about 0.1 s shorter. The finish is lowest at the median and no better at the mean or the 90th percentile, so no gain in the whole request is shown. The drawn grain shrinks more as WebP than a real screen does (a real pane went from 102 to 51 KB), so a live upload should gain less than this.

**Small text on real windows**, asked as before: the page of 11-pixel type 24 of 24 with WebP (24 of 24 with JPEG earlier the same day); Calculator, Dictionary and Font Book 23 of 27 against 24 of 27 with JPEG, the same misses as in the trial.

**What is not shown:** the owner's live use. The ledger after the race: 5670 decision calls, $0.7298 reported, 3497 writer starts, 133.5 cents held.

### The small waits in a look and in the input — 22 December 2026, last

From the owner's log on the build before (14 spoken runs): the list of controls kept a look waiting a median 43 ms after its picture; the look after going back took its own picture in 284 ms where the stream has one in 7; a writer's command that was ready waited 40 ms for a pictured answer in 7 of 30 looks that were used; and `Task.sleep` ends 1 to 5 ms late, several times a click. Five switches, each on by default and off with `--tune name=0`:

- `ready`: the controls are read ahead while the words arrive and in the last 60 ms of the wait after a step. What was read is used only if nothing was done since and the windows look the same (`Sketch.swift`: one brightness for every 4 by 4 pixels, judged per app). The window in front and the one being worked in must be unchanged; a window behind that was moving on its own already, such as a playing video, may go on moving.
- `wide`: eight elements of a window are asked about at once and put back in order, instead of one after another.
- `history`: the look after going back or forward uses the stream. The wait before it ends 150 ms after the window being worked in last changed, or after 430 ms.
- `handed`: once the list answer has left a look to others, a writer's command that is ready is taken at once.
- `brisk`: short waits end on time (`Pause.swift`), and the wait after a shortcut or a scroll is paid only if more input follows.

**Local timings** on a disposable window with scripted input, no model, the final code; a video or another app was moving behind it. Median / 90th percentile in ms, 30 an arm:

| | native, before | native, after | web page, before | web page, after |
|---|---|---|---|---|
| look when the words end | 38 / 43 | 26 / 34 | 40 / 46 | 26 / 35 |
| click | 63 / 66 | 57 / 61 | 63 / 65 | 57 / 63 |
| click to the next look taken | 196 / 206 | 181 / 188 | 196 / 203 | 179 / 186 |
| back to the next look taken | 428 / 437 | 351 / 448 | 431 / 438 | 351 / 455 |
| shortcut | 46 / 47 | 1 / 2 | 45 / 47 | 1 / 2 |
| scroll, 5 notches | 53 / 56 | 37 / 40 | 53 / 56 | 36 / 39 |
| typing 40 characters | 123 / 125 | 93 / 93 | 122 / 124 | 93 / 93 |

After going back, the list of controls was out of date in 26 of 60 looks before and in none after. What was read ahead was used in 43 of 60 looks. Going back is slower at the 90th percentile, because a page that takes 330 ms to come back is waited for.

**On a Mac with every core busy** (80 clicks an arm): the first version looked before the click had taken effect 7 times where the old code never did. The wait counted from the start of a click, and a slow click used it up; it now lasts at least 95 ms from the click's end, and that left 1 in 80. The list missed controls 11 times before and twice after. A click's 90th percentile is worse there (109 against 76 ms), its median better (59 against 62).

**Raced** (generated screens, real models; the old switches off against on):

| | runs an arm | correct before / after | first action | finished |
|---|---|---|---|---|
| typed, 14 tasks | 56 | 56 / 55 | 626 → 630 ms | 1891 → 1767 ms (mean 2057 → 2095) |
| simulated speech, 11 tasks | 33 | 33 / 33 | 808 → 852 ms | 2000 → 2106 ms |

No gain in the whole request is shown: the models' own swing from run to run is larger than what these switches save, and the race draws its screens in memory, so reading controls, taking pictures and real input are not in it. The one wrong run was the writer misreading a price table, asked the same way in both arms. The race ran before the wait was corrected, and its new arm still had the change below that was taken out.

**Tried and taken out.** *Compressed requests* (gzip): OpenRouter's decision endpoint refused them twice while the same run uncompressed went through. ChatGPT takes them, and its upload stayed at a median 26 ms with 42 KB cut to 30 (20 runs an arm). *The list question sent ahead of the pictures*: in the owner's log 9 of 34 such questions took over 35 ms to upload, but none of 72 did in a race with 158 KB pictures, and the answer came no sooner (568 against 584 ms, 18 runs an arm).

**What is not shown:** the owner's live use. The ledger after these races: 6586 of 6600 decision calls, $0.8277 reported, 4060 writer starts, 160.9 cents held. Four calls that a refusal left open were entered as `unknown`.

## A job is seen through to its end — December 22, 2026

From the owner's log (build 08:02): a review of the people they follow ended after a click, a wait and one `read`; two follow-ups ended with no action; the next did 12 steps and ended with “I stopped again—sorry. The review isn’t finished, and I haven’t unfollowed anyone yet.” No step had failed. The writer had used `done` to report progress, the loop ended the request on any `done`, and each follow-up was a new request that was shown the old one as “finished”.

Switch `whole`, on by default: `say WORDS` (taken out the same day, below), `resume #ID`, and one check of a `done` that may be only an update. An earlier request is now shown to the model as “ended by you”, whatever the switch.

**Raced** with the writer alone (typed, generated screens, no decision model, nothing charged). `visit` opens ten people one by one and unfollows four; `carryon` is “Continue.” and `complain` is “Why did you stop?” after a job that stopped after one person. “Right” is exactly the right four unfollowed; stray clicks are counted apart.

| | `whole=0` | `whole=1` |
|---|---|---|
| `complain`, final code | 0 of 4 went on | 6 of 6 went on, 6 right, 1 with a stray click |
| `carryon` | 4 of 4 right, 1 with a stray click | 8 of 8 right, 1 with stray clicks |
| `visit` | 7 of 8 right | 7 of 9 right |
| 14 everyday tasks, 42 runs an arm | 40 correct, median 2337 ms, mean 2928 | 41 correct, median 2457 ms, mean 3221 |

`visit` shows no gain. The rows for `carryon` and `visit` mix wordings of the check, and the last fix was made after them. The two wrong `visit` runs: one said everyone was reviewed with one person never opened, before the check asked for every item; one unfollowed a fifth person by a click on the wrong row, which no check at the end can undo. Before the last two fixes “Why did you stop?” still ended in an apology: 4 of 4 with only the first version of the check, 1 of 4 when the model looked up its history first.

`compare` takes one more reply, because the writer ends it with words after a click; they are on screen before the check is sent.

**What is not shown:** the owner's live use, speech, and a decision model beside the writer. The early stop itself did not come up in `visit` with the old wording, only in the follow-up. The ledger: decision calls unchanged at 6586 of 6600, 5389 writer starts.

**The same afternoon: “read 3”.** On that build (13:22) the owner's next request did a click, a wait and one `read`, then showed “read 3” and ended. Both of the writer's next replies were 8 tokens long. The line has no position, so it was no command, and a reply without a command is taken as the answer; the check asked once, got the same line and ended the job. The reading's own result had told the writer to “read again from here”. The raw reply is not logged, so whether it was `read 3` or `done read 3` is not known; both are handled now, and so is a bare `done` followed by a command. `read N` goes on where the last reading was. Any other command with a part left out is told to the model as a failed step. After `done`, only reading on is carried out: text in an answer that looks like a click stays text.

**No narration**, by the owner's word: `say` is gone, words after work are held back until the check has passed (streamed drafts too), and the model is told that words after `done` are only an answer or what could not be done. Raced with the writer alone: nine tasks, 27 runs, 26 correct (the miss was `compare` marking the wrong room), and words were shown in the 6 runs that asked a question and in none of the other 21. The new `feed` task (a list read in four goes) was right 3 of 3; the writer did not repeat the “read 3” slip there, so that fix rests on its tests.

**Words said while it works.** The owner's 13:41 run took the job up again (`resume`, live, the first time), did two clicks and opened an app, then ended right after they spoke again. Words said during a job were handed over as the request, with the job as “context only … never resume a superseded goal”. Now the job stands unless those words change, replace or cancel it, every `done` after such words is checked, and an answer to them is shown at once. Raced with the writer alone, “Why did you open that one?” during `visit` (`remark`): `whole=0` ended the job 3 of 3 times with nobody unfollowed, `whole=1` finished it 3 of 3. `replace`, `edit` and `stop` were right 9 of 9 in both arms; a corrected request is checked once more, about 1 to 3 seconds at its end. Showing that answer at once came after this race.

## What it did, and switches that take their time — December 22, 2026

**“How many did you unfollow?”** On build 13:58 the owner had it go through the people they follow: 7.6 minutes, 185 actions, 40 readings. It ended when they said that was enough. The next question took six history lookups and 13.4 s after the voice to answer “1”; the owner had seen about three go. An earlier job was shown to the model by its first step, its last four and its last three notes, 576 bytes of 126 KB for a made-up job of that size, and each lookup fetched 6 KB of a transcript that is mostly what was read, at a whole reply each. Which pages it read is not logged; the sizes say about the first quarter.

Switch `deeds`: the list of what was done goes with the next requests. Raced with the writer alone on a made-up job over 45 people with three unfollowed (typed, nothing charged), `tally` (“How many did you unfollow?”) and `names` (“Who did you unfollow?”), two sets of 8 runs an arm; the second set adds a person judged but not acted on:

| | `deeds=0` | `deeds=1` |
|---|---|---|
| Right | 0 of 16 | 16 of 16 |
| Model replies until the answer | 2 to 10 | 1 |

One of the 16 was marked wrong by the scorer because it added that the last person was only noted; the scorer now allows that.

**“Connect to my personal hotspot.”** The owner saw the cursor go behind the Wi-Fi panel and nothing happen. The run log has eleven clicks in 20 s and a stop. Two findings:

- The cursor's window was at level 25 and what drops down from the menu bar is at 101, so it was drawn behind. It is at 1000 now.
- Read passively while the owner opened the panel (kinds and actions only, nothing pressed): its rows are switches (`AXCheckBox`, `AXToggle`) that take an accessibility press, and a hit test at a row returns that switch. So the clicks had a target. Joining takes seconds, the switch reads off until then, and on a throwaway panel built the same way every second press called the join off. That this is what happened live is inferred, not recorded: the log keeps no labels and no results.

Raced on a made-up panel whose switch comes on after 5 s (`join`), writer alone, 5 runs an arm: pressed once and left alone in 2 of 5 with `again=0`, 5 of 5 now. One run with Jev beside it: one press, three waits, done at 7.4 s. The decision ledger is at 6591 of 6600.

**A weakness left as it is.** “Why did you stop?” (`complain`) was run eight more times that afternoon. In three of them, all with the new switches on, the writer clicked “Follow” on the person already unfollowed, twice over and over until the looks ran out; on a real page that would follow them again. The two arms send byte-identical text in that task (checked look by look with scripted replies), so the new switches are not the cause.

## A faster Terra without a live session — December 22, 2026

**The question.** `gpt-6.1-terra` takes text and pictures, not live video or voice. So: is there a faster way to ask the same model, without a realtime model?

**Raced** with `--probe race`, the writer alone, `grain=14`, eight tasks, typed requests on generated screens, not live. First action and finish are medians in ms; the four races of the day are put together:

| Arm | Runs | Right | First action (p90) | Finished |
|---|---|---|---|---|
| `before` (every speed switch off) | 54 | 54 | 2012 (3155) | 4308 |
| Terra, standard speed | 90 | 90 | 1823 (2593) | 2133 |
| Terra, `tier=priority` | 90 | 90 | 1522 (2127) | 1790 |
| GPT-6.2 Sol, `tier=ultrafast`, effort low | 34 | 33 | 1566 (2729) | 2028 |
| GPT-6.2 Sol | 14 | 14 | 1992 (3332) | 2128 |
| GPT-6 Luna | 14 | 13 | 1736 (2791) | 2413 |

`before` ran in two of the four races only. The fast tier's gain at the first action is 301 ms (95% interval 184 to 454, resampled). The reply still names its tier `default`, so the times are the only evidence that it is honoured. OpenAI's price page says Terra in Fast mode uses 2.5 times the plan's included usage, and Sol in Ultrafast 6 times. Two of the races were cut short; every finished run is counted. The owner chose the fast tier for everyone; it is the default now, with a switch under Settings. A tier the account may not use is refused by name (“Unsupported service_tier: …”), and that request is sent again at the standard speed (`FastTier`).

**Tried and dropped.**

- Cache marks. GPT-5.6 and later reuse what they have read only up to a marked place. The ChatGPT sign-in refuses both `prompt_cache_options` and `prompt_cache_breakpoint` (“not supported on this model”). In the owner's log it would not have helped: 1763 ms to the first words with cached tokens (n=213) against 1774 ms without (n=102), at 4,500 to 7,000 tokens. The switch was removed.
- OpenRouter's `openai/fast` host, at twice the token price. The first three requests answered in 1.6 to 2.2 s, then every one was refused with 401 “Provider returned error” while the `openai` host kept working on the same key. The race keeps its `api…` arms (`host=…`) to try again.
- GPT-6.3 Astra, which does take video and audio. It cannot be asked without reasoning; at `effort=low` the first action took a median 3706 ms (6 runs, all right), about twice Terra.

**Typing.** 0.5 ms after each character instead of 2 (`--tune keys=2`); 0.6 since December 26. 600 characters posted to a throwaway process: 1253 ms before, 340 ms now, three runs each, every character there and in order. Real apps followed on December 23, further down.

**Built the same day.** A start shortcut (Control-Shift-Space, a Carbon hot key, which needs no permission), opening at login, custom instructions for both models (`DirectAgent.standing`), the windows on the displays that are not in the picture, in words (`ScreenLayout.elsewhere`), and recordings of tasks, off until switched on. Checked outside the app: each shortcut registers and its handler runs; a follow-up within 1.5 s stays in the same film, which has no sound. The Settings page was looked at in a separate copy (`--diagnostics --settings-menu`); its rows and the dialog have not been used in the owner's running app, and no second display was attached. Still missing: hearing the Mac's own sound, and controlling another computer.

## The first live run with the fast tier: why it stopped and went in circles — December 22, 2026

Build 16:24, eight spoken requests from 16:27 to 16:38, all logged as finished. With the owner's word the saved session of those requests was read once, from a copy that was then deleted; nothing in the app reads it out. Replies on the largest screens (over 11,000 tokens) took a median 1672 ms (n=16) against 2120 ms earlier that day (n=32); at 8,000 to 11,000 tokens there was no clear difference (1634 against 1659, n=64 and 7). The apps were not the same, so this is no proof of the tier.

- **It gave up before looking.** “I couldn’t open the profile editor” stood in the same reply as the click that opened it, so it was written before the result could be seen. Words after an action ended a job at once. Now, once a job has taken a step in an earlier reply, such words are checked against a new picture.
- **It took the correction for a new job.** “It already is open” got one click and a bare `done`. A `done` after one or two actions that follows, within a minute, a job that ended with words is now checked once, with that job's number and its last words. (Without the limit of two, a raced `carryon` had carried the job on by hand, was asked, took it up again and ran out of looks.) A reply that acts and ends still ends at once.
- **It went in circles.** In the banner job two browser tabs were clicked in turn for about 50 s, and later two folders in the file window. On the fifth click that only alternates between two places the model is told so (`Circling`). Nothing is refused.
- **It misheard.** Two requests had a wrong word in them; one led to a question back, the other to a wrong step. See the names on the screen, below.

An unchecked bare `done` was suspected first and is not the cause: of the day's requests, those whose end was checked were followed by new words within ten seconds as often (6 of 8) as those whose end was not (8 of 12).

All three belong to `whole`; `--tune whole=0` turns them off.

Raced with the writer alone, fast tier, against the build before (typed, generated screens): six everyday tasks 23 of 24 right, median 3002 ms to the end, against 11 of 12 and 2592 ms; `visit`, `carryon` and `complain` 5 of 6 right, median 49700 ms, against 4 of 6 and 46628 ms. Too few runs to call it better or slower; everyday requests took about the same number of looks (1 to 4 before, 1 to 4 now), so no extra check was added to them. The everyday runs mix the code before and after the limit of two. None of the tasks goes in circles, so `Circling` rests on its tests, and none of the three is proven in live use yet.

### Thinking, names on the screen and dead clicks — December 22, 2026, evening

**A little thinking after the words are finished (`effort=low`, was `none`).** Raced on generated screens, typed requests, `grain=14`, fast tier. Medians in ms:

| Race | Setting | Right | First action | Finished | Stray clicks |
|---|---|---|---|---|---|
| Writer alone, nine everyday tasks | `none` | 65 of 68 | 1468 | 2729 | 5 |
| | `low` | 68 of 68 | 1504 | 2421 | 0 |
| Writer alone, `visit` `carryon` `complain` | `none` | 4 of 9 | | 42654 | 6 |
| | `low` | 8 of 9 | | 46944 | 0 |
| Jev and Terra, eight everyday tasks | `none` | 31 of 32 | 732 | 1676 | 2 |
| | `low` | 32 of 32 | 676 | 1473 | 0 |
| Jev and Terra, `visit` `carryon` `complain` | `none` | 4 of 9 | | 47895 | 22 |
| | `low` | 8 of 9 | | 55481 | 7 |

Task by task, writer alone, `low` took 23 ms longer to the first action and 16 ms less to the end: no difference that could be told from chance. Long jobs take longer because they are carried through instead of ending early. The weak spot was sums: `compare` (the cheapest room, with a fee) failed in 26 of the day’s and earlier days’ 160 runs that were not set to `low`, on many builds and some for other reasons, and in none of the 16 runs of the first row with it, against 3 of 16 without. While the owner is still talking the writer is asked without thinking, as before; almost no live look is of that kind. Thinking only after a failed step or in a long job was tried first and dropped: the slip in `compare` is made on the first look. Through OpenRouter alone, with nothing said about effort, 12 of 12 were right, so nothing is sent there.

**Names on the screen for the dictation engine (`hints`).** The engine takes a list of phrases to expect. It now gets the owner's own list, then up to 80 names from the windows in front. With synthetic voices from files, Australian English: 135 of 174 names right against 93, and 39 wrong words of 516 in ordinary sentences either way. “Open my ex profile” from the live run was reproduced and becomes “open my X profile”. A list set while listening is ignored until `finalize(through:)`, which is therefore called, in a pause only. Through the real speaker and microphone (`--hear --open-mic`, one synthetic voice): nine phrases with a window of names open, “Ghostty” was right with names and “Gosti” without, the other names came out the same or nearly so; and with the window opened only after listening had begun, “Ghostty” was right twice of twice against none of two. Clearing the list under **Settings → Dictation…** turns these off too. Not measured: a person speaking, a noisy room.

**The same dead place again and again.** One of the raced jobs pressed “Follow” on a row that needed nothing seven times, a look each time. The third such click in a row is now pointed out (`Circling.again`), in words that leave a stepper or a “Next” button alone. A click that fails each time counts too. It rests on its tests.

**A reply that never ended.** One raced job stood still for over two minutes at a full processor core. The writer had given its first command and then drifted into blank space without end; the second ask that covers a late reply stands down once a command has come, and nothing else limited it. A reply is now over after 600 characters in a row that say nothing (`CommandReader.adrift`): what was done stands, the unfinished line is dropped, the connection is closed and the job looks again; a reply that had done nothing is asked again. The live log has no such case in 1,883 calls to the models.

**The finished build, raced once more** (Jev and Terra, all of the above in it): `compare`, `banner` and `favorites` 12 of 12 right, first action a median 654 ms; `visit`, `carryon` and `complain` 11 of 12, one stray click in all, median 51634 ms, no reply left hanging. In one of them the job opened the same profile and went back again and again until `Circling` said so, and then read each page and finished. None of this is live use.

**Tried and dropped.** Sending the picture from before the last action beside the new one: everyday tasks 19 of 20 either way, long jobs 1 of 5 right with 34 stray clicks against 3 of 4 with none.

**A wrong message.** OpenRouter's 401 “Provider returned error” means the host behind it failed, not the key. It now says the service is down.

### Pop-ups, dead clicks, named buttons and everyday commands — night of December 22 to 23, 2026

Four changes. All runs here are typed or simulated-speech requests on one disposable full-screen window with native controls, the owner's setup (Jev and Terra), nobody at the Mac. None of it is live use.

**A window above the ordinary level (`WindowKey.marked`).** Only windows at level 0 were read, so an alert or a palette had no names on the list and the buttons behind it did: Jev pressed Open for Save twice in two. The windows that the app in front, or the one being worked in, floats above the rest are now read and hide what is behind them. Menu bars, other apps' overlays and a sheet of glass over the whole display are left out. An alert with Open, Cancel and Save over a window with the same names: Save in the alert 4 of 4 times without a model (86 to 94 ms), and in the one run with the model asked (`named=0`, 696 ms).

**A control named outright (`named`) and everyday commands (`instant`).** From the request to the right press, in ms:

| Request | Before | Now |
|---|---|---|
| “Click the Save button”, typed | 720 (median of the evening's rounds), 760 and 1102 tonight | 90 to 103, 8 runs |
| The same, spoken (simulated), after the last word | 886, 989 (missed the button), 1059 | 632, 636, 638 |
| “Open a new tab”, typed | not timed | 38 to 49, 5 runs |
| “Undo”, typed | not timed | 38 to 41, 3 runs |
| “Click the Save button for the second report”, two of that name | the model | the model: 668 and 719, right both times |

What is left when spoken is the wait for the end of the words (500 ms without a change), which is unchanged. `--probe names`, read-only, on the windows that could be read that night: 47 of 52 names in Brave and 24 of 26 in GG Coder were the only one; reading a window to its end took 198 and 50 ms, the menus 2 to 10 ms. The usual list is cut short in a browser, so the longer read is paid only once a single match has been found.

**A click that changed nothing (`missed`).** The frame before an input and the one after the settle are compared pixel by pixel. On a button that answers only to its second click (“Follow Bo Lindt”):

| Build | Followed |
|---|---|
| `missed=0` | 0 of 1 |
| The note alone | 1 of 2 |
| The note, and the writer asked | 0 of 3: the `done` kept from before the click ended the job |
| That `done` no longer used, and an end right after a dead click looked into once | 4 of 4 |

A button that works and shows nothing was pressed once, not twice, in 3 of 3 runs; saying “done” took 2.0 to 2.2 s against about 1.4 s for one that shows something. Freefall refuses `done` instead, which cost it about 3 s when it was wrong. A blinking caret, a video or a clock with seconds counts as a change, so on a busy screen the note is simply not given.

**Raced** all the same, for harm: nine everyday tasks 18 of 18 right with and without it, first action a median 612 and 618 ms. Long jobs over the night's four races 10 of 14 with it and 11 of 13 without; the note never fired in any of them, so that difference is chance.

### What had not been tried: Settings, a second screen, fast typing, the Mac's own sound — December 23, 2026

Nobody spoke and the owner's running copy was not touched. Throwaway windows and separate copies of apps throughout.

**Fast typing in real apps.** 639 characters (doubled letters, quotes, accents, Chinese, an emoji, new lines) typed by `Hands` into separate copies started for this, each reporting what it got.

| App | Before, 0.5 ms | Before, 2 ms | Now |
|---|---|---|---|
| TextEdit | 5 of 5 | 5 of 5 | 3 of 3 |
| Brave, text box | 6 of 6 | 4 of 4 | 3 of 3 |
| Brave, rich text box | 3 of 3 | 2 of 2 | 3 of 3 |
| Brave, a page that takes 4 ms a key | 3 of 9 | 0 of 8 | 10 of 10 (5 at each wait) |
| VS Code | 9 of 9 | 3 of 8 | 10 of 10 (5 at each wait) |
| Ghostty, in front, once its window is open | not tried | not tried | 6 of 6 |

The fault was a full stop typed after a word (“Bookkeeper. Aaron”). macOS turns a second space into one, and asks the app what stands before the cursor; an app that lags answers with the space before last. A space now travels with the letter beside it, which also saves about 15%: 350 ms against 420. A page that takes key presses itself instead of using a text field gets the letter and not the space (tried on a made-up page); `key space` still reaches it. A process that quits the moment it has typed loses the last few characters: only a test does that.

**A second screen**, made in software (`CGVirtualDisplay`, 1920x1080, to the right). The app in front on it: a named button 87 to 99 ms (3 runs), a new tab 35 and 39 ms, the same button with the model asked 653 to 972 ms in 4 runs and 2750 in one. “On my other screen, click the Save button”, asked with the first screen in front: right 3 of 3, 3.1 to 5.5 s, one look more than usual. A real second monitor has still not been tried. Two rounds before these had the wrong window in use and are not counted. In them the model, seeing nothing happen, opened the owner's Safari and pressed New Tab in it: a test that lets a model loose has to end the moment another app comes forward, not a second later.

**Settings**, in a copy with its own preferences: every shortcut choice is kept, the switches for login, recordings and hearing the Mac go on and off, and the instructions dialog saves, says when the text is too long, and Cancel keeps the old text. Not pressed: Fast ChatGPT replies. No shortcut was pressed on the keyboard.

**The Mac's own sound.** A sentence of ten seconds played at 3% volume came back word for word, the first words 1.2 s after it began. Asked about it: “Margaret Doyle” after 2.3 s and “£9,000” after 4.5 s, both right; with the switch off it said it had no record. The processor: 0.4% with nothing playing, 6.0 to 6.8% against 5.2% for the whole app while it played. Not tried: a real call, music, several voices, or whether a second recogniser slows the owner's own dictation.

### Two questions from the owner's live log: pauses, and instant clicks that never ran — December 23, 2026

41 spoken requests between 01:02 and 02:02, from `runs.jsonl` alone; no words of theirs were read.

**Instant clicks (`named`, `instant`) ran in none of the first 38.** They take a request that is one plain command and nothing else. 23 of the 38 had no action at all (questions and talk), 13 took two steps or more, and the two with a single step came out of 16 and 21 s of talking. Nothing was found broken; the shortcut does not fit how the owner asks.

**Pauses.** Nearly all are written by the writer, at the end of a reply after a click or a key, a median 1.2 s.

| Requests | Jobs with actions | Pauses, share of steps | Pauses and replies that were only a pause, share of the working time |
|---|---|---|---|
| December 22, two builds | 14 | 18% | 11% |
| December 23, 01:34 to 01:54, while test windows of ours lay over the screen | 6 | 43% | 41% |
| December 23, the rest | 12 | 28% | 26% (35 of 135 s) |

The middle row is spoilt by our own tests and says nothing about Skynoob. `effort=low` is not the cause: raced on drawn screens, 14 runs with it asked for no pause and 13 with `none` for four; saying on the click and key lines that no pause is needed changed nothing there and is not in the code. Drawn screens are ready at once, so the race cannot show a slow page. What is left is that real pages are slow or that the kind of job differs; the log does not tell, because it does not say when the screen had come to rest. Ending a pause as soon as the screen has changed and is still again is the next section. The race now lists the pauses asked for (`waits`), and a `--probe` run no longer shows an orb.

### A pause that ends when what it waited for has come (`ripe`) — December 23, 2026

A pause at the end of a reply ends once the window being worked in looks different from the last input or look and has then stood still for 0.4 s (`Eyes.ripen`, `Watch.settled`). It is never longer than asked. It is the whole pause when nothing changes, while anything in that window keeps moving, when another command follows it in the same reply, and when 2 s or more was asked for, which may be the owner's own “wait two seconds”. The share of the screen the stream reports as redrawn is no use for this: with one small animation in the window in front it was 56% at every frame, so the window is compared picture by picture (`Sketch`, 0.09 ms a frame).

**Measured** on 70 clicks on links and buttons of 36 public sites, in an invisible browser with an empty profile, every frame kept for 5 to 6 s. The 0.4 s was picked on the first 25 clicks and checked on the other 45, on other sites. “Different” is a look with more than 5% of the picture unlike what the whole pause would have shown; a wasted look is taken to cost 1.4 s.

| Pause asked for | Ended early | Saved, mean of all 70 | Different look | Left after paying for those |
|---|---|---|---|---|
| 750 ms | 30 | 113 ms | 3 | 53 ms |
| 1,200 ms | 44 | 352 ms | 6 | 232 ms |
| 1,500 ms | 51 | 555 ms | 8 | 395 ms |

Stillness of 0.2 and 0.3 s saved more and looked at half-drawn pages up to twice as often; 0.5 s saved less. Asking for a bigger change first did not help. The same frames put through the app's own code ended at the same moment as the experiment in 204 of 210 cases. On the live screen stream, watching only, nothing was ended that should not have been; `Task.sleep` ran a mean 46 ms over a 1.9 s pause and the strict timer used now 0 to 2 ms.

By these numbers a job with as many pauses as the owner's (26% of its working time) gets about 5% shorter. Not proven live: no spoken request has used it yet, the pages were loaded without a window, and apps other than a browser were not tried. The run log now has `asked` beside `ms` for each such pause, so the owner's own use will tell. One attempt used a visible browser meant to stay behind; it came to the front for about 20 s and was closed. Use `--headless=new` for page tests.

### Doing it while they talk (`during`) — December 23, 2026

The owner: “It does things as soon as possible. As soon as I talk. Not after, but during.” Their example, “pause the video … oh actually keep the video playing”, should pause it, do the rest, and set it playing again.

**Why it waited.** In five requests that afternoon 17 of the 19 looks taken while they talked were thrown away. Work began only at a pause (`ahead` was switched off on December 21), and carrying on after one cancelled the run, with everything under way, and took a slow one-off picture (a median 327 ms against 26). Now the words so far are asked about as they arrive, an answer stands when they have only gone on, and later words put right what they take back.

**Raced**, spoken word by word at three words a second on drawn screens, `|` being 0.8 s of silence; both models, 5 runs an arm, a median; not live. How long after its own words each step came:

| Request | Before | Now | Right, before and now |
|---|---|---|---|
| “Pause the video and then go to Favorites and then open the second one on the list.” | 5.2, 4.1, 2.6 s | 0.5, 0.4, 0.3 s | 5 of 5, 5 of 5 |
| “Pause the video and then go to Favorites and open the second one \| oh actually keep the video playing.” | 4.0, 5.5, 4.2, then play 0.7 s | 0.5, 0.5, 0.4, then play 0.8 s | 5 of 5, 5 of 5 |
| “Search for lighthouse \| keepers of Maine.” (typed and sent) | 3.4 s | 2.1 s | 5 of 5, 5 of 5 |
| “Send this one to Sam \| oh no wait, send it to Alex instead.” | sent to Sam as well in one run | asked first, every time | 4 of 5, 5 of 5 |

An earlier build sent it to Sam and then to Alex in one run of three: a decision model does not always leave sending to the writer. It is now asked whether its step can be put right (`undo`): 0.94 and more for pausing, opening and searching, 0.73 and less for sending. Under 0.8 the step waits for the end and goes to the writer.

**With the writer alone.** Partway through, OpenRouter answered 402, out of credit: the tests of that afternoon had used about 0.12 dollars by the service's own count and up to 0.1 more unreported. The app then works with ChatGPT alone, and so did the rest of the tests (2 runs an arm). Each step came 1.7 to 2.9 s after its words, against 5.1 to 6.7 s. One run typed “lighthouse” while the rest was still being said, so text that ends where their words ended is no longer typed; 2 of 2 after that. Ten everyday requests, spoken: 20 of 20 right with and without it. Changing or stopping a request, a remark in the middle of a long job and a long job: 10 of 10 with and without it.

**What it costs.** For a long spoken request about four times the questions: 35 decision calls against 8, and with the writer alone 11 to 16 ChatGPT requests against 3 or 4. Short ones, 2 to 4 against 1 or 2.

Not proven live: the owner's own voice, real apps, and what a recogniser that takes back several words does to a step already done.

### New words after a reading (`joined`) — December 23, 2026

The first live request with both models: 7 actions, none failed, the first 15.1 s before the voice ended. One stretch was slow: after a reading, the next words took 3.6 s to become a click. Every look after a reading went to the writer alone, which holds what was read, even when the owner had said something new.

**Raced**, spoken, drawn screens, both models, 6 runs an arm, a median; the reading itself is planned by the race so that every run goes on from the same place; not live. How long after “now open Ola Berg” it was opened:

| Request | Before | Now | Right, before and now |
|---|---|---|---|
| “Read through everyone in this list and tell me how many garden \\| \\| now open Ola Berg \\| and then go back to the list.” | 1.7 s | 0.1 s | 6 of 6, 6 of 6 |
| The same, with the recogniser starting a new stretch after the pause | 1.6 s | 0.1 s | 6 of 6, 6 of 6 |
| “… and open the one who grows moss \\| and then open Ola Berg.” (the order must hold) | | | 6 of 6, 6 of 6 |

What did not work: asking the decision model about the whole request (8 runs an arm, 1.7 s against 1.6: it chose to wait, because the count was still owed), and telling it in words to ignore that (1.6 against 1.8). Giving it the new words alone did, but then it opened the second thing first in 1 run of 5 until the earlier words came with the rule that their unfinished steps go first.

**Found on the way.** When the pause is over a second and an earlier step is still to come, “and then open Ola Berg” was taken as an update and done first: 1 of 6 right with and without `joined` (`behind`); put right below. Also seen: “Read through everyone …” sometimes opens the first person before the sentence is over.

### Nothing thrown away for a pause or a corrected word (`onward`) — December 23, 2026

Eight live requests on the build with `joined`: 20 actions, one failed, none with new words after a reading, so `joined` is still not proven live. In the longest, nothing happened for 7 s while the owner talked: five times in a row the answers under way were cancelled, some because they went on after a pause of over half a second, some because the recogniser had put an earlier word right. The writer needs 1.4 s and never got it.

**Raced**, spoken, drawn screens, both models, not live. “Mark just the cheapest room for seven people for three hours, counting the one-time setup fee. I don't want to book anything yet because …”, 13 s of speech:

| | Before | Now |
|---|---|---|
| In one go, every third update with a word wrong that the next one puts right (`reword`): marked, from the end of the voice | 1.7 to 4.0 s after | 5.3 to 6.3 s before |
| In four bits with pauses (`ramble`): right | 5 of 8 | 8 of 8, then 3 of 7 and 5 of 7 (below) |
| “… and open the one who grows moss (1.6 s) and then open Ola Berg” (`behind`): in the right order | 1 of 10 | 5 of 5 |
| Changing a request, replacing it, stopping it, a sending changed at the last moment | 16 of 16 | 16 of 16 |

**Wrong picks while they talk.** The answers that used to be thrown away were written with no reasoning (`early=none`), and some did the sum wrong with all the figures heard: 2 of 14, against 0 of 14 with `early=low`, which came about 0.1 s later. `low` is now used. What is left (2 of 7 `ramble`) is the cheapest room picked before “counting the setup fee” had been said, as `during` means it to; this drawn page has no way to put a mark right.

**A gap a test found.** A step marked as one that cannot be put right, in a plan whose request had since grown, was still carried out if the pause came before it. It now waits for the whole request like the rest.

### No click on a page that has gone (`aim`, `renew`) — December 23, 2026

The owner asked for a video two or three times: the page was refreshed, a different video in the same place was opened, one was found by searching and opened, and then pressed again, which paused it. In the run log four looks of that request began about 95 ms after a click, before the page had changed, and each click landed 1.2 to 2.8 s after its picture was taken. Which click was which is matched to the owner's account; the log does not hold it.

**Raced**, typed, drawn screens, both models, not live. `landing`: “Open Glass Mountains.”, the page comes in 0.5 s after the click with a player where the link was. `reload`: “Refresh the list, and then open Glass Mountains.”, the list comes back in another order after 0.5 s. The race draws the fault, so this shows what happens when it occurs, not how often it does.

| | Before | `aim` | `aim` and `renew` |
|---|---|---|---|
| `landing`: right | 3 of 6, then 0 of 6 | 6 of 6 twice | 6 of 6 |
| `landing`: median time to the end | 2.1 s | 3.4 s | 2.4 s |
| `reload`: right | 0 of 6 twice | 6 of 6 twice | 6 of 6 |
| `reload`: median time to the end | 3.6 s, wrong | 6.1 s | 4.6 s |

Before, `reload` went as the owner told it every time: refresh, the wrong one, and in most runs then pause. With `aim` alone 5 of 24 runs ended with words such as “Glass Mountains did not open”, though it had; none of the 12 with `renew` did.

**Real windows, looking only** (`--probe aim`): 35 listed controls in a browser window at rest, 1.3 s after the look, five times: none taken for gone, a median 0.1 ms each, 8.5 ms at the longest. A browser asked by point often answers for its own tabs and buttons with the page around them (13 of 35), which is taken as no answer, not as gone.

Not proven live: a real page coming in late under a click, a video playing in the window while another page loads, and how often either check fires. In the run log such a look says “target gone” or “screen turned”.

### Checking what is under a click and what was typed (`window`, `proof`, `facts`, `told`) — December 23, 2026

From NVIDIA's NOCA (arXiv 2612.29645) three ideas were worth trying: look at what lies under a point before pressing, read typed text back, and get the whole of a value that is cut off. Its planner, judge and approvals were left out: they would stand between the model and the hands, and the paper does not test its parts one by one.

**Raced** on drawn screens, `grain=14`, the decision model and the ChatGPT writer together, all four switches off against on; not live. The race drew the two faults itself (a field that corrects a spelling once, an alert that comes up 50 ms after the picture), so they show what happens when these occur, not how often they do.

| Request | Before | Now |
|---|---|---|
| “Search for brite horizen, that's how they spell it.”, in a field that corrects it | 0 of 4, spoken 0 of 4 | 4 of 4, spoken 4 of 4 |
| “Pin the notes.”, with an alert coming up over the button | 0 of 4, spoken 0 of 4: pressed “Erase old copies” every time | 4 of 4, spoken 4 of 4 |
| “What's the tracking number of the Juniper parcel?”, cut off in the list | 0 of 4, spoken 0 of 4: opened it and ended without a word | 4 of 4, spoken 4 of 4 |
| “Put the tracking number … in the note to the driver.” | 3 of 4, 0 of 8 in three earlier races; 13.2 s | 4 of 4; 5.5 s |
| “Which of these parcels arrives first?” | 1 of 4 | 1 of 4 |
| `visit`, `review`, `feed` | 6 of 12 | 8 of 12 |
| The 14 everyday requests | 56 of 56 | 56 of 56 |
| `pin`, `open`, `third`, `favorites`, `scroll`, `banner`, 10 runs each | 60 of 60 | 60 of 60, a mean 0.05 s later |
| `pin`, `search`, `answer`, spoken | 12 of 12 | 12 of 12 |
| `compare`, spoken | 1 of 4 | 2 of 4 |

The difference in the long jobs and in `compare` is too small to count. The new checks cost time only where they find something: `brand` takes about 2.8 s, `popup` 4.3 s.

**Why a question ended without a word.** On the page with the answer the decision model said `done` at 0.93 to 0.96, and that cancelled the writer, which was answering. `done` now also means that nothing is left to tell.

**What did not help.** Three longer wordings for `facts`, among them “and what is left to check” (1 of 6 against 2 of 6 on “which arrives first”): the writer looks at two of the three parcels and answers. The first, longer version also failed the test for a small model's budget; the sentence it made redundant was removed. The note about going round between places (`Circling`) now mentions `note` as well; it has no switch, so both sides of the race had it.

**Real fields and windows.** `Proof` read a hidden AppKit window from another process: text view and text field, 8 of 8 right, corrected words, a lost letter, quotes and an emoji among them. WebKit's input, textarea and editable page: 11 of 12, the first silent because the page had not yet put up its accessibility tree; no false alarm. 0.1 to 20 ms to start, about 0.1 s more when the text differs. The text was put in by the page or the app, not by keys, and in WebKit the field was looked up rather than being the focused one. Chromium was only asked whether it tells its caret (it does). Reading the list of windows takes a median 1.8 ms; over four minutes of the owner's own use, another window lay at a point half a second later in 1.8% of samples.

Not proven live: either check in the owner's real apps, fields that keep their own text model (documents and code drawn on a canvas), and how often they fire.

### Remembering the pages it left (`glances`), and shorter instructions that did not help — December 25, 2026

**Shorter instructions, taken out.** 11,754 to 10,383 characters. Thirty tasks, four rounds, the decision model and the ChatGPT writer together: 107 of 120 right against 111 with the full ones, the writer's first word after 1198 ms against 1182. File, skill and server jobs all right in both, with one more look each when short. In the owner's log those tools were used in 2 steps of about 1,500, so the lines are seldom needed, but they cost nothing that can be measured.

**What that race showed instead.** “Which of these parcels arrives first?” failed 8 of 8 in both arms, always the same way: it noted the first page, left the next without a note, then guessed or went round again. Three longer wordings had not helped on 23 December, so the Mac now keeps what each page showed.

Two faults of the drawn list were put right first: a notch moved it further than in an app, so five notches skipped a row, and it did not know `top` and `bottom`. The numbers below are with both arms on the corrected list.

| Request, typed, 4 runs an arm | Without | With |
|---|---|---|
| `soonest` | 2, median 17.7 s | 3, 9.5 s (the miss named the right parcel after one stray click) |
| `feed` | 1, 14.3 s | 4, 5.5 s |
| `review` | 4, 9.3 s | 4, 7.0 s |
| `visit` | 4, 39.1 s | 4, 27.6 s |
| `fillin` | 3, 7.5 s | 4, 3.1 s |
| the other 24 tasks | 96 of 96 | 96 of 96 |

The 14 everyday requests took 1.45 s on average against 1.38 s; that is not told apart from the noise: the first look, where nothing is told yet, was 0.03 s slower as well, and “Go back.” alone, slowed there by an unsure first answer, makes up much of the rest. Spoken, seven tasks: 27 of 28 against 26.

**Reading.** Made-up rows of names, prices and dates. From the 1176-pixel picture the model is sent: 38 of 72 numbers right at 11 points, 54 at 13, 65 at 15. From a sharp picture of a real window: all 336 right at 11, 13 and 15 points, light and dark; about 230 ms for the picture and 20 ms to read it.

**The recogniser's first start.** A program that has never used the careful recogniser waits 27 s for macOS to prepare it, and quick readings wait too. The second run takes 0.1 s. None of the 81 readings in the owner's log was longer than 7.5 s, so it had not been hit there; a new owner's first `read` would.

Not proven: the owner's own apps and real websites, scripts other than Latin, and pages whose text is mostly small print over pictures.

### An answer that jumped while it was written — December 25, 2026

The owner: “it kinda like re-renders as its typing it out”. `Tests/CardTrial.swift` streams three made-up answers in uneven pieces onto a real card in a child process and films it at up to 120 frames a second. No model, no click, one display.

```
swiftc -O -swift-version 6 -package-name skynoob -whole-module-optimization Sources/Agent/*.swift Tests/CardTrial.swift -o .build/CardTrial
.build/CardTrial [--keep DIR]
```

- **Cause:** `GlassText.turn` set the card's frame with its origin at zero, inside a transaction of its own, and `InkPanel.show` moved it back to the margin in the next. The first was often drawn: the card stood 40 points down and to the left of its glow for one frame. 34 such frames in 98 drafts on the first film and 19 on a second; none in two films after the change.
- **Text that changed its look:** “text” followed by a lone “-” is a heading in Markdown, so a line before a list went large and bold until the item's first word came. Links, tables and `*emphasis*` changed in the same way once complete. A test now replays five answers word by word and compares the place and font of every letter; a line that so far holds only code may still sit one point higher.
- **Found by reading, then shown with tests that fail without the change:** a sound at the microphone with no words took a half-written answer down and put it up again, and an answer given again after a second look was written over itself from its first word.
- **Not changed:** the card still grows by a whole line at a time, and an answer longer than the card's 72% of the screen can still move its last paragraph to the next page while it is written.
- **Not from this change:** three tests that time real pauses (`carryingOnAfterASilence…`, `aRestartBeforeAnything…`, `questionsWhileTheWords…`) fail in some full runs on a busy Mac. In turns at a load of 7 to 10: 14 of 30 runs on the code before this change, 11 of 30 after it, and never in 60 runs of their suite alone or beside a few others.

### Drawings that pointed at something else after a scroll — December 25, 2026

The owner asked what becomes of a drawing after a scroll. It stayed where it was, over other content. `ScreenInk` now compares what is under each drawing with the picture the model drew it from, about seven times a second and only while there are drawings (`Footing`, `Hold` in `Sketch.swift`).

- **What counts as the same:** how the brightness steps from cell to cell. Drawn pages, ten places: 0.0 to 0.6 after a scroll, 0.75 to 1.0 after the window moved, about 1.0 with a light hover.
- **When it hides:** at once during a scroll in that window, otherwise when a change has stood still for one look. Content that keeps moving, such as a video, does not hide it.
- **Coming back:** its place is looked for up and down the window, and what is round it has to match as well, so the same button in another row is not taken for it. Sideways scrolling is not followed. The writer is told which drawings are hidden.
- **Also wrong before:** `.optionIncludingWindow` lists no hidden or minimised window, so their drawings were erased as if it had closed (`WindowKey.exists`).
- **Checked** with a disposable window of its own. Of five runs on the final code two had no miss; in the other three the owner was using the Mac, with other windows over the trial or scrolling by hand. The steps: scrolls, whole rows, a moved and a wider window, hover, another tab, hiding the app, a changing row, and a scroll while the model was thinking. Gone or back 0.1 to 0.8 s after the change. A look takes 0.4 to 2 ms a drawing, a search 1 to 2 ms.

Not proven: the owner's own apps, a real trackpad scroll, real video, and a second display. A drawing on a display the stream does not show stays as before.

### Many clicks on one view: why a tune was put in six notes at a time (`batch`, `aim`) — December 26, 2026

The owner's live run of “Ode to Joy” in a note grid (one spoken request, 57 actions, 74 s): clicks 0.06 to 0.07 s apart in bursts of 6, once 12 and once 16, with 1 to 15 s between them. From the first note to the last about 5 s were clicks and 41 s were waiting for the next reply.

- **Six at a time was the instructions' own limit**; nothing in the code holds a reply to it. `batch` (on; `--tune batch=0`) asks for a whole pattern on a still view in one reply. The sentence is no longer than before: at 4 more characters the small-window budget test failed.
- **“Target gone” three times in that run.** A note makes a sound, and the browser then calls its window “Page - Audio playing - Browser” (seen in a throwaway profile, and gone again some 2 s after the sound), which `aim` took for another page: the last 6 clicks of an 18-command reply were dropped. `WindowControls.samePage` lets one part come or go behind the page's name. The other two came one after the other at the start of a reply. What set those off is not known; notes being played do change 24 to 30% of the place around them, against a limit of 12%. A place picked again from the newer picture is now gone only by the app's word or because the page is another one, so a view that keeps moving costs one new look, not two.

**Raced** (`--tasks beat`, 24 clicks on a drawn grid, typed, writer alone, `grain=9`, 3 runs an arm, all right): four replies and 6.6 to 14.6 s with `batch=0`, one reply and 2.5 to 2.6 s with it. Live, one spoken request on the new build put 24 notes in one go, after 11.8 s of waiting for the reply.

**A tune asked for by name alone** (`--tasks tune`, Ode to Joy). Later that evening, on the ChatGPT login, live requests went off to other pages or ended as `stuck`. In the race the writer said it needs “a public-domain score” or the notes: 1 of 14 right at `effort=low` with or without `batch`, 1 of 3 at `medium`. A line in the instructions saying that old tunes are public domain changed nothing (0 of 8) and is not in the code. With the notes in the request 8 of 8 were right, in one reply and 1.6 to 2.9 s; the task now asks that way. Through OpenRouter the same model had written it live without the notes; why is not known.

### Low thinking for every model — December 27, 2026

By the owner's word (“It should be on low thinking for any model”). Only the ChatGPT login was asked for `effort`; a model reached through the common chat format, the default writer through OpenRouter among them, was left on its service's own setting. `ChatBrain` now sends `reasoning_effort` (the format's own name; OpenRouter's specification lists it as the same as `reasoning.effort`). What the owner put in a model's `extra` stands. A service that turns the request down naming it is asked again without it alone, any other refusal takes all the extras away as before. **Not tried:** a paid call. A model that does not think unless told to may start to, and be slower for it; a tune asked for by name may now be turned down through OpenRouter as well.

### Does the fast speed work on Skynoob's own login? — December 27, 2026

Yes. Raced typed on drawn screens, writer alone, `grain=9`, six tasks ten times an arm in mixed order (`favorites`, `pin`, `search`, `answer`, `tune`, `beat`), about 02:00 local time:

| | Runs | Right | First action | Finished (90th percentile) |
|---|---|---|---|---|
| `tier=priority` | 60 | 60 | 1425 ms | 1805 ms (2606) |
| `tier=standard` | 60 | 60 | 3270 ms | 4644 ms (6955) |

Averaged over the tasks it finishes 2.4 s sooner (95% interval 2.0 to 3.3, resampled) and acts 1.9 s sooner (1.4 to 2.8). On 22 December the gain at the first action was 0.3 s: it depends on how busy the standard speed is. The reply still names its tier `default` at either speed, so that label says nothing. One session, not live.

### Letters out of place in typed messages — December 28, 2026

Two of the owner's three long messages to GG Coder that afternoon arrived with two characters moved: “implement a safeguard so Skynoob” as “implement aafeguard so Skyn soob”, “test a fix, and report the findings” as “test aix, and report th fe findings”. The run log has the same two typing steps as `the field reads something else`, so what the model wrote was right and the field was not; hearing and wording were not at fault.

- **Cause.** macOS makes a full stop of two spaces. When two key events in a row begin with a space, it holds the second back to look at the field, and in a web view the letters behind it do not wait. Every character was sent with the space *before* it, so any word of one letter (“a”, “I”) made such a pair. It happens only in the app in front, which is why `TypingTrial`, which types into a window behind, never showed it.
- **Reproduced** in a disposable web window in front (`TypingTrial --front`): 4 of 4 wrong. In rounds of 3 on a line full of one-letter words: 0 of 9 right as it was, 9 of 9 with the system's full stop for two spaces off in that window alone, 0 of 6 with 20 or 40 ms more between the two.
- **Now** a space goes with the letter before it, an event that begins with a space is never lengthened, and a one-letter word at the end of a streamed fragment waits for the next. Same line, one by one and a few letters at a time, whole and streamed: 20 of 20 in the web window, 16 of 16 in an AppKit text view, 2 of 2 in Brave (throwaway profile).
- **Why it was sent all the same.** The model was told, but shown only the first 300 letters of the field; in the second message the slip lay behind them. It is now shown the words around the first slip, as typed and as they read. Whether to correct it is still the model's decision.

Not tried in GG Coder itself, which is the owner's own app.

### OpenRouter only by choice — December 28, 2026

With an OpenRouter key saved, a missing ChatGPT login used to mean GPT-6.1 Terra through OpenRouter, without a word. An expired login showed its error once and was charged for from the next start on. `ModelRoute` now decides, and the paid way is a stored choice of its own.

| ChatGPT login | Agreed to pay | What happens |
|---|---|---|
| Yes | Either | The login is used, and an earlier yes is cleared |
| No | No | Skynoob stops, says why and opens the Model menu |
| No | Yes | OpenRouter, across restarts, until the next login or another choice |

The same holds for logging out, a Keychain that cannot be read, an added model that was removed or lost its key, and the older stored values `jev` and `clef-flash`. A session whose login goes away while it runs ends there. Switching on a decision model, or choosing an added model at openrouter.ai, asks as well.

Run through the app's own code in a throwaway copy with its own settings, a made-up key and OpenRouter's address replaced by a closed port: 15 of 15 cases, each a separate start. No real login was let expire and no paid request was made. Someone who has only ever used a key is asked once after updating. Other paid services the owner adds by address are not asked about.
