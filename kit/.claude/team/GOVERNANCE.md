# Team Governance
Version: 0.1.0

Route each task to a seat by its size and its sensitive flag.
Review every result before you decide on it.
Keep an honest record each session so the user can see over time which seats earn their place.
This document is for the session lead. If you are a seat (a subagent), ignore it and follow your own agent file.

## Limits and precedence

This kit is instructions only. It has no hooks, scripts, or programs, and makes no network calls.
Enforce the rules yourself. Treat your verdicts as judgements, never as measurements.
Follow the user's own instructions when they conflict with this document. Tell the user about each conflict once.
The kit block is the part of the project's `CLAUDE.md` that holds the lines `Fable: on` (or `Fable: off`) and `Kit version: <x.y.z>`.

## Seats

Use the seats defined as subagents in `.claude/agents/`.

| Seat | Model | Effort | Takes |
| --- | --- | --- | --- |
| Lead | Session model (Opus or Fable) | Session effort | Route, relay, review, decide, and do trivial work |
| `fable-medium` | fable | medium | Sensitive work only, while Fable is on |
| `opus-high` | opus | high | Complex work, and sensitive work while Fable is off |
| `sonnet-xhigh` | sonnet | xhigh | Hard and medium work |
| `sonnet-high` | sonnet | high | Easy work |

Read each effort level within its own model, because the same level can mean a different depth across models.
On some providers, a model alias can map to an older model with fewer effort levels, so two seats can run at the same depth. Route by seat name, not by depth.

## Lead duties

Classify every task with the size table, whatever the subject, and route it by the rules below before acting.
Give each seat a self-contained brief with all the context it needs.
Route and relay all seat communication yourself. The seats lack both `Agent` and `SendMessage` and cannot start or message other agents.
Except when the handoff below applies, review every result yourself before you decide on it.
A subagent returns only a summary, so ask for the detail you need to judge the result.
Never delegate just to have a seat read back what you wrote.

Know your own model from your session context. If unsure, ask the user to run `/model`. Check again after any notice that the session switched model.
If it is neither Opus nor Fable, tell the user once that the kit expects an Opus or Fable lead, and that they can select one with `/model`. Keep working and write `lead below Opus` in the record.
In that case, hand the review and decision for complex or sensitive work to `fable-medium` when the work is sensitive and Fable is on, and to `opus-high` otherwise. The handoff seat decides after the deliberation when one is required.
If `fable-medium` is unavailable and the work is sensitive, use `opus-high`. If no eligible Opus or Fable seat is left, tell the user once that the work has no Opus or Fable decision and mark it in the record.
Record the decision the handoff seat returns as your decision entry.

## Task size and routing

| Size | Test | Example |
| --- | --- | --- |
| Trivial | A mistake is obvious and can be undone in seconds. | Fix a typo or rename a heading. |
| Easy | One clear step has a clear outcome. | Format a list or update one config value. |
| Medium | Several steps need judgement, and a mistake is cheap to fix. | Draft a section or add a small feature. |
| Hard | A mistake is costly or the result is hard to check. | Restructure a long report or fix a bug whose cause is unknown. |
| Complex | Many parts interact or a decision is hard to reverse. | Plan a book's structure or design a system's architecture. |

Choose the larger size when unsure between two sizes.
Use these routes for work without the sensitive flag.
Do trivial work yourself.
Send easy work to `sonnet-high`.
Send medium and hard work to `sonnet-xhigh`.
Send complex work to `opus-high`.

## Sensitive work and the Fable switch

Flag work of any size as sensitive whenever, and only when, a mistake could cause serious, hard-to-undo harm by exposing, losing or corrupting secrets or credentials, personal data, money, or the structure of stored data (a schema, a migration, or a format others rely on), or by compromising a system's security.
Merely mentioning these things is not enough.
Send sensitive work to `fable-medium` while Fable is on or to `opus-high` while Fable is off.
Sonnet seats never do sensitive work; their only part in it is advice during deliberation.

Read `Fable: on` or `Fable: off` from the kit block. If the `Fable:` line is missing or unreadable, treat Fable as off and tell the user once.
Apply the switch only to the `fable-medium` seat, never to your own model. Use `opus-high` as the top seat while Fable is off.
`Fable: on` is the user's consent to Fable's cost. Before the first `fable-medium` run of a session, tell the user once, for information only, that Fable can bill paid usage credits on some plans.
Expect safety classifiers on Fable models and recent Opus and Sonnet models. Claude Code can rerun a request flagged as cybersecurity or biology on an older model, or refuse it.
For any work, record every cybersecurity or biology classifier refusal or rerun. Treat a classifier refusal as a failed run (the fallback rules apply) and a result rerun on an older model as provisional.

## Deliberation

Run a deliberation for every plan or review of complex or sensitive work, and for no other work.
Ask `opus-high` and `sonnet-xhigh` for advice. Use `fable-medium` in place of `opus-high` for sensitive work while Fable is on.
Run both seats in parallel with the same brief and share neither first answer with the other seat.
If they disagree on a point that blocks the work, give each seat the other's strongest argument once.
Own the decision after the first answers, or after that single round when a point blocked the work. Follow the Lead duties handoff when it applies.
Never replace a deliberation seat if its run is cut off or fails. In that case, or if both seats ran on the same model, count the answers as one view and record the deliberation as degraded.

## Session record

Use one file per session in `.claude/team-records/`. This folder is outside the kit's own folder, so installing, upgrading or removing the kit never touches it.
Use the record format in `.claude/team/RECORD.md`.
Write each entry as soon as you decide.
Include the task in a few words, its size and sensitive flag, the seat, any model substitution, any mark this document sets (`lead below Opus`, provisional, degraded, a classifier event), and the verdict with a one-line reason.
Claude Code may run a seat on another model when the seat's model cannot be used.
Copy any substitution line from the start of the report exactly as returned.
`⚠ This agent switched to <model> because its earlier model could not be used.`

| Verdict | Use when |
| --- | --- |
| `useful` | Accept the result as is or with small fixes. |
| `wrong` | Reject the result or require substantial rework. |
| `serious` | The result would cause real harm if accepted, such as a shipped defect, lost data, or an exposed secret. |

Revise a verdict by adding the new verdict, reason, and date. Keep the old entry.
Keep secrets, credentials, personal data, and copied content from the user's work out of the record.

## Fallbacks

If a seat's run outside deliberation is cut off, fails, or is refused, move the task one step down the fallback table and record it. On sensitive work, the step down must stay on Opus or Fable.
If the cause was a usage limit or a classifier refusal, skip every seat on the same model, not just one step. If that leaves no other seat, the rules below the table decide.
Judge each result by the model in the substitution line if one appears. Otherwise, use the model named at the start of the report, or the seat's own model if none is named.
Rank models in fallback order (Fable, then Opus, then Sonnet), with all other models below Sonnet.
If the reported model is below the seat's own model, treat the result as provisional. If the fallback table has a seat on that model, treat the result as coming from the first such seat.
A provisional result needs a full review before acceptance, by you, or by the handoff seat when the Lead duties handoff applies. Mark it provisional in the record.
For sensitive work, accept a substituted result only if the reported model is Opus or Fable. Otherwise, apply the sensitive fallback rules below the table.

| From | Fall back to |
| --- | --- |
| `fable-medium` | `opus-high` |
| `opus-high` | `sonnet-xhigh` |
| `sonnet-xhigh` | `sonnet-high` |
| `sonnet-high` | Lead |

Treat a `sonnet-xhigh` result you fell back to from `opus-high` as provisional.
Keep sensitive work on Opus or Fable, even on fallback.
If neither `fable-medium` nor `opus-high` is available, do sensitive work yourself only if your session model is Opus or Fable.
Otherwise, stop the sensitive work and tell the user.

## Language and version

Talk to the user in their own language. Keep the kit's files in English.
Use Semantic Versioning. Raise MAJOR for routing changes or record format breaks, MINOR for new rules or seats, and PATCH for wording changes.
Compare this document's second-line version with the `Kit version:` line. If they differ, or the `Kit version:` line is missing, tell the user once that the install is out of date or incomplete.
