# Contributing

Issues and pull requests are welcome. Write in English. Keep personal data and details specific to any one user or project out of contributions.

The files users install are in `kit/`. The two installers implement the same design in two languages. Change both installers together.

Both installer suites must pass. CI runs them on Linux, macOS, and Windows.

```sh
sh tests/test.sh
```

With PowerShell 7 on macOS or Linux, run the PowerShell suite using this command.

```powershell
pwsh -NoProfile -File tests/test.ps1
```

With PowerShell 7 on Windows, run the PowerShell suite using this command.

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tests/test.ps1
```

With Windows PowerShell 5.1, run the PowerShell suite using this command.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/test.ps1
```

Follow the version rule in the governance file. Before 1.0.0, raise MINOR for every change except wording changes, which raise PATCH. Set the kit version on line 2 of `kit/.claude/rules/team-governance.md`. Both installers read the version from that line only. At a release, also update the version written in `README.md`, `CHANGELOG.md`, and the example in `kit/.claude/team/RECORD.md`.

Contributions are under the [MIT License](LICENSE).
