# Privacy

Last updated: 21 December 2026. This page describes Skynoob 1.0.0 and later, and is written from what the code does.

Skynoob runs on your Mac. Its publisher (KenKaiii on GitHub) runs no server for it. There is no account, no analytics, no advertising and no crash reporting, and nothing you do in Skynoob is sent to the publisher.

Skynoob does send things to services **you** choose, because that is how it works. Read this part before you use it.

## What leaves your Mac

**To the model service you connect.** To carry out a request, Skynoob sends that service:

- the words of your request, typed or as recognised from your speech;
- **a picture of your screen**, taken fresh at each step. Whatever is visible at that moment is in the picture, including other people's messages, documents, and anything else on screen;
- text Skynoob reads from the screen when you ask it to go through a page, feed or thread;
- earlier parts of the same session that the request needs, notes the model kept, and preferences you asked it to remember.

The service is the one you pick: OpenAI through a ChatGPT login, OpenRouter with your own key, or any model you add under **Model → Add a model…** at the address you enter. A model on your own Mac (an address on `localhost`) keeps all of this on the Mac. With an OpenRouter decision model, that model gets the current request, screenshot, controls, front app, speech and input state, and current-task action receipts. It is asked twice at each step: once with the screenshot, and once with the same words and controls and no screenshot. Both models can see which window, site or tab preceded a recent step, plus a clicked control’s label when identifiable and its approximate position. This step-by-step view history stays out of the saved session. The picker does not get the skill or server catalogue, raw MCP replies, earlier requests, saved preferences or notes as separate context. These can still be visible on screen or in your request. Decision models can select controls and addresses from the current request, and indicate whether the next look needs a direct screen action or the main model for reasoning, writing or verification. This hint is not saved to your session. The main model gets the full context when it is called, including if it starts while a pick is pending. Confirmation replies and follow-ups that need a private tool result go directly to the main model. The model that chose a history shortcut gets the next look first. Once you have finished a request, the main model is asked at the same moment as the decision model on every look, so it receives that screenshot and the full context even when the decision model's answer is the one used; a reply that is not needed is cancelled. While you are still talking, while a plan it wrote a moment earlier is still in use, and with `--tune together=0`, it starts only after a short head start or when the decision model hands over. On a user update or a check after the decision model acts, the main model can start after a 650 ms head start if the decision is still pending. The old comparison mode (`--tune adaptive=0`) sends both models recent context, preferences and the skill and server list unless `lean=1` is also set. In the optional picker-first experiment (`--tune pickerfirst=1`), the main model is not started speculatively. If you switch main models, the session's context goes to the new service.

What a service does with what it receives, how long it keeps it and whether it uses it to improve its models is set by its own terms and your settings with it, not by Skynoob: [OpenAI](https://openai.com/policies/privacy-policy), [OpenRouter](https://openrouter.ai/privacy). OpenRouter passes requests on to the company that runs the model.

**To MCP servers you add.** A tool's arguments go to the server that offers the tool, and its results can reach your model. Skynoob contacts only the servers you add under **Tools → MCP servers**.

**To GitHub, to look for updates.** A downloaded copy asks `api.github.com` once a day for the newest release of Skynoob, and downloads it from `github.com` when there is one. GitHub sees your IP address and that the request came from Skynoob, as it does for any download; the request carries no identifier and nothing about you or your use ([GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement)). **Settings → Automatic updates** turns the daily check off; **Check for Updates…** then asks only when you choose it. A copy built from source never asks.

**To your browser, when you press a button that opens a page**, such as the ChatGPT login or a service's billing page.

Nothing else is sent anywhere.

## What stays on your Mac

- **Copied images.** Copying a screen region puts the selected image on the Mac clipboard, not in saved sessions. Clipboard sharing and history follow your system settings.
- **Your voice.** Speech is turned into words on the Mac by the system's on-device speech recognition. Skynoob does not record, keep or send audio.
- **Saved sessions.** Requests, replies, notes, text read from the screen and receipts of what was done are kept so you can return to a session. They are encrypted in `~/Library/Application Support/Skynoob/Memory/` with a key in your login Keychain. No screenshots and no audio are stored. Saved sessions are kept until you remove them. A **Temporary session** (under **Sessions**) saves nothing on the Mac; the model service still receives each request.
- **Logins and keys.** A ChatGPT login and any API keys are kept in your login Keychain.
- **Settings and lists**: your added models and servers, skills, and a log of timings (`runs.jsonl`: for each request the time it began, which build ran it, and for every look, model answer and action its timing, how many bytes each request to a model was, a fixed label for why it happened (when a decision model hands a step over, also which kind of answer it was not sure of, such as "distance") and the kind of command; no request text, nothing typed and no pictures) and a tally of how often your two models agreed (`trust.json`: for each decision model, a list of yes and no for whether the main model's first command was the step the decision model had named, grouped by how sure the decision model said it was; nothing else), in the app's preferences and under `~/Library/Application Support/Skynoob/`.

While you are still talking, paired models use fixed head starts by default. With experimental dynamic timing enabled, Skynoob also keeps each model’s recent response speeds and whether it handed off or lost a race in memory only. These samples contain no requests or pictures, stop influencing timing after ten minutes and disappear when the app quits. Learning does not send test requests.

## The permissions it asks for

- **Microphone**: to hear a request while listening is on.
- **Screen Recording**: to take the picture of the screen described above. System audio is not captured.
- **Accessibility**: to click, type and scroll for you, and to notice Escape, which stops it.

You can take any of them back in System Settings → Privacy & Security.

## Your choices

- Press Escape, or say “stop”, to halt a request.
- **Model → Log out of ChatGPT** removes that login from the Mac.
- To erase what Skynoob keeps, quit it, delete `~/Library/Application Support/Skynoob/` and run `defaults delete local.skynoob.mac`; its Keychain items are listed under `local.skynoob.mac` in Keychain Access.
- To see, export or delete what a model service holds, use that service's own tools: the publisher of Skynoob never receives it and cannot do that for you.

## Children

Skynoob is not made for children. The model services have age rules of their own.

## Questions and changes

Ask on the project's [Issues page](https://github.com/KenKaiii/skynoob/issues); it is public, so leave personal details out. This page changes when the app changes what it sends or keeps, and the file's history in the repository shows every change.
