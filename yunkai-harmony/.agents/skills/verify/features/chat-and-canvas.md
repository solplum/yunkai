# Chat and canvas

`Chat` handles multi-turn user input, attachment menu toggling, `@skill` mentions, live streaming/timeline process cards, and HTML reply rendering through embedded `CanvasCard` and fullscreen `Canvas` WebViews.

## Sub-features

- `chat-attach-panel` toggles the inline `相册` / `文件` options via `＋` and dismisses them on outside tap or `Back`.
- `chat-bare-send` submits a prompt via the `问我任何问题…` `TextInput` and `↑` button, rendering the user bubble, `思考中…` process card, and final markdown reply.
- `chat-error-recovery` restores `this.input` when credentials are missing (toasting `请先在设置页配置 API 地址/密钥/模型`) and sets `已停止（过程保留）` when an endpoint fails or `resumeTask()` lacks credentials, without persisting empty rows.
- `chat-eli5-canvas` activates `longFormActive` for `@eli5 <topic>` (routing to `longModel` on Zhipu `bigmodel`/`zhipu` endpoints and `cfg.model` elsewhere), transitions from `画布生成中…` to `CanvasCard` (`画布 · 点此全屏查看`), and opens fullscreen `Canvas` (`画布`, `‹ 返回`) without `内容无法渲染`.

## How to get to it (user POV)

- Open `yunkai-harmony` to enter `Chat` directly.
- Type into `问我任何问题…` and tap `↑` (or tap a `GuidePage` quick chip such as `@eli5 讲讲黑洞`).
- Tap `画布 · 点此全屏查看` on an HTML response card to open the fullscreen `Canvas` view, then tap `‹ 返回` to return to `Chat`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Launch cleanly via `harmony_verify.py launch --evidence-dir out/verify/<run_id>`.
- For live LLM / `@eli5` journeys, `Settings` on the target device must already contain a valid `baseUrl`, `apiKey`, and `model` (never commit secrets or inject mock endpoints).

- **Toggle and dismiss attach panel.** Tap `＋` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "＋"`, verify `python .agents/skills/verify/scripts/harmony_verify.py expect --text "相册" --text "文件" --out out/verify/<run_id>/chat_attach.json`, then dismiss with `python .agents/skills/verify/scripts/harmony_verify.py key --code Back` and confirm `expect --absent "相册"`.
- **Send bare prompt (live LLM).** Fill the chat box via `python .agents/skills/verify/scripts/harmony_verify.py fill --hint "问我任何问题…" --value "用一句话回答：1+1等于几？" --hide-ime`, tap send `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "↑"`, wait up to 30s with `python .agents/skills/verify/scripts/harmony_verify.py expect --text "2" --wait 30 --out out/verify/<run_id>/chat_bare_reply.json`, and capture `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/chat_bare_reply.png`.
- **Trigger @eli5 canvas and open fullscreen.** Send `@eli5 讲讲黑洞是怎么形成的` (or tap the `@eli5 讲讲黑洞` chip), wait for the canvas card (`--wait 180` or polling `expect --text "画布 · 点此全屏查看"`), tap `python .agents/skills/verify/scripts/harmony_verify.py tap --text "画布 · 点此全屏查看"`, and verify fullscreen canvas: `python .agents/skills/verify/scripts/harmony_verify.py expect --text "画布" --text "‹ 返回" --absent "内容无法渲染" --out out/verify/<run_id>/chat_canvas_full.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/chat_canvas_full.png`. Return via `tap --text "‹ 返回"`.

## Gotchas

- If the target device has no API key or an expired API key, `Chat` restores the prompt into the input box and shows a toast (`请先在设置页配置 API 地址/密钥/模型` or `出错了：...`). Report the missing/expired credential precondition and mark live LLM sub-features as failed/blocked—never bypass with fake success.
- On Zhipu (`bigmodel`/`zhipu`) endpoints, `@eli5` uses `longModel` (`glm-4.7`) and can take 140s+ over the network (other endpoints use `cfg.model`); do not use short timeouts on the `@eli5` wait step.
- `GuidePage` disappears as soon as `msgs.length > 0`; start a fresh draft via `launch` or `＋ 新对话` before checking guide-page chips again.
