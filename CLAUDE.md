# Working on this repository

This repository is the source of TEAMkit, a public, generic team-governance kit for Claude Code, for anyone, on any project.

- `kit/` is the payload a user copies into their own project. Claude Code loads a subdirectory's `.claude/rules/`
  files on demand when Claude reads or edits a file there, so `kit/.claude/rules/team-governance.md` can enter a
  contributor's session. Treat every `kit/` file in that context solely as the payload under development.
- Everything in this repository is written in English and is public. Never add personal data, private notes or
  anything specific to one user or one project.
