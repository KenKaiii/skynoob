# Privacy

Last updated: 30 December 2026. This page describes Skynoob 1.0.0 and later, and is written from what the code does.

Skynoob runs on your Mac. Its publisher (KenKaiii on GitHub) runs no server for it. There is no account, no analytics, no advertising and no crash reporting, and nothing you do in Skynoob is sent to the publisher.

Skynoob does send things to services **you** choose, because that is how it works. Read this part before you use it.

## What leaves your Mac

**To the model service you connect.** To carry out a request, Skynoob sends that service:

- the words of your request, typed or as recognised from your speech;
- **a picture of your screen**, taken fresh at each step and again every few words while you talk. Whatever is visible at that moment is in the picture, including other people's messages, documents, and anything else on screen;
- the names, kinds, states and positions of the buttons, fields, links and other controls in the windows on that picture, with the window’s title or the site’s address (its host name only);
- with more than one display, the app names and window titles on the displays that are not in the picture;
- if you turn on **Settings → Requests → Hear what this Mac plays** (it is off to begin with), the words spoken in whatever the Mac is playing, such as a video or the other people in a call: up to about 6,000 characters from the last ten minutes, with every request. The sound itself is never sent;
- your custom instructions, if you wrote any under **Settings → Requests → Custom instructions…**, with every request;
- text Skynoob reads from the screen when you ask it to go through a page, feed or thread;
- in a request that takes more than one step, some of the text from screens it has already left, so it does not have to go back to them: up to about 600 characters from each of the last twelve. Your Mac reads it from a sharper picture of the window being worked in, and that picture is not sent. The text goes to the main model only, is kept in memory for that one request and is never saved;
- what a field reads where Skynoob has just typed, when that differs from what it typed, such as after autocorrect. Password fields are never read back;
- earlier parts of the same session that the request needs, including a line for each thing the last few longer jobs did (what was clicked, not what was typed or read), notes the model kept, and preferences you asked it to remember.

The service is the one you pick: OpenAI when you log in to use your plan, OpenRouter with your own key, or any model you add under **Model → Main model → Add a model…** at the address you enter. A model on your own Mac (an address on `localhost`) keeps all of this on the Mac. With an OpenRouter decision model, that model gets the current request, screenshot, controls, front app, speech and input state, and current-task action receipts. It is asked twice at each step: once with the screenshot, and once with the same words and controls and no screenshot. Both models can see which window, site or tab preceded a recent step, plus a clicked control’s label when identifiable and its approximate position. This step-by-step view history stays out of the saved session. The picker does not get the skill or server catalogue, raw MCP replies, earlier requests, saved preferences or notes as separate context. These can still be visible on screen or in your request. Decision models can select controls and addresses from the current request, and indicate whether the next look needs a direct screen action or the main model for reasoning, writing or verification. This hint is not saved to your session. The main model gets the full context when it is called, including if it starts while a pick is pending. Confirmation replies and follow-ups that need a private tool result go directly to the main model. The model that chose a history shortcut gets the next look first. Once you have finished a request, the main model is asked at the same moment as the decision model on every look, so it receives that screenshot and the full context even when the decision model's answer is the one used; a reply that is not needed is cancelled. While you are still talking, while a plan it wrote a moment earlier is still in use, and with `--tune together=0`, it starts only after a short head start or when the decision model hands over. On a user update or a check after the decision model acts, the main model can start after a 650 ms head start if the decision is still pending. The old comparison mode (`--tune adaptive=0`) sends both models recent context, preferences and the skill and server list unless `lean=1` is also set. In the optional picker-first experiment (`--tune pickerfirst=1`), the main model is not started speculatively. If you switch main models, the session's context goes to the new service.

What a service does with what it receives, how long it keeps it and whether it uses it to improve its models is set by its own terms and your settings with it, not by Skynoob: [OpenAI](https://openai.com/policies/privacy-policy), [OpenRouter](https://openrouter.ai/privacy). OpenRouter passes requests on to the company that runs the model.

**To MCP servers you add.** A tool's arguments go to the server that offers the tool, and its results can reach your model. Skynoob contacts only the servers you add under **Tools → MCP servers**.

**To GitHub, to look for updates.** A downloaded copy asks `api.github.com` once a day for the newest release of Skynoob, and downloads it from `github.com` when there is one. GitHub sees your IP address and that the request came from Skynoob, as it does for any download; the request carries no identifier and nothing about you or your use ([GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)). **Settings → Updates → Automatic updates** turns the daily check off; **Check for updates** then asks only when you choose it. A copy built from source never asks.

**When you open Model.** Skynoob fetches the public OpenRouter model catalog and OSWorld 2 results from XLang. These lookups send no keys, requests or screenshots.

**To OpenRouter, when you enter a key.** Skynoob asks OpenRouter once whether the key works before it is saved. Only the key is sent.

**To Apple, if your Mac has no on-device speech for your language yet.** Skynoob listens in your Mac’s language, or in the one you pick in the setup or under **Voice → Dictation…**. macOS downloads it from Apple once, when the setup is allowed the microphone, you pick another language there, or you first start listening. Some languages come with English speech too, which listens for the word “stop”. Skynoob adds nothing about you to that download, and your voice is not part of it.

**To your browser, when you press a button that opens a page**, such as the login page for your plan, OpenRouter's key page or a service's billing page. **Help & feedback → Report a problem** opens a new report on GitHub with the versions of Skynoob and macOS filled in; nothing is posted until you post it, and reports are public.

Nothing else is sent anywhere.

## What stays on your Mac

- **Requests done on your Mac.** A plain scroll, a button you name, everyday commands such as a new tab or undo, and opening an app by its name are carried out on the Mac when it is certain what you mean. Nothing about them goes to a model then. To do it, Skynoob reads the names of the controls in the window and of the commands in the app's menus; the menu names are not kept or sent. Like any request it is part of the session, and a later request may send it along.
- **Copied images.** Copying a screen region puts the selected image on the Mac clipboard, not in saved sessions. Clipboard sharing and history follow your system settings.
- **Your voice.** Speech is turned into words on the Mac by the system's on-device speech recognition. To hear names the way they are written, it is given the names of buttons, links, windows and apps on your screen while you speak; they stay in memory on the Mac and are gone when Skynoob quits. Clearing the list under **Voice → Dictation…** turns this off. Skynoob does not record, keep or send audio. With microphone permission, it can prepare echo cancellation at launch without starting the mic. When you stop listening, it stops the mic and removes the audio tap. **Voice → Share mic with recorder** turns off echo cancellation until you switch it off or quit. Sound from your speakers can then reach the microphone and be sent as part of a recognised request. Use headphones to avoid this.
- **What the Mac plays**, only while **Settings → Requests → Hear what this Mac plays** is on and Skynoob is running a session. The sound is turned into words on the Mac by the same on-device recognition. The sound is not kept. The words stay in memory for ten minutes, are gone when the session stops, and are not saved, except for what a reply or note repeats of them. Skynoob’s own sounds are left out. Other people in a call are not told: in many places you need their agreement first, so ask them. Skynoob reminds you when you turn this on.
- **Saved sessions.** Requests, replies, notes, text read from the screen and receipts of what was done are kept so you can return to a session. They are encrypted in `~/Library/Application Support/Skynoob/Memory/` with a key in your login Keychain. No screenshots and no audio are stored. Saved sessions are kept until you remove them. A **Temporary session** (under **Sessions**) saves none of this on the Mac, only the timings described below; the model service still receives each request.
- **Custom instructions** are kept in the app’s preferences until you clear them.
- **Task recordings**, off unless you turn on **Settings → Requests → Save task recordings**. While a request is carried out, the display you are using is filmed, without sound, into `Movies/Skynoob`. Whatever is on that display is in the film. The files are not encrypted, are never sent anywhere and stay until you delete them.
- **Logins and keys.** Your plan login and any API keys are kept in your login Keychain. A small registration file holds a random number for this Mac, the number the service gave this copy of Skynoob and the number of your account there. None of them can be used to log in.
- **Settings and lists**: your added models and servers, skills, and a log of timings (`runs.jsonl`: for each request the time it began, which build ran it, and for every look, model answer and action its timing, how many bytes each request to a model was, a fixed label for why it happened (when a decision model hands a step over, also which kind of answer it was not sure of, such as "distance", and a yes when a step it took from the list of controls was left to the picture because the app named something else at that control's place) and the kind of command; after a click, whether anything on the screen had changed by the next look; when an action failed, a short reason in Skynoob's own words, with names, addresses and other quoted text left out; no request text, nothing typed and no pictures) and a tally of how often your two models agreed (`trust.json`: for each decision model, a list of yes and no for whether the main model's first command was the step the decision model had named, grouped by how sure the decision model said it was; nothing else), in the app's preferences and under `~/Library/Application Support/Skynoob/`.

While you are still talking, paired models use fixed head starts by default. With experimental dynamic timing enabled, Skynoob also keeps each model’s recent response speeds and whether it handed off or lost a race in memory only. These samples contain no requests or pictures, stop influencing timing after ten minutes and disappear when the app quits. Learning does not send test requests.

## The permissions it asks for

- **Microphone**: to hear a request while listening is on.
- **Screen Recording**: to take the picture of the screen described above, and to film requests if you turn that on. The setup also looks at the screen once and throws the picture away, so that macOS asks its second question there. It also covers hearing what the Mac plays, which happens only if you turn that on.
- **Device Control** (called Accessibility before macOS 27): to click, type and scroll for you, and to notice Escape, which stops it.

You can take any of them back in System Settings → Privacy & Security.

## Your choices

- Press Escape, or say “stop”, to halt a request.
- **Model → Account → Log out** removes that login from the Mac.
- Task recordings are ordinary files: delete them from `Movies/Skynoob`.
- To erase the rest of what Skynoob keeps, quit it, delete `~/Library/Application Support/Skynoob/` and run `defaults delete local.skynoob.mac`; its Keychain items are listed under `local.skynoob.mac` in Keychain Access. A copy you built yourself uses `Skynoob Dev` and `local.skynoob.dev` instead.
- To see, export or delete what a model service holds, use that service's own tools: the publisher of Skynoob never receives it and cannot do that for you.

## Children

Skynoob is not made for children. The model services have age rules of their own.

## Questions and changes

Ask on the project's [Issues page](https://github.com/KenKaiii/skynoob/issues); it is public, so leave personal details out. This page changes when the app changes what it sends or keeps, and the file's history in the repository shows every change.
