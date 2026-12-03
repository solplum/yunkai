# Skill library

`SkillManage` lists built-in and user-created skills (`AgentSkill` rows in RDB), displaying each skill's name, `内置` badge, and inline description, and supports creating new skills, paste-importing `SKILL.md` text, and long-press deleting non-builtin skills.

## Sub-features

- `skill-list-builtins` displays the seeded built-in skills (`eli5` and `狗头军师`), each tagged `内置` with its two-line description preview (note: there is no separate full-text detail screen in `SkillManage.ets`).
- `skill-create` opens the `新建技能` inline form via `＋ 新建`, validates required fields, and inserts a custom skill.
- `skill-paste-import` opens the `粘贴导入` inline form, parses YAML frontmatter or `# Title` markdown via `SkillImporter.parse`, and adds the skill to the list.
- `skill-delete-non-builtin` triggers a `删除技能` confirmation dialog on long-press of user-created skills while ignoring long-press on `内置` skills.

## How to get to it (user POV)

- Open `HistoryDrawer` -> `⚙` (`Settings`) -> scroll down to the `技能库` row -> tap `技能库` to push `SkillManage`.

## Driving it with harmony_verify.py

Preconditions:

- `harmony_verify.py doctor` reports `HEALTHY`.
- Launch cleanly via `harmony_verify.py launch --evidence-dir out/verify/<run_id>`.

- **Open SkillManage and verify seeded built-ins.** Open drawer (`tap --drawer-handle`), tap `⚙` (`tap --exact --text "⚙"`), scroll to `技能库` (`tap --scroll-find --exact --text "技能库"`), then run `python .agents/skills/verify/scripts/harmony_verify.py expect --text "技能库" --text "eli5" --text "狗头军师" --text "内置" --out out/verify/<run_id>/skills_list.json` and `python .agents/skills/verify/scripts/harmony_verify.py shot --out out/verify/<run_id>/skills_list.png`.
- **Paste-import a custom skill.** Tap `粘贴导入` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "粘贴导入"`. Fill the `TextArea` with `python .agents/skills/verify/scripts/harmony_verify.py fill --type TextArea --value $'---\nname: verify-skill-import\ndescription: temp test skill\n---\n请回复导入成功。' --multiline --hide-ime`, then tap `解析并导入` via `python .agents/skills/verify/scripts/harmony_verify.py tap --exact --text "解析并导入"`. Confirm `verify-skill-import` appears and the form closes: `python .agents/skills/verify/scripts/harmony_verify.py expect --text "verify-skill-import" --absent "解析并导入" --out out/verify/<run_id>/skills_imported.json`.
- **Verify persistence across reopen.** Navigate back (`key --code Back`) and re-enter `技能库` (`tap --exact --text "技能库"`), then run `expect --text "verify-skill-import"`.
- **Long-press delete the custom skill.** Run `python .agents/skills/verify/scripts/harmony_verify.py long-press --text "verify-skill-import"`, expect dialog text `删除技能`, tap `删除` (`tap --exact --text "删除"`), and verify removal: `python .agents/skills/verify/scripts/harmony_verify.py expect --absent "verify-skill-import"`.
- **Create skill via form.** Tap `＋ 新建`, fill `技能名` (`fill --hint "英文或中文名"`), `简介` (`fill --hint "一句话说明"`), and `内容` (`fill --type TextArea --hide-ime`), tap `保存`, verify it appears, then clean up via long-press -> `删除`.

## Gotchas

- `SkillManage` has no separate detail modal or detail page; skill descriptions are rendered inline on each card (max 2 lines).
- Always pass `--hide-ime` after typing into the `新建技能` or `粘贴导入` fields so the soft keyboard does not cover `保存` / `解析并导入`.
- Built-in skills (`eli5`, `狗头军师`) intentionally ignore `LongPressGesture`; do not expect a delete dialog on built-in cards.
- Re-importing a duplicate `name` returns toast `技能名已存在`; always delete temporary skills before finishing.
