<p align="center">
  <img src="docs/art/icon.png" width="104" alt="Skynoob app icon">
</p>

<h1 align="center">Skynoob</h1>

<p align="center">
  <strong>An open-source agent that works your Mac for you.</strong><br>
  Say or type what you need. Skynoob clicks, types and scrolls in your apps with its own cursor.
</p>

<p align="center">
  <a href="#get-started"><img src="docs/art/welcome.webp" width="660" alt="Skynoob welcome screen: Say it. Your Mac does it. Get started."></a>
</p>

<p align="center">
  <a href="https://github.com/KenKaiii/skynoob/releases/latest/download/Skynoob.dmg"><img src="https://img.shields.io/badge/Download_for_Mac-FFD152?style=for-the-badge&amp;logo=apple&amp;logoColor=211304" alt="Download for Mac"></a>
  <a href="https://github.com/KenKaiii/skynoob/stargazers"><img src="https://img.shields.io/badge/Star_on_GitHub-24292F?style=for-the-badge&amp;logo=github&amp;logoColor=white" alt="Star Skynoob on GitHub"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-blue.svg?style=for-the-badge" alt="AGPL-3.0 license"></a><br>
  <a href="https://youtube.com/@kenkaidoesai"><img src="https://img.shields.io/badge/YouTube-FF0000?style=for-the-badge&amp;logo=youtube&amp;logoColor=white" alt="Ken Kai on YouTube"></a>
  <a href="https://www.skool.com/kenkai"><img src="https://img.shields.io/badge/Skool-Raid%2B-FFD152?style=for-the-badge" alt="Join Raid+ on Skool"></a>
  <a href="https://www.kenkais.com"><img src="https://img.shields.io/badge/Website-kenkais.com-FFD152?style=for-the-badge" alt="kenkais.com"></a>
</p>

## Why Skynoob?

- **Spend less.** Use your existing ChatGPT plan, choose a low-cost model on OpenRouter or run a vision model locally.
- **No Skynoob subscription or usage cap.** Your model provider’s rates and limits still apply.
- **No ChatGPT app required.** Even if you sign in with ChatGPT, you can close the desktop app.
- **Make it yours.** Save a workflow as a skill, connect your own tools or change the Swift code.

## What it can do

- **Start while you’re still talking.** It begins with the steps you’ve already said and changes course when you do.
- **Show you where.** Ask “Where do I turn on dark mode?” and it can circle or label the spot on your screen.
- **Read the long stuff.** Ask it to go through a feed, thread or chat and tell you what matters.
- **Pick up where it left off.** Unfinished tasks wait under **Sessions**, ready to resume.

## Speed and reliability

| Skynoob scrolling (unreleased) | Median time to first input | Median time to result | Median time to report completion |
| --- | ---: | ---: | ---: |
| Cold start · latest build | **60 ms** | **61 ms** | **115 ms** |
| Cold start · previous build | 178 ms | 178 ms | 226 ms |
| Warm · latest build | 32 ms | 32 ms | 98.5 ms |
| Warm · previous build | **25.5 ms** | **25.5 ms** | **93 ms** |
| Warm · before optimization | 50 ms | 50.5 ms | 101.5 ms |

| Four-app comparison · tasks all apps completed | Median time to first input | Median time to result |
| --- | ---: | ---: |
| Skynoob (earlier unreleased build) | **0.963 s** | **1.880 s** |
| Dardo 0.5.8 | 4.554 s | 4.560 s |
| Open Skydive 0.1.5 | 5.005 s | 5.005 s |
| Freefall 0.4.0 | 4.679 s | 5.516 s |

| Time to result by task (ms) | Skynoob (earlier build) | Dardo | Open Skydive | Freefall |
| --- | ---: | ---: | ---: | ---: |
| Scroll down | 57 | **17** | — | 39 |
| Click the Deliveries tab | 102 | **93** | 5,005 | 4,036 |
| Turn on email notifications | **50** | — | 4,761 | 3,686 |
| Type a message | **2,234** | 5,320 | 6,751 | 4,304 |
| Add the green kettle to the cart | **2,001** | 4,560 | 4,174 | 6,757 |
| Search for “climbing” | **2,220** | — | 6,015 | 8,650 |
| Choose the vegetarian meal | **950** | 4,301 | 5,501 | 5,516 |
| Fill in a name, choose Friday and save | **1,880** | 5,100 | 4,473 | 7,126 |

## See it in action

**“How much is the burgundy iPhone 18 Pro Max with 512 GB?”**

<p align="center">
  <img src="docs/art/iphone.gif" width="760" alt="Skynoob’s gold cursor selects Pro Max, scrolls to Burgundy, then picks 512 GB. The Apple Store shows $1,499.">
</p>

**“Draw three hearts in Song Maker, then play them.”**

<p align="center">
  <img src="docs/art/song-maker.gif" width="760" alt="Skynoob clicks notes into three rainbow hearts in Chrome Music Lab, then presses Play. The playhead sweeps across the notes."><br>
  <sub>Skynoob action replays in real apps, zoomed in and edited for time.</sub>
</p>

## Get started

**Apple silicon · macOS 27 or later**

**[Download Skynoob.dmg](https://github.com/KenKaiii/skynoob/releases/latest/download/Skynoob.dmg)**, open it and drag Skynoob onto Applications. You can also [build it from source](#build-from-source).

1. Open Skynoob and press **Allow** for **Device Control** and **Screen Recording**, then drag the Skynoob icon onto the list that opens. **Microphone** is optional: you can type instead.
2. Sign in with **ChatGPT** or enter your **OpenRouter** key. OpenRouter charges your credit for each request. If your ChatGPT login ends, Skynoob stops instead of switching to OpenRouter.
3. Hover over the orb. Click the **mic** to speak or type a request and press **Return**. Press **Esc** to stop.

Press **Control-Shift-Space** in any app to start or stop listening. Under **Settings** you can change that shortcut, open Skynoob at login, write custom instructions, save recordings of its tasks and let it hear what your Mac plays, so you can ask about a video or a call. On a call, ask the others first.

With a ChatGPT login, **Settings → Fast ChatGPT replies** is on: actions start about 0.3 seconds sooner and use [2.5 times as much](https://developers.openai.com/codex/pricing) of your plan. Turn it off to save your allowance.

**Skynoob can make mistakes.** Watch it when it buys, sends or deletes something, and on pages you don’t trust: words on a page can try to steer it. **Esc** stops it.

Your audio stays on your Mac. Your request, screenshots and relevant chat history go to the models you choose. [Privacy details](PRIVACY.md)

> **Building your own AI app?** [Join me in Raid+](https://www.skool.com/kenkai) or [watch on YouTube](https://youtube.com/@kenkaidoesai). Want it built for you? [Work with me](https://work.kenkais.com/).

⭐ If Skynoob saves you time, **[star the repo](https://github.com/KenKaiii/skynoob/stargazers)** so others can find it.

## Build from source

Install [Xcode](https://developer.apple.com/xcode/) with the macOS 27 SDK. In **Xcode → Settings → Accounts**, add an **Apple Development** certificate under **Manage Certificates**. Then paste this into Terminal:

```sh
git clone https://github.com/KenKaiii/skynoob.git
cd skynoob
bash build.sh
open Skynoob.app
```

If you don’t see setup yet, right-click the orb and choose **Model → Add a model…**.

Your build is called **Skynoob Dev**. It has its own permissions, login and sessions, apart from a downloaded Skynoob.

Run `swift test` to check your changes. Quit Skynoob before rebuilding.

[Engineering notes and benchmarks](docs/engineering-notes.md) · [AGPL-3.0 license](LICENSE) · [libwebp license](Licenses/libwebp.txt) · © 2026 KenKaiii

Skynoob is an independent project. It is not affiliated with or endorsed by OpenAI, OpenRouter or Apple.
