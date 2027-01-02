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

**Yunkai is an AI assistant that lives on your phone: it reads your screen, acts inside apps under safety rules, remembers your preferences, and stores your API keys and memories locally—while model inference and optional search requests go directly to the endpoints you configure.**

Unlike proxy-hosted chat apps, Yunkai has no intermediary server. Document parsing runs on-device and your credentials, chat history, and personal memories stay on your phone; when calling a model, your API key authenticates directly with your configured endpoint and only the required prompt, relevant context/summaries, and extracted text or images are sent there.

---

## Demo

![Yunkai demo](docs/screenshots/demo.gif)

Watch the full 52-second narrated walkthrough covering screen reading, three-tier plan cards, sensitive pauses, and local privacy: [Open 720p MP4 preview](docs/screenshots/demo-preview.mp4)

## What can Yunkai do for you

| Everyday scenario | What Yunkai does |
|---|---|
| Ask something while inside another app | Tap the floating ball to open a half-screen panel on Android; HarmonyOS acts as a full-screen assistant with an optional keyboard top bar (`YunkaiInputMethodAbility`) |
| "Open settings and update this toggle" | Validates a step plan and runs under your approval rules, pausing on gated actions and comparing page diffs after every step (HarmonyOS supports PC-free wireless HDC direct transport or optional Companion HDC Relay) |
| Stop repeating personal context | Saves preferences and facts locally in Yishu memory and surfaces relevant entries across new chats |
| Read long files on your phone | Parses `docx`, `xlsx`, `txt`, or images on-device (plus text-based `PDF` on Android) before sending needed content to your configured model |
| Learn faster, customize look, or automate flows | Import `@skill` playbooks, render `@eli5` interactive HTML explainer canvases, customize monochrome themes with `@theme` (WCAG AA auto-repair), or distill verified runs into reviewable replay skills |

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

## Safety, privacy, and data boundaries

Yunkai stays out of the way on routine steps while stopping on sensitive or uncertain states, keeping clear boundaries between local storage and network requests:

1. **See clearly before acting**: Android reads the accessibility tree first; HarmonyOS NEXT uses a 3-tier funnel (UI tree when relay-connected → `CoreVisionKit` offline OCR spatial merge → VLM bounding-box verification). After every step, `PostActionVerifier` / `PageDiffVerifier` checks page fingerprints, node hashes, and luma grids to abort stale coordinates on `no_effect`, unexpected popups, or protected screens.
2. **Mode-based execution safeguards**: Validated plans start executing immediately without a whole-plan gate, following the selected Settings mode: **AI review (`SMART`, default)** pauses on sensitive checks, model `confirm:true` flags, or sensitive text; **Ask frequently (`STRICT`)** retains sensitive checks and pauses every text input (non-input taps/swipes are not confirmed one by one); **Full access (`FULL_AUTO`)** skips execution-time confirmation prompts while independent screen-reading blacklists, action validation, step limits, and crash-lock guards still apply.
3. **Three-state privacy gate & crash-safe lock**: On HarmonyOS, `AVScreenCapture` native NAPI protection callbacks (`ENTER_PRIVATE_SCENE` / `CONTENT_HIDE`) drive a strict `VERIFIED_PLAIN` / `KNOWN_SENSITIVE` / `UNKNOWN` (default fail-closed) gate that immediately hands control back to the user without sending black frames to models; `YunkaiInputMethodAbility` checks `inputPattern` and `editorEpoch` to reject password/OTP fields. Both platforms persist pending write steps locally before acting and lock unresolved runs into `UNKNOWN` on crash/restart instead of blindly replaying taps.
4. **Encrypted keys & explicit network boundaries**: API keys are encrypted on-device using 256-bit `AES-GCM` via `AndroidKeyStore` on Android and HUKS (`@kit.UniversalKeystoreKit`, `enc:v1:` with automatic plaintext migration) on HarmonyOS NEXT. Yishu memory enforces **strict / standard / free** redaction before storage. Calling chat, vision Q&A, summaries, or Bing/DeepSeek search still contacts your configured endpoints—so **local-first does not mean fully offline**.

For background isolation: Android 14+ supports Shizuku or wireless ADB `VirtualDisplay`; HarmonyOS NEXT probes `const.window.multi_screen_enable` at runtime via `DisplayCapabilityProbe`, creates a privacy-guarded virtual display only when supported (refusing when the target app is already foreground on the main screen), and cleanly downgrades to a Companion device or `UNAVAILABLE` on retail phones where multi-screen is disabled (verified on HUAWEI Pura 70)—never faking an isolated display.

## Platform comparison

| Capability | Android (11+) | HarmonyOS NEXT (API 26) |
|---|:---:|:---:|
| Multi-step agent chat (streaming, cancel, Bing/DeepSeek search) | Yes | Yes |
| Multi-protocol models (`OpenAI` / `Anthropic` / `Gemini`, per-role routing) | Yes | Yes |
| Screen reading (tiered UI tree + offline OCR + VLM + page-diff check) | Yes | Yes ¹ |
| Safe screen actions (plan verification, privacy gate, receipts, `UNKNOWN` lock) | Yes | Yes (wireless HDC direct / optional relay) ¹ |
| Clipboard-free safe text injection (password/OTP refusal, epoch guard) | Yes | Yes (optional Yunkai IME) ² |
| Background display isolation (main-screen guard, privacy revocation) | Yes (Android 14+) | Probed (`multi_screen` / Companion fallback) ¹ |
| Privacy protection (banking blacklist, native `FLAG_SECURE` / `AVScreenCapture` gate) | Yes | Yes |
| Floating ball, half-screen quick panel, and quick-settings tile | Yes | N/A (in-app + IME top bar) ² |
| Yishu local memory (client-scheduled summaries, BM25 search, 3-tier privacy) | Yes | Yes |
| Skills, themes & canvas (`@skill`, auto-routing, SOP distillation, `@theme`, HTML canvas) | Yes | Yes |
| Ecosystem integration (LiveView fallback notify, `WorkScheduler`, A2A `AgentExtension`) | N/A | Wired & tested (`phaseH4Test`) |
| Local document parsing & Q&A (zero 3rd-party deps for image/txt/docx/xlsx) | Yes (text PDF via PdfBox-Android) | Yes (no PDF yet) |

> ¹ Retail HarmonyOS NEXT restricts sideloaded third-party `AccessibilityExtensionAbility` and system-level capture/input injection permissions; HarmonyOS achieves closed-loop control via the Dual-Track Four-Protocol architecture (`AVScreenCapture` + `CoreVisionKit` + PC-free on-device wireless `NativeHdcDirectTransport` / optional `Companion HDC Relay` `hdc rport` + `@ohos.UiTest`).
> ² HarmonyOS NEXT does not expose global floating-ball overlay windows to standard apps; HarmonyOS offers the optional `YunkaiInputMethodAbility` extension (keyboard top bar + `InputClient.insertText` clipboard-free Chinese/Emoji/multiline input).

## Quick start

1. Install or build the app, open **Settings**, pick your protocol (`Auto` / `OpenAI` / `Anthropic` / `Gemini`), and configure your API URL, API key, and per-role model names.
2. On Android, turn on **Screen Sense** in Settings and grant the system accessibility service for on-device screen reading and automation.
3. On HarmonyOS NEXT, optionally enable **云开输入法** in system keyboard settings for clipboard-free Chinese/multiline injection. For cross-app execution, enter the on-device wireless debugging port in **Settings** (`NativeHdcDirectTransport`, PC-free) or optionally run `yunkai-harmony/scripts/hdc_relay.py` over `hdc rport`.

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
    UI["UI Layer\nMain chat / settings / skills / Yunkai IME"] --> VM["Session coordinator\nChatViewModel (Android)\nChat.ets (HarmonyOS)"]
    VM --> Loop["AgentLoop\nMulti-step tools / untrusted-output isolation"]
    Loop --> Builtin["Built-in tools\nBing / DeepSeek search / local doc parser"]
    Loop --> Screen["Dual-Track Screen Engine\nA11y or AVScreenCapture+OCR / HDC Driver / PageDiff"]
    Loop --> Guard["Safety & Persistence\nWritePlanExecutor / PrivacyGate / RDB v4 + TaskOperationRepo"]
    Loop --> Display["Display Isolation\nVirtualDisplay or Companion fallback"]
    Loop --> Memory["Yishu memory\nBM25 search / summaries / PrivacyGate"]
    Loop --> Skill["Skills &amp; canvas\n@skill / trajectory distillation / sandboxed WebView"]
    Loop --> LLM["Multi-protocol Model Client\nOpenAI / Anthropic / Gemini (MAIN/VISION/LIGHT/LONG)"]
    Screen --> Store[("Encrypted Local Storage\nRoom v9 + AndroidKeyStore AES-GCM\nRDB v4 + Preferences + HUKS AES-GCM")]
    Memory --> Store
```

- **Dual-Track Four-Protocol & recovery**: Unifies `BusinessAction`, `ScreenDriver`, `TextInjector`, and `DisplayContainer`. `WritePlanExecutor` and `BusinessActionRouter` track tri-state receipts (`ACCEPTED` / `LANDED` / `COMPLETED`), verify before/after page diffs via `PageDiffVerifier` (fingerprints, node hashes, `FrameLumaGrid`), and lock interrupted runs into `UNKNOWN` in `TaskOperationRepo` on crash/restart. Successful flows are distilled by `TrajectoryRecorder` → `TrajectoryDistiller` into redacted `Pending` skills for `DeterministicReplayer`.
- **Crypto, privacy & injection boundaries**: `SecretCipher` manages 256-bit `AES-GCM` keys via `AndroidKeyStore` (Android) and `@kit.UniversalKeystoreKit` HUKS (`enc:v1:` on HarmonyOS). `PrivacyGate` enforces identical `strict` / `standard` / `free` matrices in Kotlin and ArkTS. Document extraction runs on-device before sending truncated context/images to your model endpoint, with `UNTRUSTED_TOOL_PREFIX` isolating external web/tool/document content.

### Test suite and shared vectors

- **Unit tests & benchmarks**: **371** Android JVM `@Test` cases across **47** suites (including `CoreRegressionTest`, `ThemeSystemTest`, `ThemeToolsContractTest`, `DbMigrationChainTest`, and the 17-item `CorePerfBenchmark` enabled via `YUNKAI_BENCH=1`). **126** HarmonyOS `ohosTest` Hypium cases across `Ability.test.ets`, `Logic.test.ets`, `ThemeMode.test.ets`, `PhaseH1.test.ets`..`PhaseH4.test.ets`, and `ThemeSystem.test.ets` (verified `126/126` passing on DevEco emulator), plus the 17-item Node benchmark `node yunkai-harmony/scripts/perf_bench.mjs`.
- **Cross-platform vectors**: Shared `bm25_cases.json`, `migrate_cases.json`, and `privacy_cases.json` vectors verified byte-for-byte across Android and HarmonyOS.
- **End-to-end verification**: Scripted device verification (`yunkai-harmony/.agents/skills/verify/scripts/harmony_verify.py`) covering HUKS encryption, offline OCR, privacy gates, live `hdc rport` Companion probing, IME registration, and bundle extensions.

</details>

## License

[MIT](LICENSE)
