# <a name="stardive"></a>![Stardive](docs/images/horizon.jpg)

> [!NOTE]
> **This is a rewrite of [DanielOu1208/stardive](https://github.com/DanielOu1208/stardive) that runs for free on Google's Gemini models.** Stardive was created by **Daniel Ou**, and the on-phone runner is [iCTRL](https://github.com/OpenMinis/iCTRL) by **OpenMinis**. Both are Apache 2.0 (see [LICENSE](LICENSE) and [NOTICE](NOTICE)).
> This fork replaces the OpenRouter, Soniox and Cerebras parts with a free [Google AI Studio](https://aistudio.google.com/apikey) key and Apple Speech, keeps iCTRL, and builds both unsigned IPAs with a [GitHub Actions workflow](.github/workflows/build-ipas.yml). Get them from this fork's [Releases](../../releases), then sign them with your own Apple account.

<p align="center">
  <strong>Tell your iPhone what to do, and watch&nbsp;it&nbsp;happen.</strong>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache_2.0-blue?style=flat" alt="Apache 2.0 license"></a>
  <a href="#getting-started"><img src="https://img.shields.io/badge/iOS-27%2B-555?style=flat" alt="iOS 27 or newer"></a>
  <a href="#getting-started"><img src="https://img.shields.io/badge/status-experimental-555?style=flat" alt="Experimental"></a>
</p>

<p align="center">
  <a href="#download-ipas">Download IPAs</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#models">Models</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#privacy-and-safety">Privacy</a>
</p>

Stardive is a voice agent that runs on your iPhone. Tell it what you want to do and it taps, types and swipes across apps. The Dynamic Island shows what it heard and what it's doing.

<table>
  <tr>
    <td width="33%" align="center" valign="top">
      <a href="docs/images/calculator.mp4"><img src="docs/images/calculator.gif" width="100%" alt="Watch Stardive calculate five times five with sound"></a>
      <br><strong>Calculator</strong><br>
      Multiplies 5 by 5 and shows 25.
    </td>
    <td width="33%" align="center" valign="top">
      <a href="docs/images/translate.mp4"><img src="docs/images/translate.gif" width="100%" alt="Watch Stardive use Google Translate with sound"></a>
      <br><strong>Google Translate</strong><br>
      Translates “hello” into Japanese.
    </td>
    <td width="33%" align="center" valign="top">
      <a href="docs/images/chatgpt.mp4"><img src="docs/images/chatgpt.gif" width="100%" alt="Watch Stardive open ChatGPT and draft a question with sound"></a>
      <br><strong>ChatGPT</strong><br>
      Drafts a question about the fastest car sold in Canada.
    </td>
  </tr>
</table>

<p align="center">
  Select a clip for sound ·
  <a href="https://x.com/imnotchalk/status/2133065780858343562">Full demo on X (36s)</a>
</p>

## Features

- **Free to run.** Actions come from Gemini through a free Google AI Studio key, with no card on file. Voice is Apple Speech, on-device when your iPhone supports it. No OpenRouter account.
- **Talk or type.** Say what you want, or type it in the app.
- **Sees the screen.** Each step sends Gemini a screenshot and a numbered list of what's on screen. Gemini answers with function calls (tap, type, swipe, open an app, finish), so there's no fragile text format to parse.
- **Backup model.** When one model's free quota runs out, Stardive asks another free model with its own quota.
- **A countdown before anything risky.** Sending, posting, paying and deleting wait three seconds, with Cancel in the app and the Dynamic Island.
- **Interruptible.** Say "stop", or start a new request to replace the current one.
- **Dynamic Island.** What it heard, what it's doing, and a Stop button.

## Getting started

### Download IPAs

To skip compiling, download **both** files from this fork's [latest release](../../releases/latest):

- `Stardive.ipa` is the voice app.
- `iCTRLUITests-Runner.ipa` reads the screen and performs taps, typing and swipes. (`iCTRLUITests-Runner-SideStore.ipa` is the same runner with upstream's bundle ids, for SideStore.)

Verify the `SHA256SUMS`, then **sign both IPAs with your own Apple account**. The [installation guide](https://github.com/DanielOu1208/stardive/releases/latest/download/INSTALL.md) uses a Mac with Xcode 27 to prepare an iPhone running iOS 27 or later. Windows and Linux setup hasn't been verified.

### Build from source

To build and sign Stardive yourself, you need:

- **A Mac with Xcode 27,** signed in with your Apple ID under Xcode → Settings → Accounts.
- **An iPhone on iOS 27** with Developer Mode on (Settings → Privacy & Security → Developer Mode), connected by cable, unlocked and trusting the Mac. Open Xcode → Window → Devices and Simulators once so Xcode prepares it for development.
- **[XcodeGen](https://github.com/yonaskolb/XcodeGen) and `iproxy`:** `brew install xcodegen libusbmuxd`. The scripts use the Python 3 that comes with Xcode, with no extra packages.
- **A free [Google AI Studio key](https://aistudio.google.com/apikey).** Sign in with a Google account and tap **Create API key**. No card needed.

Then:

1. **Get the code.**

   ```sh
   git clone https://github.com/Thedomestabot/stardive.git
   cd stardive
   ```

2. **Install and start the runner,** the on-phone service that performs the touches. Find your connected iPhone's **UDID**. The default `Identifier` column shows a CoreDevice UUID that `iproxy` can't use.

   ```sh
   xcrun devicectl list devices --filter "connectionProperties.transportType == 'wired'" \
     --hide-default-columns --columns Name UDID
   ```

   Replace `<udid>` with your iPhone's UDID and `com.yourname` with your own bundle prefix. Keep using this terminal through step 4. The build finds your signing team in the keychain and downloads about 215 MB the first time.

   ```sh
   export STARDIVE_DEVICE='<udid>'
   cd vendor/iCTRL
   ICTRL_BUNDLE_PREFIX=com.yourname.stardive make ipa
   xcrun devicectl device install app --device "$STARDIVE_DEVICE" iCTRLUITests-Runner.ipa
   xcrun devicectl device process launch --device "$STARDIVE_DEVICE" com.yourname.stardive.ictrl.uitests.xctrunner
   cd ../..
   ```

   On the phone, allow its notifications, and Local Network if asked. If iOS says the developer is untrusted, trust it under Settings → General → VPN & Device Management and launch again.

3. **Connect your Mac to the runner.** Forward the runner port (8200) and the app port (8201) over USB, then pair. Long-press the "Authorization Request" notification on the phone and choose Allow if the fingerprint matches the one in your terminal.

   ```sh
   iproxy -s 127.0.0.1 -u "$STARDIVE_DEVICE" 8200:8200 8201:8201 &
   python3 vendor/iCTRL/Scripts/ictrl_rpc.py --host 127.0.0.1:8200 pair --name my-mac
   ```

   If pairing reports `Connection reset by peer`, check that the runner is running and that `STARDIVE_DEVICE` holds the UDID from step 2. Stop any old `iproxy` jobs on these ports before restarting the forward. Even before pairing, `curl --max-time 5 http://127.0.0.1:8200/whoami` should return a `device_id`.

4. **Sign and install the app.** In `Config/Local.xcconfig`, set `STARDIVE_BUNDLE_PREFIX` to your prefix and `DEVELOPMENT_TEAM` to the team the runner build found.

   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   grep DEVELOPMENT_TEAM vendor/iCTRL/Config/Local.xcconfig    # your team
   tools/run_on_phone.sh
   ```

5. **Add your Gemini key on the iPhone.** Open Stardive, tap the Settings gear, then **Google AI Studio key**. Paste your key and tap **Save and test**. The key stays in this iPhone's Keychain.

6. **Talk.** Choose your [model](#models), close Settings and tap **Talk**. Allow microphone access and approve the app's own pairing request from the runner, then leave the app and speak.

The runner stops when the phone restarts; start it again with the `launch` command from step 2. If the Dynamic Island stays empty, turn on Live Activities under Settings → Apps → Stardive.

## Models

All of these are on Google AI Studio's free tier. Pick one in Settings; Stardive remembers it.

| Model | Good for |
|---|---|
| **Gemini 3.8 Flash** (default) | Most tasks. The smartest free model. |
| **Gemini 3.6 Flash** | A backup with its own quota. |
| **Gemini 3.5 Flash-Lite** | The fastest, for simple taps. |

With **Use a backup model** on (the default), a request that hits the free quota is asked again with Flash-Lite, or with 3.8 Flash if Flash-Lite is your main model. **Thinking** trades speed for care: Low is the default.

The free tier has per-minute and per-day request limits, shown in [AI Studio](https://aistudio.google.com/rate-limit). Each step of a task is one request, so a long task uses several. If you add billing to your Google project, the same key keeps working on the paid tier.

## How it works

Apple Speech turns your voice into a request. The agent reads the screen through the runner (a screenshot and a numbered list of what's on it) and sends both to Gemini with a set of functions: `tap_element`, `tap_point`, `type_text`, `swipe`, `open_app`, `go_home`, `wait` and `finish`. Stardive performs the calls, looks again, and repeats until Gemini calls `finish` or 25 steps pass. The prompt and functions live in [`Prompt.swift`](Core/PhoneAgent/Sources/PhoneAgent/Prompt.swift).

| Folder | What's in it |
|---|---|
| [`App/`](App), [`Widgets/`](Widgets) | The iPhone app and its Live Activity |
| [`Core/PhoneAgent/`](Core/PhoneAgent) | The Gemini client, the prompt and functions, and the agent loop |
| [`Core/RunnerClient/`](Core/RunnerClient) | The encrypted connection to the runner |
| [`vendor/iCTRL/`](vendor/iCTRL) | The on-phone runner, by OpenMinis |

The agent's tests run anywhere Swift does, Linux included, without a phone: `cd Core/PhoneAgent && swift test`.

## Privacy and safety

- **A model decides the taps.** It can do anything you can do by touching the phone, it makes mistakes, and text on screen can mislead it. The countdown is a check on control names, not a guarantee. Don't leave it unattended.
- **What leaves the phone:** Google's Gemini API receives your request, screenshots and on-screen text. **On the free tier, Google may use that data to improve its products**, so don't run Stardive on screens you wouldn't share. Apple receives your audio only when on-device recognition isn't available. There is no Stardive server.
- **The runner** gives full control of the phone to whoever holds a paired key. Approve only the pairing requests you started.

## Known limits

- The runner is started from a Mac, and iOS shows an "Automation Running" banner and dims the screen while it's active.
- Everything it hears is an instruction, so people talking nearby will interrupt it.
- No sound cues yet, and a locked phone isn't handled.
- The free tier's rate limits can pause a long task; wait a minute or switch models.
- Claude and Gemini consumer subscriptions (Claude Pro/Max, Google AI Pro) can't power third-party apps like this one, which is why Stardive uses an AI Studio API key.

## License

Stardive's source code uses the [Apache License 2.0](LICENSE). Stardive was created by Daniel Ou; this fork's Gemini rewrite is by Vic (Thedomestabot). Touch input and screen reading on the phone are provided by [iCTRL](https://github.com/OpenMinis/iCTRL) by OpenMinis, also Apache 2.0, included in `vendor/iCTRL` with one method added for fast grouped taps; see [`vendor/VENDORED.md`](vendor/VENDORED.md). Stardive isn't affiliated with or endorsed by OpenAI.
