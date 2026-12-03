# Yunkai · Local-First Phone AI Agent

<p align="center">
  <img alt="license" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="android" src="https://img.shields.io/badge/Android-11%2B-3DDC84?logo=android&logoColor=white">
  <img alt="harmonyos" src="https://img.shields.io/badge/HarmonyOS%20NEXT-API%2026-000000">
  <img alt="kotlin" src="https://img.shields.io/badge/Kotlin-Compose-7F52FF?logo=kotlin&logoColor=white">
  <img alt="arkts" src="https://img.shields.io/badge/ArkTS-DevEco-0EA5E9">
</p>

<p align="center">
  <a href="README.md">简体中文</a> &nbsp;|&nbsp; English
</p>

**Yunkai is a phone AI assistant that reads your screen, acts inside apps under your approval rules, remembers your preferences, and keeps your API keys and memories on your device.**

Unlike cloud-hosted chat apps, Yunkai has no intermediary proxy server. Document parsing runs on-device and your credentials (encrypted on Android via `AndroidKeyStore`), chat history, and personal memory stay stored on your phone, while Q&A prompts, relevant context, and summaries connect straight to the model endpoint you configure.

---

## Demo

![Yunkai demo](docs/screenshots/demo.gif)

Watch the full 52-second narrated walkthrough covering screen reading, three-tier plan cards, sensitive pauses, and local privacy: [Open 720p MP4 preview](docs/screenshots/demo-preview.mp4)

## What can Yunkai do for you

| Everyday scenario | What Yunkai does |
|---|---|
| Ask something without leaving your current app | Tap the floating ball to open a half-screen panel and ask about what is on screen (Android) |
| "Open settings and change this option for me" | Shows a live step plan card and executes under your chosen approval tier, pausing on gated steps (Android) |
| Stop repeating personal context | Stores preferences and key facts locally and surfaces relevant memories in new chats |
| Read long files on your phone | Parse `docx`, `xlsx`, `txt`, or images locally (plus text-based `PDF` on Android) and ask questions right away |
| Learn or think in a visual way | Import custom `@skill` playbooks or try the built-in `@eli5` interactive HTML explainer canvas |

## Screenshots

<table>
  <tr>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_chat.png" width="200" alt="Android main chat and floating ball"><br>
      <sub><b>Android main chat</b><br>Dark glass UI and floating ball</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_screen_sense.png" width="200" alt="Android screen perception and virtual display"><br>
      <sub><b>Android screen sense</b><br>Accessibility, clipboard guard, and virtual display</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/android_blacklist.png" width="200" alt="Android privacy blacklist manager"><br>
      <sub><b>Android privacy blacklist</b><br>Blocked apps and visual learning set</sub>
    </td>
    <td align="center" width="25%">
      <img src="docs/screenshots/harmony_dark.png" width="200" alt="HarmonyOS Yishu privacy and settings"><br>
      <sub><b>HarmonyOS Yishu &amp; settings</b><br>Three-tier memory privacy and themes</sub>
    </td>
  </tr>
</table>

## Safety and privacy, without the guesswork

Yunkai is designed to stay out of your way during normal tasks while stopping immediately on sensitive or uncertain states:

1. **See clearly before tapping**: Reads the accessibility tree first, then combines offline text recognition and visual grounding when controls lack labels. After every step, Yunkai checks if the screen responded without errors and aborts stale coordinates on no-op actions, unexpected cross-app overlays, or `FLAG_SECURE` protected screens.
2. **Live plan cards with three comfort levels**: Multi-step screen actions show a step plan card and execute under your chosen tier, pausing only on gated steps. **AI 自审 (`SMART`, default)** pauses on flagged risks, sensitive text, blacklisted apps, occlusion, or unreadable screens; **事事过问 (`STRICT`)** also confirms every text input; **完全访问 (`FULL_AUTO`)** skips confirmation prompts while still halting on `FLAG_SECURE`, blacklisted apps, or verification failures.
3. **Instant halt on sensitive screens and crash-safe recovery**: Payment screens, verification codes, password fields, or sensitive text to be entered trigger an immediate pause (except in `FULL_AUTO`). Built-in common banking and payment apps are blocked from screen reading and capture out of the box (customizable). If a run crashes or is interrupted mid-gesture, an on-device operation journal locks the state until you inspect your phone screen, preventing blind duplicate taps.
4. **Keys and memory stay on your device**: Android encrypts model and search API keys with `AndroidKeyStore`. Yishu memory and stored chat body messages pass through local search and three privacy modes (**strict** blocks and redacts pattern-matched secrets, ID numbers, and Luhn-checked bank cards before storage; **standard** allows secrets while blocking IDs and bank cards; **free** skips filtering). Conversations, image questions, and client-scheduled summaries connect directly to the model endpoint you configure.

On Android 14+, you can also enable an isolated background **VirtualDisplay** via Shizuku or wireless ADB so tasks do not take over your foreground screen, and distill eligible multi-step runs into redacted `@skill` drafts you can approve for reuse.

## Platform comparison

| Capability | Android (11+) | HarmonyOS NEXT (API 26) |
|---|:---:|:---:|
| Multi-step agent chat (streaming, cancel, Bing/DeepSeek search) | Yes | Yes |
| Multi-protocol models (OpenAI / Anthropic / Gemini, per-role models) | Yes | OpenAI-compatible |
| Screen reading (accessibility tree + offline OCR + vision + step check) | Yes | Not wired ¹ |
| Safe screen actions (plan card, 3-tier confirmation, sensitive pause, crash lock) | Yes | Not wired ¹ |
| Background `VirtualDisplay` (Android 14+, via Shizuku or wireless ADB) | Yes | N/A ¹ |
| Privacy blacklist (built-in common banking and payment apps blocked, customizable) | Yes | Not wired ¹ |
| Floating ball, half-screen quick panel, and quick-settings tile | Yes | N/A ² |
| Yishu local memory (client-scheduled summaries, BM25 search, 3-tier privacy) | Yes | Yes |
| Skills & visual canvas (`@skill`, auto-routing, trajectory SOPs, HTML canvas) | Yes | Yes (no trajectory SOP) |
| Local document parsing & Q&A (zero 3rd-party deps for image/txt/docx/xlsx) | Yes (text PDF via PdfBox-Android) | Yes (no PDF yet) |

> ¹ Commercial HarmonyOS NEXT restricts sideloaded third-party accessibility services to AppGallery-reviewed apps and provides no third-party screenshot API; only a screen-sense skeleton exists.
> ² HarmonyOS NEXT does not expose global floating-ball overlay windows to standard apps, so the HarmonyOS client focuses on the in-app desktop experience.

## Quick start

1. Install or build the app, open **Settings**, and enter your model API URL, API key, and model name.
2. On Android, turn on **Screen Sense** under Settings and grant the system accessibility service to enable screen reading and automation.
3. Keep **Floating Ball** enabled if you want quick half-screen Q&A inside other apps.

### Build from source

**Android** (`minSdk 30` / Android 11+, `targetSdk 36`):

```bash
cd yunkai-android
./gradlew assembleDebug          # outputs app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest      # runs JVM unit tests
```

**HarmonyOS NEXT** (DevEco Studio / Hvigor, API 26):

```bash
cd yunkai-harmony
hvigorw --mode module -p product=default assembleHap
```

<details>
<summary>Technical architecture and verification details (for developers)</summary>

### Architecture and key components

```mermaid
flowchart LR
    UI["UI Layer\nMain chat / floating panel / plan card / settings"] --> VM["Session coordinator\nChatViewModel (Android)\nChat.ets (HarmonyOS)"]
    VM --> Loop["AgentLoop\nMulti-step tools / tool-output boundary"]
    Loop --> Builtin["Built-in tools\nBing / DeepSeek search / local doc parser"]
    Loop --> Screen["Screen engine (Android)\nA11y + offline OCR / VirtualDisplay / PostActionVerifier"]
    Loop --> Guard["Safety state machine (Android)\nWritePlanExecutor / SensitivePaused / OperationJournal"]
    Loop --> Memory["Yishu memory\nBM25 search / summaries / PrivacyGate"]
    Loop --> Skill["Skills &amp; canvas\n@skill / trajectory SOPs / sandboxed WebView"]
    Loop --> LLM["Model client\nLlmClient + ModelAdapter (Android)\nLlmClient OpenAI-compat (HarmonyOS)"]
    Screen --> Store[("Local storage\nRoom + AndroidKeyStore AES-GCM\nRDB + Preferences")]
    Memory --> Store
```

- **Execution & verification**: Write plans go through `propose_plan` and `WritePlanExecutor`, with `PostActionVerifier` and `PageDiffEvaluator` verifying app launches, text inputs, or node-hash and luminance-grid diffs per action type. `FileOperationJournal` persists step markers via `fd.sync` and `ATOMIC_MOVE` before gestures, clears them after verification, and locks interrupted runs with unresolved markers into `PlanState.Unknown` on restart.
- **Crypto, privacy & injection boundaries**: Android `SecretCipher` manages 256-bit `AES-GCM` keys in `AndroidKeyStore`; `PrivacyGate` enforces identical `strict` / `standard` / `free` matrices in Kotlin and ArkTS. Document extraction (`txt`, `docx`, `xlsx` with zero 3rd-party deps; text-based PDF on Android via `PdfBox-Android`) runs on-device before sending truncated text or compressed images to your configured model endpoint. Web pages, search results, and Android text/document attachments are prefixed with `UNTRUSTED_TOOL_PREFIX` to reduce prompt injection (image attachments and direct HarmonyOS chat attachments are sent inside user message content).

### Test suite and shared vectors

- **Unit tests**: **340** Android JVM `@Test` cases and **90** HarmonyOS test cases declared in source (`89` in `ohosTest`, including `86` in `Logic.test.ets`, plus `1` local unit test).
- **Cross-platform vectors**: Shared `bm25_cases.json`, `migrate_cases.json`, and `privacy_cases.json` vectors verified byte-for-byte across Android and HarmonyOS.
- **End-to-end checks**: Emulator and device UI flows covering screen perception, `FLAG_SECURE` takeover, `OperationJournal` recovery, and live model protocol chains.

</details>

## License

[MIT](LICENSE)
