# TEAMkit
[![test](https://github.com/raminahhas90/TEAMkit/actions/workflows/test.yml/badge.svg)](https://github.com/raminahhas90/TEAMkit/actions/workflows/test.yml)

TEAMkit 0.6.0 gives Claude Code rules for sharing work. The main model in a session, called the lead, routes tasks by their size and whether they are sensitive. It can ask four named subagents, called seats, to help. The rules tell the lead when to ask two seats for independent views, what to do when a seat cannot run, and how to keep a session record.

## How it works

Claude Code loads rules in the project's `.claude/rules/` folder at the start of each session when they have no `paths` field. The governance rule guides the lead. Each seat is defined in a file in `.claude/agents/`.

| Seat | Model | Effort | Takes |
| --- | --- | --- | --- |
| Lead | Session model (Opus or Fable) | Session effort | Routes work, relays answers, reviews results, makes decisions, and keeps the session record. Does the work the fallback rules assign to it. |
| `team-fable-medium` | fable | medium | Sensitive work only, while Fable is on. |
| `team-opus-high` | opus | high | Complex work, and sensitive work while Fable is off or the Fable seat is unavailable. |
| `team-sonnet-xhigh` | sonnet | xhigh | Hard and medium work. |
| `team-sonnet-high` | sonnet | high | Trivial and easy work. |

The lead applies the Complex, Hard and Medium tests in that order and takes the first that holds. If none holds, the task is trivial if the Trivial test holds and easy otherwise. If unsure between two sizes, the lead picks the larger one.

| Size | How the lead decides |
| --- | --- |
| Complex | Many parts interact, or a decision is hard to reverse. |
| Hard | A mistake would be costly or hard to see, or the cause of a fault is unknown. |
| Medium | Several steps need judgement, and a mistake is cheap to find and fix. |
| Easy | One clear step has one checkable outcome and no choice left open. |
| Trivial | One small edit in one place has an obvious right result that can be checked at a glance. |

A task is sensitive if a mistake could cause serious, hard-to-undo harm to secrets or credentials, personal data, money, the structure of stored data, or a system's security. If unsure, the lead treats the task as sensitive. Sonnet seats can advise on sensitive work during deliberation. Doing that work is reserved for Opus or Fable.

A plan is a written approach chosen before work starts. Complex work needs one. Sensitive work needs one if it changes more than one file or rewrites stored data.

For complex or sensitive work, the lead asks `team-opus-high` and `team-sonnet-xhigh` for views in parallel on every plan review and every result review. Sensitive work without a plan goes straight to its `do` run and still gets a review deliberation. Each seat gives its first answer without seeing the other's. If a disagreement blocks the work, the lead relays the arguments for one more round. For sensitive work while Fable is on, `team-fable-medium` takes the place of `team-opus-high`. If the first deliberation requires fixes, the lead sends one fix run or revises its own plan or result. The lead then runs a second deliberation on the fixed plan or result.

Relay briefs carry the receiving seat's own first answer in full if it is within its limit. Handoff briefs carry in-limit answers in full. Both use labeled excerpts for over-limit answers.

The lead waits for every seat to return or fail before acting on a deliberation. Planned work starts only after the final decision on the plan allows it.

When a seat cannot run, the lead uses this fallback order for the work.

`team-fable-medium` → `team-opus-high` → `team-sonnet-xhigh` → `team-sonnet-high` → lead

Sensitive work stays with Opus or Fable. If neither a seat nor the lead can take the work on either model, the lead stops the sensitive work and tells you.

Only the lead starts seats and relays between them. The seats lack the `Agent` and `SendMessage` tools. Each brief starts with `Mode: do`, `Mode: advise`, or `Mode: review`. The lead records seat runs, its own tasks, and decisions in one file for the session.
Each brief ends with its report limit. The lead and seats count all lines, including blank lines. The lead counts the lines before reviewing, marks `report over limit` in Reason when needed, and never asks a seat to shorten its report.
The lead checks briefs for contradictions, including steps whose likely effect breaks a rule.

## Requirements

- A recent version of Claude Code that supports the subagent `effort` and `tools` fields.
- An account with access to Opus and Sonnet. Fable access is needed only if you want to use the Fable seat.
- For the installer, a POSIX `sh` on macOS, Linux, or Windows with Git Bash, or Windows PowerShell 5.1 or PowerShell 7. `install.sh` uses `sh` and standard POSIX utilities, such as `awk`, `cmp`, `find`, and `od`, which macOS, Linux, and Git Bash provide. `install.ps1` on macOS and Linux also uses the system `test` utility. The installers need nothing else.

## Install

Clone the release tag, then enter the downloaded folder.

```sh
git clone --branch v0.6.0 https://github.com/raminahhas90/TEAMkit.git
cd TEAMkit
```

You can also download and unpack the source archive for `v0.6.0` from [GitHub Releases](https://github.com/raminahhas90/TEAMkit/releases).

Run the installer from the clone or unpacked folder. Piping the installer from a URL is refused with exit code 2. For a project install, use an existing project folder. Choose one command below. Replace the folder placeholder with your project folder, and put the path in quotes if it contains spaces. On Windows, do not end a quoted folder path with a backslash. Write `"C:\My Project"`, not `"C:\My Project\"`.

After installing, upgrading, or uninstalling, start a new Claude Code session. Claude Code loads rule files when a session starts, so changes take effect in a new session. For a project install, start the new session in that project.

### macOS, Linux, and Windows with Git Bash

```sh
# Project level
sh install.sh <project-dir>
# User level
sh install.sh --user
```

### Windows PowerShell 5.1

Windows PowerShell 5.1 is built into Windows.

```powershell
# Project level
powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 <ProjectDir>
# User level
powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 -User
```

### PowerShell 7

These commands work on macOS and Linux. On Windows, add `-ExecutionPolicy Bypass` before `-File`.

```powershell
# Project level
pwsh -NoProfile -File install.ps1 <ProjectDir>
# User level
pwsh -NoProfile -File install.ps1 -User
```

### What gets installed

A project install writes under `<project>/.claude/`. A user-level install writes under `~/.claude/` and applies to every project on the machine. The home folder comes from `$HOME`. On Windows, `install.ps1` uses `%USERPROFILE%`. A project install takes precedence over a user-level install in that project.

- `rules/team-governance.md` and `rules/team-settings.md`
- `agents/team-fable-medium.md`, `agents/team-opus-high.md`, `agents/team-sonnet-xhigh.md`, and `agents/team-sonnet-high.md`
- `team/RECORD.md`
- `team/VERSION` and `team/pristine/`. The copies in `team/pristine/` match the kit files byte for byte and establish what the installer owns.

The installer does not touch `CLAUDE.md`, `AGENTS.md`, or `.claude/team-records/`. If a file it does not own blocks the install, it refuses and asks you to rename or move that file. The force flag does not change this.

The installer accepts a `.claude` folder that is itself a link or junction and prints a note with its destination. It refuses links below `.claude` on paths it needs to use.

The installer prints each action, such as `create`, `update`, `keep`, or `remove`, then a line such as `installed 0.6.0 <path>`. Running the same version again on an intact install reports `unchanged`.

## Upgrade, uninstall and other options

To upgrade, run the newer release's installer on the same target. It updates unmodified kit files, removes kit files dropped by the newer release, and keeps the settings file as it is.

Add an option to the same command line as the target, for example `sh install.sh <project-dir> --uninstall`. Help needs no target: use `-h` or `--help` with `install.sh`, or `-h` or `-Help` with `install.ps1`.

| Option | `install.sh` | `install.ps1` |
| --- | --- | --- |
| Use your home folder | `--user` | `-User` |
| Uninstall | `--uninstall` | `-Uninstall` |
| Replace or remove edited kit files, or allow a downgrade | `--force` | `-Force` |
| Preview the actions | `--dry-run` | `-DryRun` |
| Show help | `-h` or `--help` | `-h` or `-Help` |

A dry run prints `would ...` lines for changes and `keep` lines for files it would leave as they are, and writes nothing.

An edit to an installed kit file other than the settings file counts as a modification. Install, upgrade, and uninstall stop and list modified files. Restore each one from `.claude/team/pristine/` at the same relative path under the install folder, or use the force flag to overwrite or remove your edit.

Installing an older version over a newer one requires the force flag. The installer then reports `downgraded`.

Uninstall removes all files the installer owns. It prints the Fable value it removed from the settings file. It keeps your other files, including `.claude/team-records/`, and removes only folders it has emptied.

If `team/VERSION` exists but `team/pristine/` is missing, the installer reports a damaged installation and lists the files to delete. An installed file that is missing while its ownership copy is present can be repaired by running the installer again.

| Exit code | Meaning |
| --- | --- |
| 0 | Success. |
| 1 | Refusal. The installer writes nothing and tells you why it stopped and, for most refusals, what to do. |
| 2 | A usage or kit error. |
| 3 | An input or output error, or a path changed during the run. |

If an install, upgrade or uninstall stops with exit code 3, fix the cause it names and run the same command again. If it reports `Changed during the run`, just run the same command again. The rerun completes the interrupted run, or stops and names the file that blocks it (for example a file another program created at a kit path meanwhile).

For a manual install, copy the contents of `kit/.claude/` into the project's `.claude/` or `~/.claude/`. A manual copy has no `team/VERSION` or `team/pristine/`. The installer refuses to manage the copied files until you delete them.

## The Fable switch

The setting is the line `Fable: auto` in `.claude/rules/team-settings.md` for the active install. The lead uses `auto` if the line is missing, appears more than once, or has an invalid value.

- `auto` is the default. It enables `team-fable-medium` only while the lead runs on a Fable model.
- `on` enables the seat. If you have not given consent yet, the lead asks once before using the seat. The setting may come from a cloned repository.
- `off` disables the seat even if the lead runs on Fable. `team-opus-high` is then the top seat.

Consent comes only from your words in the conversation or from your choosing a Fable model as the lead. Upgrades keep the switch as set.

No Claude plan uses a Fable model by default. Depending on your plan and seat tier, Fable use can be charged to usage credits outside the plan's included limits. See the [Claude Code model settings](https://code.claude.com/docs/en/model-config).

## The session record

At the first entry, the lead creates one Markdown file for the session. It is named `<YYYY-MM-DD>-<slug>.md` and goes in the project's `.claude/team-records/`, even with a user-level install. The lead uses the format in the project's `.claude/team/RECORD.md` or in `~/.claude/team/RECORD.md` for a user-level install alone.

The header gives the date, lead model, kit version, install level, and Fable state. Each seat run other than a handoff and each task the lead does itself gets a row with a few words about the task, its size, whether it is sensitive, the seat, mode, model, and marks, plus a verdict with a one-line reason. The lead records a handoff in its deliberation's decision row and uses the handoff seat's verdict. The file also lists model substitutions, dated revisions, and a per-seat Team table.

The verdict labels are `useful`, `wrong`, `serious`, and `none`. The lead assigns them by judgement, without measuring performance. The rules tell the lead to keep secrets, credentials, personal data, and copied content from your work out of the record.

On request, the lead rebuilds `.claude/team-records/SUMMARY.md` across sessions. You can commit your records or add them to `.gitignore`. The installer leaves both the record folder and `.gitignore` alone.

If the lead says it added a file under `.claude/team-records/`, it calls it a work log and leaves the kit's name out.

## What TEAMkit does not do, and its limits

- TEAMkit adds only instructions. Routing depends on the lead and seats following those instructions, so a session can deviate. The kit has no hooks, scripts, programs, or network calls of its own during a session. This version uses no API keys or external providers of its own.
- In `advise` and `review` modes, instructions tell seats to change nothing. Their tools can still write.
- A seat gets only the tools listed in its file. Those tools are Read, Grep, Glob, LSP, Edit, Write, Bash, PowerShell, NotebookEdit, WebFetch, WebSearch, Skill, ToolSearch, and SubagentHandback. Your MCP tools are left out by default. To add them from a server, put `mcp__<server>__*` on that seat's `tools:` line. This counts as a modified kit file.
- A seat reports its own `Model:` line. That line is the seat's own statement, which the lead cannot check. Claude Code may run the seat on another model if its configured model cannot be used. The report then starts with a fixed warning line that the lead copies into the record.
- Model aliases depend on the provider. On some providers, `sonnet` or `opus` maps to an older model with fewer effort levels.
- With `auto`, the Fable seat stays off if the lead cannot identify its own model. Use `/model` to see the model.
- Each session loads the whole governance file.
- Deliberation normally uses two seats and runs at most twice per plan or result. If the first requires fixes, the second follows one fix run or the lead's own fixes to its plan or result. If the second still requires fixes or raises new findings that require fixes, the lead stops and shares the plan or result as it stands with the open items. You then decide what to do, for example, whether to go ahead with the open items or stop. If the two seats disagree on a point that blocks the work, the lead asks each seat to respond once more to the other's argument. These calls increase usage for complex or sensitive work.
- A complex or sensitive result needs its review deliberation before the lead can report it as finished. If the limit stops the work first, the lead says that the review is still owed.
- If the lead runs on a model other than Opus or Fable, it warns you. For complex or sensitive work, when an eligible Opus or Fable seat is available, it makes one handoff call after each deliberation. The handoff call counts separately. For complex non-sensitive work, a fresh `team-opus-high` call may decide on work from `team-opus-high`.
- For a project install, start Claude Code in the project folder you chose. The installer allows `.claude` itself to be a link. The Claude Code docs say that a rule file linked from outside the working directory does not load until you approve external imports for the project. Whether Claude Code treats a linked `.claude` folder the same way is neither documented nor tested here. If the kit's rules do not load, uninstall the kit and remove only the `.claude` link itself. From the project folder, run `rm .claude` in `sh` on macOS or Linux, or `(Get-Item -LiteralPath .claude -Force).Delete()` in PowerShell on any OS. If you use Git Bash on Windows, use the PowerShell command. Do not add a trailing slash: `rm .claude/` fails and removes nothing, and adding `-r` would delete the files in the folder it points to. These commands leave the folder the link points to in place. The PowerShell command also removes a junction and fails on a non-empty real folder. Never use `rm -r`, `rmdir /s` or `Remove-Item -Recurse` on a linked `.claude` because they can delete files in the folder it points to. Create a real `.claude` folder in your project and copy into it any of your own files you want to keep from the linked folder, such as your settings, agents, and records. Then install the kit again. `--setting-sources` skips project rules when it excludes `project`.
- If you install at both levels, Claude Code loads the governance rule twice and the lead follows the project copy.

## Versioning

In `0.x`, a MINOR release may change routing or the record format. Each such change is listed in the [changelog](CHANGELOG.md). Records already written keep their `Kit version:` line, and the installer never rewrites them. Version 1.0.0 is planned after real use.

## Verify a release

Starting with `v0.5.0`, each release tag and the commit it points to are signed with the SSH ed25519 key of Rami Nahhas, GitHub account `raminahhas90`. GitHub shows these signatures as Verified.

To verify locally, you need Git 2.34 or later and an OpenSSH `ssh-keygen` that supports `-Y verify` and `-Y find-principals`. First, put this line in a file named `allowed_signers`.

```text
265459485+raminahhas90@users.noreply.github.com namespaces="git" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIABQQhThGno6MgZXwvGBih8o83caZ65eUnVq0BbRbecn
```

Next, compare the key in that line with the [account's SSH signing keys](https://api.github.com/users/raminahhas90/ssh_signing_keys).

Its fingerprint is `SHA256:k7gevT9sOexHmKoj3vmrW2x79XVY8A9iEaPSFSLx54o`. To check it, save the part of that line that starts with `ssh-ed25519` in a file, run this command with that file's path, and compare the output with this fingerprint.

```sh
ssh-keygen -lf "<path-to-public-key>"
```

The commands below need a Git clone because a source archive has no tags or signatures to check. Run them from inside the clone and give `git config gpg.ssh.allowedSignersFile` the absolute path to the `allowed_signers` file.

```sh
git config gpg.ssh.allowedSignersFile "<absolute-path-to-allowed_signers>"
git verify-tag v0.6.0
git verify-commit "v0.6.0^{commit}"
```

Both verification commands should report `Good "git" signature`.

## Security

Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to contribute.

## License

TEAMkit is released under the [MIT License](LICENSE).

TEAMkit is an independent project and has no affiliation with or endorsement from Anthropic. Claude, Claude Code, Opus, Sonnet and Fable are names of Anthropic's products.
