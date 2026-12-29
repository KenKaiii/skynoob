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

## Open-source Skydive alternatives

<table>
  <thead>
    <tr>
      <th align="left">Mac agent</th>
      <th>Skynoob<br><sub>Unreleased</sub></th>
      <th>Dardo<br><sub>0.5.8</sub></th>
      <th>Open Skydive<br><sub>0.1.5</sub></th>
      <th>Freefall<br><sub>0.4.0</sub></th>
    </tr>
  </thead>
  <tbody align="right">
    <tr>
      <th align="left">Tasks completed correctly</th>
      <td><strong>100%</strong></td><td>75%</td><td>87.5%</td><td><strong>100%</strong></td>
    </tr>
    <tr>
      <th align="left">Share of tasks won on speed</th>
      <td><strong>75%</strong></td><td>25%</td><td>0%</td><td>0%</td>
    </tr>
    <tr><th colspan="5" align="left">Median times · Tasks all four completed</th></tr>
    <tr>
      <td align="left">First action</td>
      <td><strong>0.963 s</strong></td><td>4.554 s</td><td>5.005 s</td><td>4.679 s</td>
    </tr>
    <tr>
      <td align="left">Correct result</td>
      <td><strong>1.880 s</strong></td><td>4.560 s</td><td>5.005 s</td><td>5.516 s</td>
    </tr>
    <tr>
      <td align="left">Time to result vs. Skynoob</td>
      <td><strong>1.00×</strong></td><td>2.43×</td><td>2.66×</td><td>2.93×</td>
    </tr>
    <tr><th colspan="5" align="left">Time to correct result · Fastest in bold</th></tr>
    <tr>
      <td align="left">Turn on email notifications</td>
      <td><strong>50 ms</strong></td><td>Missed</td><td>4.761 s</td><td>3.686 s</td>
    </tr>
    <tr>
      <td align="left">Choose a vegetarian meal</td>
      <td><strong>950 ms</strong></td><td>4.301 s</td><td>5.501 s</td><td>5.516 s</td>
    </tr>
    <tr>
      <td align="left">Fill in and save a form</td>
      <td><strong>1.880 s</strong></td><td>5.100 s</td><td>4.473 s</td><td>7.126 s</td>
    </tr>
    <tr>
      <td align="left">Add a green kettle to the cart</td>
      <td><strong>2.001 s</strong></td><td>4.560 s</td><td>4.174 s</td><td>6.757 s</td>
    </tr>
    <tr>
      <td align="left">Search for “climbing”</td>
      <td><strong>2.220 s</strong></td><td>Missed</td><td>6.015 s</td><td>8.650 s</td>
    </tr>
    <tr>
      <td align="left">Type a message</td>
      <td><strong>2.234 s</strong></td><td>5.320 s</td><td>6.751 s</td><td>4.304 s</td>
    </tr>
    <tr>
      <td align="left">Switch to the Deliveries tab</td>
      <td>102 ms</td><td><strong>93 ms</strong></td><td>5.005 s</td><td>4.036 s</td>
    </tr>
    <tr>
      <td align="left">Scroll down</td>
      <td>57 ms</td><td><strong>17 ms</strong></td><td>Missed</td><td>39 ms</td>
    </tr>
  </tbody>
</table>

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
