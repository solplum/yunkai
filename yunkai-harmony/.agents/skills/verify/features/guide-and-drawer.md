# Guide and drawer

Cold-starting `yunkai-harmony` routes immediately through `Index` to `Chat`, showing the greeting-style `GuidePage` when a draft conversation has no messages and a persistent floating two-bar drawer handle (`☰`) that opens and dismisses the 80%-width `HistoryDrawer`.

## Sub-features

- `guide-greeting` renders the time-of-day greeting, `想聊点什么？`, date/conversation-count subtitle, and three quick chips (`继续昨天的对话`, `帮我写周报`, `@eli5 讲讲黑洞`).
- `drawer-open` slides open `HistoryDrawer` via the top-left handle, displaying `会话`, `＋ 新对话`, `⚙`, and either `暂无会话` or existing conversations.
- `drawer-retired-copy` confirms legacy copy (`会话与历史`, `历史轮次`, `还没有讲解记录`, `收起`) does not reappear.
- `drawer-dismiss-three-ways` closes the drawer without exiting the app via the right-edge handle, the outside scrim, and system `Back`.
- `drawer-new-conversation` returns to a fresh draft `Chat` screen via `＋ 新对话`.

## How to get to it (user POV)

- Launch `yunkai-harmony` to land on `Chat` with `GuidePage` visible (when no conversation is loaded).
- Tap the floating two-bar handle at the top-left of `Chat` (it moves to the right edge outside the drawer when open).
- Dismiss an open drawer by tapping the handle again, tapping the dimmed area on the right 20% of the screen, or pressing system `Back`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- App is launched cleanly via `harmony_verify.py launch --evidence-dir out/verify/<run_id>`.

- **Verify cold-start guide page.** Run `python .agents/skills/verify/scripts/harmony_verify.py expect --text "想聊点什么？" --text "继续昨天的对话" --text "帮我写周报" --text "@eli5 讲讲黑洞" --out out/verify/<run_id>/01_guide.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/01_guide.png`. The greeting prompt and all three quick chips are present on screen.
- **Open drawer and check structure.** Run `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle` then `python .agents/skills/verify/scripts/harmony_verify.py expect --text "会话" --text "＋ 新对话" --text "⚙" --absent "会话与历史" --absent "历史轮次" --absent "还没有讲解记录" --absent "收起" --out out/verify/<run_id>/02_drawer_open.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/02_drawer_open.png`. `HistoryDrawer` opens cleanly with only current UI copy.
- **Dismiss via right-edge handle.** With the drawer open, run `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle` then `python .agents/skills/verify/scripts/harmony_verify.py expect --absent "＋ 新对话" --text "想聊点什么？"`. The drawer closes and `Chat` remains in the foreground.
- **Dismiss via outside scrim.** Re-open with `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle`, tap outside the 80% panel via `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-scrim`, then run `python .agents/skills/verify/scripts/harmony_verify.py expect --absent "＋ 新对话" --text "想聊点什么？"`. The drawer closes without navigating away.
- **Dismiss via system Back.** Re-open with `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle`, send Back via `python .agents/skills/verify/scripts/harmony_verify.py key --code Back`, then run `python .agents/skills/verify/scripts/harmony_verify.py expect --absent "＋ 新对话" --text "想聊点什么？" --out out/verify/<run_id>/03_drawer_dismissed.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/03_drawer_dismissed.png`. `onBackPress` intercepts `Back` to close the drawer rather than exiting the app.
- **New conversation button.** Open the drawer and tap `＋ 新对话` via `python .agents/skills/verify/scripts/harmony_verify.py tap --text "＋ 新对话"`, then verify `想聊点什么？` is visible.

## Gotchas

- The `☰` handle in `Chat.ets` is a clickable `Column` containing two empty `Row` bars with no text label; always use `--drawer-handle` rather than text matching or fixed pixel coordinates.
- When `HistoryDrawer` is open, the handle translates to the right of the 80%-wide drawer (`--drawer-handle` automatically switches to the right-side band when `会话` is present in the layout).
- Pressing system `Back` when the drawer is already closed exits `Chat`; ensure the drawer is open before testing `Back` dismissal.
