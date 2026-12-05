# Changelog

In `0.x`, a MINOR release may change routing or the record format. Each such change is listed here. Existing records keep their `Kit version:` line. The installer never rewrites them. Version 1.0.0 is planned after real use.

## 0.5.0 - 2026-12-05

First tagged release.

### Changed

- Routing: trivial work that is not sensitive goes to `team-sonnet-high`. The lead does work itself only when the fallback rules assign it; the user's own instructions still take precedence over the kit's rules.
- Lead duties: the lead's own steps of running the team, such as reviewing seat results and keeping the record, are not sized or routed. Every other user request is sized as a task.
- The record format: each task the lead does itself gets a row. The lead's own trivial work is no longer omitted.

### Fixed

- The PowerShell test suite now passes under PowerShell 7 on Linux, macOS, and Windows. On Linux and macOS, the suite directs PowerShell to write its own state files outside the test home. On Windows, the suite starts PowerShell once with an empty script, and accepts in the test home only the exact paths that run creates. The installers are unchanged.

## 0.4.0 - 2026-12-05

Version 0.4.0 was pushed to `main` without a tag or release, because its PowerShell 7 test jobs failed in CI.

### Added

- A governance rule for routing tasks, asking for independent views on plans and reviews, and choosing fallbacks.
- A settings file with the Fable switch and a format for session records.
- Four subagent seats for task sizes and sensitive work.
- Two installers for install, repair, upgrade, downgrade, and uninstall, with a dry-run option.
- Two test suites that check installer properties, with CI on Linux, macOS, and Windows.
