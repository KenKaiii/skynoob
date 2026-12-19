# Skynoob

Say or type what you want done on your Mac and it does it, in any app. Swift/AppKit, Apple silicon, macOS 27+, Xcode with the macOS 27 SDK and installed on-device speech assets for the current locale.

**How it works:** on-device speech is read as it is spoken → the model is asked early, with a fresh screenshot, while you are still talking → steps that are already certain run at once through the agent's own cursor → it is asked again as words arrive and when you finish, until it says it is done. A plan made from earlier words is used only if those words still stand and nothing has been done since its screenshot; otherwise it is dropped and remade. No code between the model and the input refuses or filters an action. The model writes one short command per line (`click 812,440 Search box`, `hover …`, `drag …`, `type …`, `key …`, `open …`, `app …`, `done`) and each line runs the moment it is complete, while the rest is still being written. The commands are general: none of them, and nothing in the instructions, is tied to a site, an app or a control.

## Run

```sh
bash build.sh
open Skynoob.app
```

The default signing identity is `Apple Development`. Override `SIGN_IDENTITY` for another local identity. Keep the bundle ID, path and identity stable across builds so the permission grants and the saved key keep working. Quit the old instance before rebuilding.

- **Use.** Click the mic to listen, drag to move it, right-click for options. **Type a request…** does the same without the microphone. Work starts on the first clear words; more speech while it is working adds to the same request. Escape, or "stop" or "cancel" said on its own, halts at once; "wait" pauses. Clicking or typing in the app the agent is working in takes over and it lets go; using the Mac elsewhere never interrupts it. Before something that cannot be undone and reaches other people, spends money or destroys data, the model asks one yes-or-no question and waits; that is the model's call, not a keyword list. You can talk over a spoken reply: your words stop it and become the next request. The microphone runs through the system's voice processing, so whatever the Mac itself is playing (music, a video, the agent's own voice) is cancelled out of what it hears. Voices that do not come from the Mac, such as a TV or other people, are still heard; right-click → **Microphone mode…** opens the system picker where Voice Isolation reduces them.
- **Models.** Default: GPT-6.1 Terra through the ChatGPT sign-in that GG Coder keeps in `~/.gg/auth.json` (read only; GG Coder's own code renews it). Optional: Jev 1.16 through OpenRouter races GPT on every look and wins when a click or scroll is enough; it is faster and has clicked the wrong neighbouring button in every check so far. The OpenRouter key is kept in the login Keychain. While you talk up to four questions overlap, roughly two a second, so a spoken request uses several times more model calls than a typed one.
- **What leaves the Mac.** Each step sends the request, the step history and a screenshot of the active display to the chosen model service. Audio stays local. Nothing on screen is filtered or withheld, and nothing asks before sending, deleting, paying or signing in.
- **Input.** The agent has its own cursor (the teal arrow). Clicks, drags, scrolls and keys are posted straight to the app under the point with `CGEvent.postToPid`, window-addressed through the private `CGEventSetWindowLocation` symbol and two undocumented event fields; menus, the Dock and other system chrome get an accessibility press. The hardware cursor is never moved and no window is brought forward. If a point cannot be reached this way the step fails and the model is told; there is no fallback to the real cursor. System-wide shortcuts (Spotlight, the app switcher) do not go through this path. The private symbol can break in a macOS update.
- **Permissions.** Screen Recording (right-click the mic → **Enable Screen Recording…**), Device Control (Accessibility) to send input and catch Escape, and Microphone when first listening. `--diagnostics` prints grant states without requesting anything.
- **Checks without a microphone.** `open -W -n Skynoob.app --stdout out.log --args --say "open Notes"` runs one typed request through the real path and quits. `--do '{"actions":[{"do":"click","x":400,"y":300}]}'` replays fixed actions (screen points) with no model. `--speak "…"` feeds the words one by one at talking speed and then marks them final, to check acting while talking without a microphone. `--stats` prints median, 90th percentile and worst timings of recorded runs, live speech apart from simulated and typed; only numbers are stored, in `~/Library/Application Support/Skynoob/runs.jsonl`. `--hear` prints only what the recogniser hears (no model, no actions); add `--raw-mic` to compare against the microphone without voice processing.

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
