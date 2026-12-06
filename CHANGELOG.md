# Changelog

In `0.x`, a MINOR release may change routing or the record format. Each such change is listed here. Existing records keep their `Kit version:` line. The installer never rewrites them. Version 1.0.0 is planned after real use.

## 0.6.0 - 2026-12-06

### Changed

- Send fixes back to a seat and review the fix run.
- Deliberate on the written plan for complex work, and for sensitive work that changes more than one file or rewrites stored data. Other sensitive work goes straight to its `do` run.
- Wait for every deliberation seat to return or fail. Start planned work only after the final decision allows it. A complex or sensitive result needs a review deliberation before it is finished. If the limit stops the work first, say that the review is still owed.
- Limit each plan or result to two deliberations. If the first requires fixes, run the second after one fix run or after the lead revises its own plan or result. If the second still requires fixes or raises new findings that require fixes, stop and share the plan or result as it stands with the open items. Label unreviewed lead points as open questions.
- For a lead below Opus, make one handoff call after each deliberation when an eligible Opus or Fable seat is available. Use the handoff seat's verdict in the deliberation's decision row.
- Carry in-limit answers in full in relays and handoffs. Label excerpts from over-limit answers.
- Do a stopped seat's step yourself only when no seat is eligible for it.
- Keep briefs and reviews short for trivial and easy work that is not sensitive.
- Replace the sizing examples with tests. Apply the Complex, Hard and Medium tests in that order and take the first that holds. If none holds, the task is trivial if the Trivial test holds and easy otherwise.
- Put the report limit last in every brief. Count all lines, including blanks, before review. Mark `report over limit` in Reason and never ask the seat to shorten its report.
- Answer in the language of the user's latest message and use their terms.
- Check every brief for contradictions before sending it, including steps whose likely effect breaks a rule.
- Write entries before the final answer and check the summary's first line.
- In user notices, call the file under `.claude/team-records/` a work log and leave the kit's name out.
- Commit, push or open a pull request only when the user asks.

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
