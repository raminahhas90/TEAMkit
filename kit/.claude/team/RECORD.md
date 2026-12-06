# Team record format

## File and header

Write records in the project's `.claude/team-records/`, including for a user-level install. Create the folder if it is missing. Create one file at the session's first entry. A session with no entries gets no file.
Name it `<YYYY-MM-DD>-<slug>.md`. Use 2 to 5 lowercase ASCII words that describe the session's work, joined by hyphens. If the name exists, add `-2`, `-3` and so on before `.md`.
Start with a title line, then these fields in order. Record their values as of the first entry.

- `Date:` Use `YYYY-MM-DD`.
- `Lead model:` Use the model as stated in your session context, or `unknown`.
- `Kit version:` Use the version from line 2 of the team governance document.
- `Install level:` Use `project`, `user` or `both`.
- `Fable:` Use `auto (enabled)`, `auto (disabled)`, `on`, `on (consent given)`, `on (consent refused)` or `off`. Plain `on` means the lead has yet to ask for consent. With a Fable lead, record `on (consent given)` under `on` unless the user refused consent in the conversation, in which case record `on (consent refused)`. With a Fable lead under `auto`, record `auto (enabled)`.

Whenever the lead model or Fable state changes later, add `Changed at #<n>: <field>: <new value>` using the first entry number under the new value and the field name `Lead model` or `Fable`. Place these lines in ascending entry number immediately after the last header field, before the Entries table.

## Entries

| # | Task | Size | Sensitive | Seat | Mode | Model | Marks | Verdict | Reason |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |

Number entries in order starting at 1. Add one row per seat run, except a handoff call, which gets only its decision row. Give each deliberation answer its own row and verdict. Add one row for each decision after a deliberation or a handoff. Use Mode `decision` and set Seat to the handoff seat when a handoff was made, or `lead` otherwise.
For each task the lead does itself, add a row with Seat `lead`, Mode `do` and its applicable marks. This includes work that falls back to the lead and sensitive work the lead does under Fallbacks. Skip `do` rows for the lead's own steps of running the team. Keep the `decision` rows described above.

- Size is `trivial`, `easy`, `medium`, `hard` or `complex`. Sensitive is `yes` or `no`.
- Mode is `do`, `advise`, `review` or `decision`.
- Model is set by the substitution line if it appeared, otherwise by the report's `Model:` field. Use `unknown` if neither appears, and judge that result by the seat's own model. A `lead` row uses the lead model in effect for that entry.
- Marks is `-` or a comma-separated list drawn only from `lead below Opus`, `no Opus or Fable decision`, `fallback from <seat>`, `provisional`, `degraded`, `classifier refusal` and `classifier rerun`.
- Put `lead below Opus` on every row written while the lead's model is neither Opus nor Fable. Put `degraded` on the decision row of a degraded deliberation and `no Opus or Fable decision` on the decision row it concerns.
- Verdict is `useful`, `wrong` or `serious` according to the team governance verdict table. On a decision row it is the verdict on the plan or result that was deliberated or handed off, mapped as for any seat, and it is the handoff seat's verdict when a handoff was made. Record `accept` as `useful`. Record `accept with fixes` as `useful` for small fixes and `wrong` otherwise. Record `reject` as `serious` if the table's test for `serious` holds and `wrong` otherwise.
- Use `none` if the run returned no result to judge. Give its cause in Reason, such as cut off, failed, refused or stopped.
- Give a one-line Reason. If Fallbacks assigns the result to a different seat, also name the seat that was called. If a report exceeds its limit, write `report over limit` in Reason.

Keep each cell to one line. Replace `|` with `/` in cell contents. Keep secrets, credentials, personal data and text copied from the user's work out of the record.

## Substitutions

Below the Entries table, list each substitution line exactly as the seat returned it. Prefix it with `- #<n> ` using the entry number.

## Revisions

Append revisions to this list, even in a later session. Never edit or delete an entry row. The last revision for an entry gives its current verdict.
Choose one cause. Use `seat` for a fault in the seat's work, `brief` for a fault in the lead's brief, or `routing` for a fault in the lead's size, sensitive flag or seat choice.

`- <YYYY-MM-DD> #<n>: <old verdict> -> <new verdict> (cause: seat, brief or routing). <reason>.`

## Team

| Seat | Runs | useful | wrong | serious | none | Fallbacks from |
| --- | --- | --- | --- | --- | --- | --- |

Update this table before your final answer to each user request once the session has a record. Count each entry under its recorded seat and latest verdict. Runs is the entry count. Under Fallbacks from, for each seat, name each source seat whose fallback produced one of that seat's runs, with the count, or `-`.

## Summary across sessions

When the user asks, rebuild the project's `.claude/team-records/SUMMARY.md` from every session file and replace the whole summary. Put this exact text on the first line. `These counts reflect the lead's judgement. They do not measure performance, and few runs prove little.` Put nothing before it, including a heading or blank line. Check the first line once after writing the file and correct it if it differs.
Include the date and the session files counted. For each seat, give Runs, useful, wrong, serious, none and the share of runs judged useful among runs with a verdict other than `none`. Use each entry's latest verdict. Show the share as a whole percent (for example, `67%`), or `-` when no run has a verdict other than `none`.
Alongside the per-seat table, give the same counts grouped by reported model for entries whose reported model is known and differs from the recorded seat's own model. Exclude `lead` rows from these counts.

## Example

File `2027-01-12-retry-limit-and-handbook.md`

```markdown
# Add a retry limit and plan the handbook structure
Date: 2027-01-12
Lead model: opus
Kit version: 0.6.0
Install level: project
Fable: auto (disabled)

## Entries
| # | Task | Size | Sensitive | Seat | Mode | Model | Marks | Verdict | Reason |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | Add a retry limit | medium | no | team-sonnet-xhigh | do | unknown | - | none | Cut off before a report. |
| 2 | Add a retry limit | medium | no | team-sonnet-high | do | haiku | fallback from team-sonnet-xhigh, provisional | useful | The reviewed path obeyed the limit. |
| 3 | Plan handbook structure | complex | no | team-opus-high | advise | opus | - | useful | Proposed sections by audience. |
| 4 | Plan handbook structure | complex | no | team-sonnet-xhigh | advise | sonnet | - | useful | Identified where to put shared guidance. |
| 5 | Plan handbook structure | complex | no | lead | decision | opus | - | useful | Accepted the plan: audience sections and one shared chapter. |

## Substitutions
- #2 ⚠ This agent switched to haiku because its earlier model could not be used.

## Revisions
- 2027-01-13 #2: useful -> wrong (cause: seat). The limit skipped the main retry path.

## Team
| Seat | Runs | useful | wrong | serious | none | Fallbacks from |
| --- | --- | --- | --- | --- | --- | --- |
| team-sonnet-xhigh | 2 | 1 | 0 | 0 | 1 | - |
| team-sonnet-high | 1 | 0 | 1 | 0 | 0 | team-sonnet-xhigh (1) |
| team-opus-high | 1 | 1 | 0 | 0 | 0 | - |
| lead | 1 | 1 | 0 | 0 | 0 | - |
```
