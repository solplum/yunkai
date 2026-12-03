# Memory (Yishu)

Yishu (`忆枢`) memory settings and management let the user control privacy filtering (`严格` / `标准` / `自由`), agent step budget (`省流 10` / `标准 25` / `深度 50`), view and edit core memory blocks (`human · 用户档案`, `persona · 自我定义`), and search or clear archival memory.

## Sub-features

- `memory-gears-and-steps` switches `记忆隐私` (`严格`, `标准`, `自由`) and `任务步数` (`省流 10`, `标准 25`, `深度 50`) in `Settings` with immediate persistence.
- `memory-core-view-edit` opens `MemoryManage`, displays `human` (800-char limit) and `persona` (600-char limit), edits/saves `human`, and persists across page re-entry.
- `memory-persona-reset` resets `persona` back to the seeded prompt via `重置种子`.
- `memory-archival-search-clear` filters `归档` entries via `搜索归档` (showing `暂无归档记忆` or `没有匹配「...」的归档` when empty) and opens the `清空归档` confirmation dialog via `清空`.

## How to get to it (user POV)

- Open `HistoryDrawer` -> `⚙` (`Settings`) to reach the top `忆枢记忆` section (`记忆隐私`, `任务步数`, `记忆管理`).
- Tap `记忆管理` to open `MemoryManage`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Launch cleanly via `harmony_verify.py launch --evidence-dir out/verify/<run_id>`.

- **Verify Yishu settings and navigate to MemoryManage.** Open drawer (`tap --drawer-handle`), tap `⚙` (`tap --exact --text "⚙"`), verify `expect --text "忆枢记忆" --text "记忆隐私" --text "任务步数" --text "记忆管理"`, then tap `记忆管理` (`tap --exact --text "记忆管理"`). Assert `MemoryManage` renders: `python .agents/skills/verify/scripts/harmony_verify.py expect --text "记忆" --text "核心记忆" --text "human · 用户档案" --text "persona · 自我定义" --text "归档" --out out/verify/<run_id>/memory_initial.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/memory_initial.png`.
- **Edit and verify persistence of human core block.** Tap the `编辑` button nearest `human · 用户档案` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "编辑" --near "human · 用户档案"`. Fill the `TextArea` via `python .agents/skills/verify/scripts/harmony_verify.py fill --type TextArea --value "verify-human-note" --hide-ime`, then tap `保存` (`tap --exact --text "保存"`). Navigate back (`key --code Back`) and re-open `记忆管理` (`tap --exact --text "记忆管理"`), then verify `expect --text "verify-human-note" --out out/verify/<run_id>/memory_human_persisted.json` and capture `shot --out out/verify/<run_id>/memory_human_persisted.png`.
- **Restore human core block.** Tap `编辑` near `human · 用户档案`, focus the `TextArea`, clear any temporary `"verify-human-note"` characters (note: `harmony_verify.py fill` uses `uitest uiInput inputText`, which appends text and performs no input when `--value ""` is passed, so restore exact prior text via backspace/select-clear on device), and tap `保存`.
- **Test archival search & safe dialog cancel.** Search a non-existent keyword via `python .agents/skills/verify/scripts/harmony_verify.py fill --hint "搜索归档" --value "zz_no_match_99" --hide-ime` and assert `expect --text "没有匹配「zz_no_match_99」的归档"`. Tap `清空` (`tap --exact --text "清空"`), verify dialog `清空归档`, and tap `取消` (`tap --exact --text "取消"`) so existing archival rows are not destroyed.

## Gotchas

- Both `human · 用户档案` and `persona · 自我定义` cards have an `编辑` control; always pass `--near "human · 用户档案"` or `--near "persona · 自我定义"` instead of relying on element index order.
- `MemoryManage` enforces `CORE_HUMAN_LIMIT = 800` and `CORE_PERSONA_LIMIT = 600`; exceeding these shows `超出预算` and refuses to save.
- `重置种子` only exists on `persona · 自我定义`, and overwrites any custom persona edits immediately without a confirmation dialog.
- Clearing `归档` via `清空` -> `清空` is irreversible; during verification, confirm the `清空归档` dialog appears and dismiss with `取消` unless operating on disposable test data.
