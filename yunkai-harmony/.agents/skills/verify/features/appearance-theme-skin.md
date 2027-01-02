# Appearance, theme, and motion

`Settings` exposes `外观与主题` with monochrome Light/Dark base modes (`跟随系统` / `高级白` / `高级黑`), declarative `@theme` custom themes (`极简基座` + saved custom themes with `重置默认`), and `动效偏好` (`跟随系统` / `完整` / `减弱`), persisting choices immediately across cold restarts and syncing to `:inputMethod`.

## Sub-features

- `theme-mode-switch` toggles `跟随系统`, `高级白`, and `高级黑`, immediately updating window color mode and `SkinScheme` tokens (including `PlanPicker` preview swatch and subtitle).
- `custom-theme-planpicker` displays `极简基座` alongside up to 2 preview cards and the full saved list with `应用` / `使用中`, `删除`, and `重置默认`, created via `@theme` skill and native `ThemeTools`.
- `reduced-motion-switch` toggles `跟随系统`, `完整`, and `减弱` wired to `@kit.AccessibilityKit`.
- `theme-persistence` preserves `themeMode`, `activeThemeId`, `customThemesJson`, and `reduceMotion` across cold `aa force-stop` + `aa start`.

## How to get to it (user POV)

- Open `HistoryDrawer` from `Chat` and tap the gear button `⚙` to open `Settings`.
- The top card below the sticky header is `外观与主题`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Start from `launch --evidence-dir out/verify/<run_id>`.

- **Navigate to Settings appearance.** Run `python .agents/skills/verify/scripts/harmony_verify.py tap --drawer-handle`, `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "⚙"`, and `python .agents/skills/verify/scripts/harmony_verify.py expect --text "外观与主题" --text "明暗模式" --text "主题方案" --text "动效偏好"`. Capture `appearance_baseline.png`.
- **Switch to 高级黑 and verify immediate PlanPicker update.** Tap `高级黑` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "高级黑"`, capture `appearance_dark.png`, and confirm `极简基座` preview switches to dark with subtitle `高级黑`.
- **Verify cold-restart persistence.** Cold-restart with `python .agents/skills/verify/scripts/harmony_verify.py launch --evidence-dir out/verify/<run_id>`, reopen `Settings`, and capture `appearance_dark_persisted.png`.
- **Test custom theme via `@theme`.** Send `@theme ...` in `Chat` (or run `themeSystemTest`), confirm the custom theme appears in `PlanPicker` and applies live across `Chat`, `HistoryDrawer`, and `Settings`.
- **Test `动效偏好`.** Tap `减弱`, confirm `FluentToastHost` shows `动效偏好已更新`, switch between `高级黑` and `高级白`, and verify no stale states.
- **Restore baseline.** Tap `跟随系统` for `明暗模式` and `动效偏好`, tap `重置默认` (or delete any test custom theme), and return via `key --code Back`.

## Gotchas

- `Settings` pins a sticky header bar above `Scroll()` so scrolled content never collides behind the status bar clock.
- Always restore `跟随系统`, `极简基座`, and delete temporary test custom themes before finishing.
