# Model protocol, security, and receipts

`Settings` exposes multi-protocol selection (`自动`, `OpenAI`, `Anthropic`, `Gemini`) and role-based model fields (`主模型（MAIN）`, `视觉模型（VISION，可选）`, `轻量模型（LIGHT，摘要/蒸馏，可选）`, `长文模型（LONG，智谱画布技能，可选）`), while encrypting stored API and search keys with HarmonyOS HUKS AES-GCM (`enc:v1:`) and isolating crashed operations in `UNKNOWN` state via RDB v4.

## Sub-features

- `huks-key-storage` encrypts `apiKey`, `searchApiKey`, and `relayToken` as `enc:v1:<nonce>:<ciphertext+tag>` in Preferences and migrates legacy plaintext on first `ConfigStore.load()`, while preserving undecryptable ciphertexts across unrelated setting edits.
- `multi-protocol-routing` switches between OpenAI (`/chat/completions`), Anthropic (`/v1/messages`), and Gemini (`:generateContent` / `:streamGenerateContent`) with `MAIN` / `VISION` / `LIGHT` / `LONG` routing and HTTP 200 error-body checks.
- `privacy-context-hardening` scrubs `candidateRef`, base64 image payloads, and key tokens from `AgentLoop` telemetry and `Summarizer` prompts/traces without breaking tool JSON arguments, and prefixes non-image document attachments with `UNTRUSTED_TOOL_PREFIX`.
- `rdb-v4-receipts` stores `skills` lifecycle metadata (`status`, `source`, `target_bundle`, `replay_spec_json`), locks interrupted `task_operations` into `UNKNOWN` across restarts, and records `ACCEPTED` / `LANDED` / `COMPLETED` rows in `action_receipts`.

## How to get to it (user POV)

- Open `HistoryDrawer` from `Chat` and tap `⚙` to enter `Settings`.
- In the `API 与多协议模型配置` card, choose an interface protocol (`自动` / `OpenAI` / `Anthropic` / `Gemini`), enter endpoint URL, HUKS-encrypted API key, main model, and optional `VISION` / `LIGHT` / `LONG` models, then tap `保存` or rely on 500ms auto-save.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Start from `launch --evidence-dir out/verify/<run_id>`.

- **Verify HUKS encryption, multi-protocol adapters, and crash UNKNOWN lock via Hypium.** Run `python .agents/skills/verify/scripts/harmony_verify.py test --suite phaseH1Test --evidence-dir out/verify/<run_id>` (or `--suite all`) and confirm `Failure: 0, Error: 0` in `aa_test_phaseH1Test.log`.
- **Configure protocol and role models in Settings.** Open `Settings` (`tap --drawer-handle` then `tap --exact --text "⚙"`), verify `API 与多协议模型配置` is visible, tap `Anthropic` (`tap --scroll-find --exact --text "Anthropic"`), fill endpoint (`fill --hint "https://open.bigmodel.cn/api/paas/v4" --value "https://api.anthropic.com" --hide-ime`), main model (`fill --hint "如 glm-4.7 / claude-sonnet / gemini-2.5-flash" --value "claude-sonnet-4-5" --hide-ime`), swipe up (`swipe --direction up`), fill vision model (`fill --hint "视觉模型，留空回退主模型" --value "claude-vision-test" --hide-ime`), and rely on 500ms auto-save (or ensure `apiKey` is populated before tapping `保存`, since `Settings.save()` refuses empty `baseUrl`/`apiKey`/`model`).
- **Verify cold-restart persistence.** Cold-restart via `launch --evidence-dir out/verify/<run_id>`, reopen `Settings`, scroll to inspect saved values, and assert `https://api.anthropic.com`, `claude-sonnet-4-5`, and `claude-vision-test` remain populated (`expect` + `shot`). Restore `自动` and empty test fields before `cleanup`.

## Gotchas

- Always pass `--hide-ime` after `fill` before scrolling or tapping `保存`; tapping a `TextInput` opens the keyboard, which covers lower cards (`VISION` / `LIGHT` / `保存`).
- `Settings` guards against empty-overwriting an undecryptable `enc:v1:` slot; if a HUKS decryption failure toast appears, only entering a new non-empty key replaces the stored ciphertext.
- `phaseH1Test` cleans up only its own `h1test-*` rows in `task_operations` and `action_receipts` and restores `appConfig` preferences in `finally`.
