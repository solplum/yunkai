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

---

## What is Yunkai?

> **Yunkai is an AI assistant that lives on your phone: it reads your screen, operates apps on your behalf, and remembers your preferences over time — while all data stays on the device.**

Unlike web-based AI chat, Yunkai is not a chat window. It is an assistant that can **see** and **act**:

- **See** — it reads what is currently on your screen and understands which page you are on;
- **Act** — it performs taps, swipes and typing for you under **three-tier confirmation (`SMART` / `STRICT` / `FULL_AUTO`)** and automatic sensitive-screen pauses;
- **Remember** — it stores your preferences and important facts as local memory, getting more personal over time;
- **Local** — your API keys (AES-GCM encrypted via `AndroidKeyStore` on Android), conversations and memory live entirely on the device. No middleman servers involved.

Available for **Android 11+** (full chat + screen-automation agent) and **HarmonyOS NEXT** (local chat, Yishu memory and canvas agent).

## Demo

![Yunkai demo](docs/screenshots/demo.gif)

## Screenshots

| Main chat | Write-action approval card |
|---|---|
| ![Main chat](docs/screenshots/harmony_dark.png) | ![Plan card](docs/screenshots/android_plan_card.png) |

| Floating-ball chat panel | Blocked-apps manager |
|---|---|
| ![Chat panel](docs/screenshots/android_flash_answer.png) | ![Blacklist](docs/screenshots/android_blacklist.png) |

## What can it do for you?

| Scenario | What Yunkai does |
|----------|------------------|
| Ask something while inside any app | Tap the floating ball and chat in a half-screen panel without leaving the app (Android) |
| "Send this message to Zhang" | Yunkai submits an action plan, executes according to your safety tier, and pauses for approval on sensitive/high-risk steps (Android) |
| Stop repeating yourself | It remembers your preferences and key facts, and brings them into new conversations automatically |
| Drowning in documents | Hand it docx / xlsx / txt / images (plus PDF on Android) and just ask about the content |
| Make AI an expert in your field | Import your own "skill" playbooks, or use the built-in explainer and advisor skills |

## Features

| Capability | Android | HarmonyOS NEXT |
|------|:---:|:---:|
| Agent loop (multi-step tool calling / cancel / streaming / dual-track search) | ✅ | ✅ |
| Screen perception: accessibility tree → structured UI list + screenshot grounding | ✅ | — ¹ |
| Write actions: plan card → 3-tier confirmation (`SMART` / `STRICT` / `FULL_AUTO`) → gesture execution | ✅ | — ¹ |
| Safety state machine: sensitive pause / crash journal lock / foreground verification | ✅ | — ¹ |
| Privacy blacklist (banking / payment apps denied from screen reading by default) | ✅ | — ¹ |
| Floating ball + half/full-screen chat panel (3 opacity levels) | ✅ | — ² |
| Quick-settings tile entry | ✅ | — ² |
| Yishu memory engine (summarization / BM25 retrieval / 3-tier privacy redaction) | ✅ | ✅ |
| Skill system (@skill / auto routing / explainer canvas, two built-ins) | ✅ | ✅ |
| Document Q&A (images / txt / docx / xlsx / PDF) | ✅ | ✅ (no PDF) |
| Three theme levels + two skins | ✅ | ✅ |

> ¹ Commercial HarmonyOS NEXT restricts sideloaded third-party accessibility services to AppGallery-reviewed apps and provides no third-party screenshot API; only an accessibility skeleton exists on HarmonyOS.
> ² HarmonyOS NEXT does not permit global floating-ball overlays; the experimental quick-card entry was removed in favor of the main desktop agent flow.

## Engineering Highlights

- **Shared core, platform-specialized execution** — Android (Kotlin 2.0 / Compose) and HarmonyOS NEXT (ArkTS) share the Agent loop, Yishu memory model, and skill/canvas protocols, while OS automation and secure storage evolve independently per platform capability.
- **Screen-perception safety model (Android)** — write actions flow through `propose_plan` and the `WritePlanExecutor` state machine with three confirmation tiers (`SMART` / `STRICT` / `FULL_AUTO`), sensitive-page pauses, and a crash-safe `OperationJournal` that locks unknown outcomes for manual review instead of blindly replaying gestures.
- **Yishu memory engine** — on-device BM25 retrieval + conversation summarization + three privacy levels with pre-storage transcript redaction; at the strictest level, sensitive values you speak are redacted before persistence.
- **Prompt-injection defense** — all external content returned by tools (web pages / search results / documents) is uniformly marked as untrusted data; instruction-like text inside it is never executed, breaking "hidden instructions in web pages manipulate the assistant" attack chains.
- **Dependency-free document parsing** — docx / xlsx extracted via a self-built zip + XML parser, plus local PDF extraction on Android; document content never leaves the device.
- **Testable end to end** — **290+** Android JVM unit tests, **86+** HarmonyOS test cases, plus AI-driven emulator acceptance checklists.

## Architecture

```mermaid
flowchart LR
    UI["UI Layer\nMain chat / floating panel / plan card / settings"] --> VM["ChatViewModel\nShared brain"]
    VM --> Loop["AgentLoop\nMulti-step tool calling / cancel / events"]
    Loop --> Tools
    subgraph Tools [Tool Layer]
        Builtin["Built-in tools\nSearch / web / document extraction"]
        Screen["Screen perception (Android)\nUI tree / screenshot / app list"]
        Write["Write-action state machine (Android)\nplan card → 3-tier confirm → execution"]
        Memory["Yishu memory\nsummarize / retrieve / archive"]
        Skill["Skill system\n@skill / routing / canvas"]
    end
    Loop --> LLM["LlmClient\nOpenAI-compatible / streaming"]
    Tools --> Store[("Local storage\nRoom + Keystore (Android)\nRDB + Preferences (HarmonyOS)")]
    Memory --> Store
```

- **Android**: Kotlin 2.0 / Compose / Room / DataStore + Keystore / AccessibilityService (`takeScreenshot` requires API 30+, hence minSdk 30)
- **HarmonyOS**: ArkTS / API 26 / RDB / Preferences / accessibility extension skeleton (separate process, gated by AppGallery)

## Safety & Privacy

Yunkai is built around "**minimal interruption by default, hard stop on high-risk or unknown states**":

1. **Plan cards & 3-tier confirmation**: write actions go through `propose_plan` and pause per your chosen tier (`SMART` / `STRICT` / `FULL_AUTO`) on flagged or outbound actions;
2. **Sensitive guard**: on-screen keywords (payments / transfers / verification codes), password fields, or sensitive typed text trigger an immediate pause (except in `FULL_AUTO`);
3. **Crash journal & unknown lock**: Android persists pending steps in `OperationJournal`, halting on unknown outcomes or interruptions for manual verification rather than blind replay;
4. **Blacklist by default**: banking / payment apps are denied from screen reading and screenshots out of the box; users can add more;
5. **Local Keystore & privacy levels**: Android encrypts model and search API keys with `AndroidKeyStore` AES-GCM; at the strictest memory level, sensitive transcripts are redacted before storage;
6. **Injection defense**: external content is always treated as data, never as instructions (see Engineering Highlights);
7. **Document guard**: parsing enforces size limits and content truncation to prevent resource exhaustion.

## Build & Run

Model access on both platforms uses the **OpenAI-compatible protocol**: bring your own base URL and API key, stored on-device only; web search supports both **Bing (keyless)** and **DeepSeek Search**.

### Android

```bash
cd yunkai-android
# Open in Android Studio, or from the command line:
./gradlew assembleDebug          # output at app/build/outputs/apk/
./gradlew testDebugUnitTest      # JVM unit tests
```

minSdk 30 (accessibility screenshots require API 30+). Verified on real MIUI devices.

### HarmonyOS NEXT

```bash
cd yunkai-harmony
# Open in DevEco Studio (API 26), or from the command line:
hvigorw --mode module -p product=default assembleHap
```

First run: enter endpoint and API key in Settings → enable Screen Perception → grant the accessibility service in system settings.

## Testing

| Layer | Content |
|---|---|
| Code review | checklist-based walkthrough before merging |
| Unit tests | Android JVM **290+** cases / HarmonyOS **86+** cases |
| End-to-end | AI-driven full-path acceptance on emulators, executed via ADB / HDC + UI automation with screenshot evidence |

Both platforms share the same Yishu test vectors (retrieval / migration / privacy gate), byte-for-byte identical.

## License

[MIT](LICENSE)
