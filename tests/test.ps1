# Run the installer properties in isolated projects using the root and next kits.
# Installer children use test homes. Unix keeps PowerShell state out. Windows allows only paths from empty-script runs.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$hostExe = (Get-Process -Id $PID).Path
$windows = [IO.Path]::DirectorySeparatorChar -eq '\'
$encoding = [Text.Encoding]::GetEncoding(28591)
$document = 'rules/team-governance.md'
$settings = 'rules/team-settings.md'
$agent = 'agents/team-sonnet-high.md'
$record = 'team-records/2026-01-01-example.md'
$userBytes = [byte[]](85, 115, 101, 114, 32, 195, 169, 13, 10, 76, 97, 115, 116, 32, 108, 105, 110, 101)

function New-Directory($path) {
    [void][IO.Directory]::CreateDirectory($path)
}
function Write-Bytes($path, [byte[]]$bytes) {
    New-Directory ([IO.Path]::GetDirectoryName($path))
    [IO.File]::WriteAllBytes($path, $bytes)
}
function Write-Fixture($path) {
    Write-Bytes $path $userBytes
}
function Write-Latin1($path, $text) {
    Write-Bytes $path ($encoding.GetBytes($text))
}
function Read-Latin1($path) {
    $encoding.GetString([IO.File]::ReadAllBytes($path))
}
function Copy-Tree($source, $destination) {
    New-Directory $destination
    foreach ($entry in (Get-ChildItem -LiteralPath $source -Force)) {
        $path = Join-Path $destination $entry.Name
        if ($entry.PSIsContainer) { Copy-Tree $entry.FullName $path }
        else { [IO.File]::Copy($entry.FullName, $path) }
    }
}
function Assert-Bytes($path, [byte[]]$expected) {
    $actual = [IO.File]::ReadAllBytes($path)
    if ($actual.Length -ne $expected.Length) { throw "Different file length at $path" }
    for ($i = 0; $i -lt $actual.Length; $i++) {
        if ($actual[$i] -ne $expected[$i]) { throw "Different byte at offset $i in $path" }
    }
}
function Assert-File($path, $expected) {
    Assert-Bytes $path ([IO.File]::ReadAllBytes($expected))
}
function Assert-Paths($actual, $expected, $path) {
    [Array]::Sort($actual, [StringComparer]::Ordinal)
    [Array]::Sort($expected, [StringComparer]::Ordinal)
    $message = $null
    if ($actual.Count -ne $expected.Count) {
        $message = "Different entry count in $path"
    } else {
        for ($i = 0; $i -lt $actual.Count; $i++) {
            if (-not [string]::Equals($actual[$i], $expected[$i], [StringComparison]::Ordinal)) {
                $message = "Different entries in $path"
                break
            }
        }
    }
    if ($null -eq $message) { return }

    $actualSet = [Collections.Generic.HashSet[string]]::new($actual, [StringComparer]::Ordinal)
    $expectedSet = [Collections.Generic.HashSet[string]]::new($expected, [StringComparer]::Ordinal)
    $onlyActual = @($actual | Where-Object { -not $expectedSet.Contains($_) } | Select-Object -First 10)
    $onlyExpected = @($expected | Where-Object { -not $actualSet.Contains($_) } | Select-Object -First 10)
    throw "$message. Only in actual [$($onlyActual -join ', ')]. Only in expected [$($onlyExpected -join ', ')]."
}
function Assert-Tree($path, $expected, [string[]]$allowed = @()) {
    if (-not [IO.Directory]::Exists($path)) { throw "Missing directory $path" }
    [string[]]$actualPaths = @(Get-ChildItem -LiteralPath $path -Recurse -Force | ForEach-Object {
        $_.FullName.Substring($path.Length + 1)
    })
    [string[]]$expectedPaths = @(Get-ChildItem -LiteralPath $expected -Recurse -Force | ForEach-Object {
        $_.FullName.Substring($expected.Length + 1)
    })
    if ($allowed.Count -gt 0) {
        $allowedSet = [Collections.Generic.HashSet[string]]::new($allowed, [StringComparer]::Ordinal)
        $expectedSet = [Collections.Generic.HashSet[string]]::new($expectedPaths, [StringComparer]::Ordinal)
        $actualPaths = @($actualPaths | Where-Object { -not $allowedSet.Contains($_) -or $expectedSet.Contains($_) })
    }
    Assert-Paths $actualPaths $expectedPaths $path
    foreach ($relative in $expectedPaths) {
        $actualEntry = Join-Path $path $relative
        $expectedEntry = Join-Path $expected $relative
        if ([IO.Directory]::Exists($expectedEntry)) {
            if (-not [IO.Directory]::Exists($actualEntry)) { throw "Missing directory $actualEntry" }
        } else { Assert-File $actualEntry $expectedEntry }
    }
}
function Assert-Absent($path) {
    if (Test-Path -LiteralPath $path) { throw "Unexpected path $path" }
}
function Invoke-ChildHost($childHome, $stateRoot, $scriptFile, [string[]]$arguments = @()) {
    $homeVariable = 'HOME'
    if ($windows) {
        $homeVariable = 'USERPROFILE'
    }
    $childEnvironment = @{}
    # On Windows both hosts resolve their state from USERPROFILE regardless of XDG_*.
    if (-not $windows) {
        $childEnvironment = @{
            XDG_CACHE_HOME = Join-Path $stateRoot 'cache'
            XDG_DATA_HOME = Join-Path $stateRoot 'data'
            XDG_CONFIG_HOME = Join-Path $stateRoot 'config'
        }
        foreach ($path in $childEnvironment.Values) { New-Directory $path }
    }
    $childEnvironment[$homeVariable] = $childHome
    $savedEnvironment = @{}
    try {
        foreach ($name in $childEnvironment.Keys) {
            $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
            [Environment]::SetEnvironmentVariable($name, $childEnvironment[$name], 'Process')
        }
        $ErrorActionPreference = 'Continue'
        $PSNativeCommandUseErrorActionPreference = $false
        $output = @(& $hostExe -NoProfile -ExecutionPolicy Bypass -File $scriptFile @arguments 2>&1 |
            ForEach-Object { $_.ToString() })
        return @{ Output = $output; ExitCode = $LASTEXITCODE }
    } finally {
        foreach ($name in $savedEnvironment.Keys) {
            $value = $savedEnvironment[$name]
            if ($null -eq $value) { $value = [NullString]::Value }
            [Environment]::SetEnvironmentVariable($name, $value, 'Process')
        }
    }
}
# List the exact paths a bare child of this host creates in an empty home.
# Home comparisons tolerate only these paths, and the list never includes .claude or anything under it.
# On Unix the list must be empty because XDG_* keeps host state outside the home.
function Get-HostStatePaths {
    $controlDir = Join-Path ([IO.Path]::GetTempPath()) ('team-kit-host-' + [guid]::NewGuid().ToString('N'))
    $controlHome = Join-Path $controlDir 'home'
    $stateRoot = Join-Path $controlDir 'host state'
    $workDir = Join-Path $controlDir 'cwd'
    $scriptFile = Join-Path $controlDir 'empty.ps1'
    try {
        New-Directory $controlHome
        New-Directory $stateRoot
        New-Directory $workDir
        [IO.File]::WriteAllText($scriptFile, '')
        Push-Location -LiteralPath $workDir
        try {
            $child = Invoke-ChildHost $controlHome $stateRoot $scriptFile
            if ($child.ExitCode -ne 0) {
                throw "Host state probe exited with $($child.ExitCode). $($child.Output -join ' ')"
            }
            $claudePrefix = '.claude' + [IO.Path]::DirectorySeparatorChar
            foreach ($entry in (Get-ChildItem -LiteralPath $controlHome -Recurse -Force)) {
                $relative = $entry.FullName.Substring($controlHome.Length + 1)
                if ($relative -ieq '.claude' -or
                    $relative.StartsWith($claudePrefix, [StringComparison]::OrdinalIgnoreCase)) {
                    throw "Host state probe wrote to $relative"
                }
                $relative
            }
        } finally { Pop-Location }
    } finally {
        if ([IO.Directory]::Exists($controlDir)) { [IO.Directory]::Delete($controlDir, $true) }
    }
}
function Run-Installer($expectedExit, $installer, [string[]]$arguments = @()) {
    Push-Location -LiteralPath $runDir
    try {
        $child = Invoke-ChildHost $testHome $hostStateRoot (Join-Path $installer 'install.ps1') $arguments
        $script:installerOutput = $child.Output
        $actualExit = $child.ExitCode
    } finally {
        Pop-Location
    }
    if ($actualExit -ne $expectedExit) {
        throw "Expected exit $expectedExit, got $actualExit for $arguments. $($installerOutput -join ' ')"
    }
}
function Assert-NoWrites {
    if ($installerOutput -cmatch '^(create|update|remove) ') { throw 'Installer reported a write' }
}
function Assert-DryActions($summaryVerb) {
    if (-not ($installerOutput -cmatch '^would (create|update|remove) ')) { throw 'No dry-run action printed' }
    if (-not ($installerOutput -cmatch "^would $summaryVerb ")) { throw 'Dry-run summary missing' }
    Assert-NoWrites
}
function Get-Version($installer) {
    $text = Read-Latin1 (Join-Path $installer "kit/.claude/$document")
    $match = [regex]::Match($text, '\A[^\n]*\nVersion: ([0-9]+\.[0-9]+\.[0-9]+)\r?(?:\n|\z)')
    if (-not $match.Success) { throw "Missing document version in $installer" }
    $match.Groups[1].Value
}
function Assert-Version($path, $installer) {
    Assert-Bytes (Join-Path $path '.claude/team/VERSION') ($encoding.GetBytes("$(Get-Version $installer)`n"))
}
function Assert-Install($path, $installer, [switch]$UserHome) {
    $expected = Join-Path $caseDir 'expected'
    $kit = Join-Path $installer 'kit/.claude'
    Copy-Tree $kit (Join-Path $expected '.claude')
    Copy-Tree $kit (Join-Path $expected '.claude/team/pristine')
    Write-Latin1 (Join-Path $expected '.claude/team/VERSION') "$(Get-Version $installer)`n"
    if ($UserHome) {
        Assert-Tree $path $expected $hostStatePaths
    } else { Assert-Tree $path $expected }
}
function Set-FableOff($path) {
    $liveSettings = Join-Path $path ".claude/$settings"
    $text = Read-Latin1 $liveSettings
    if ($text -cnotmatch '(?m)^Fable: ') { throw 'Fable setting is missing' }
    Write-Latin1 $liveSettings ($text -creplace '(?m)^Fable: [^\r\n]*', 'Fable: off')
    [IO.File]::Copy($liveSettings, (Join-Path $caseDir 'settings'))
}
function New-KitCopy($name = 'next [a] repo') {
    $next = Join-Path $caseDir $name
    New-Directory $next
    foreach ($scriptFile in @('install.sh', 'install.ps1')) {
        [IO.File]::Copy((Join-Path $repo $scriptFile), (Join-Path $next $scriptFile))
    }
    Copy-Tree (Join-Path $repo 'kit') (Join-Path $next 'kit')
    $next
}
function Set-ReadOnlyFiles($files) {
    try {
        foreach ($file in $files) { $file.IsReadOnly = $true }
    } catch [IO.IOException], [UnauthorizedAccessException], [NotSupportedException] { return $false }
    foreach ($file in $files) {
        if (-not ([IO.File]::GetAttributes($file.FullName) -band [IO.FileAttributes]::ReadOnly)) { return $false }
    }
    return $true
}
function New-Next {
    $next = New-KitCopy
    $major = (Get-Version $repo).Split('.')[0]
    $nextVersion = "1$major.0.0"
    $nextDocument = Join-Path $next "kit/.claude/$document"
    $text = Read-Latin1 $nextDocument
    $text = [regex]::Replace($text, '\A([^\r\n]*)(\r?\n)Version: [0-9.]+', "`${1} (next)`${2}Version: $nextVersion")
    Write-Latin1 $nextDocument $text
    [IO.File]::Delete((Join-Path $next 'kit/.claude/team/RECORD.md'))
    Write-Latin1 (Join-Path $next 'kit/.claude/team/EXTRA.md') "# Extra`n"
    $next
}
function Set-InterruptedInstall($path) {
    Run-Installer 0 $repo @($path)
    [IO.File]::Delete((Join-Path $path '.claude/team/VERSION'))
    $kit = Join-Path $repo 'kit/.claude'
    foreach ($file in (Get-ChildItem -LiteralPath $kit -Recurse -File -Force)) {
        $relative = $file.FullName.Substring($kit.Length + 1)
        [IO.File]::Delete((Join-Path $path ".claude/$relative"))
    }
}
function Set-InterruptedUpgrade($path, $next) {
    Run-Installer 0 $repo @($path)
    foreach ($relative in @($document, $agent)) {
        [IO.File]::Copy((Join-Path $next "kit/.claude/$relative"), (Join-Path $path ".claude/$relative"), $true)
    }
}
function Save-RepoSnapshot {
    $repoClaude = Join-Path $repo '.claude'
    if ([IO.Directory]::Exists($repoClaude)) { Copy-Tree $repoClaude $before }
    Get-ChildItem -LiteralPath $repo -Force -Name
}
function Assert-RepoSnapshot($repoEntries) {
    $repoClaude = Join-Path $repo '.claude'
    Assert-Paths ([string[]]@(Get-ChildItem -LiteralPath $repo -Force -Name)) $repoEntries $repo
    if ([IO.Directory]::Exists($before)) { Assert-Tree $repoClaude $before }
    else { Assert-Absent $repoClaude }
}
function Assert-Usage([string[]]$arguments = @()) {
    Run-Installer 2 $repo $arguments
    Assert-Tree $project $empty
    Assert-Tree $testHome $empty $hostStatePaths
    Assert-Tree $runDir $empty
    Assert-Absent $missing
    Assert-RepoSnapshot $repoEntries
}
# Write a user file into the test home, then return the path to a copy of the home.
function New-HomeSnapshot {
    $snapshot = Join-Path $caseDir 'before-home'
    Write-Fixture (Join-Path $testHome 'notes.md')
    Copy-Tree $testHome $snapshot
    $snapshot
}
function New-DirectoryLink($link, $destination, $relativeTargetParts) {
    $linkTypes = 'SymbolicLink', 'Junction'
    $linkFolder = [IO.Path]::GetDirectoryName($link)
    if ($relativeTargetParts) {
        if ([IO.Directory].GetMethod('CreateSymbolicLink')) {
            $relativeTarget = $relativeTargetParts -join [IO.Path]::DirectorySeparatorChar
            $created = $null
            try {
                $created = [IO.Directory]::CreateSymbolicLink($link, $relativeTarget)
                if ([IO.Directory]::Exists($link) -and $created.LinkTarget) {
                    $targetPath = [IO.Path]::GetFullPath([IO.Path]::Combine($linkFolder, $created.LinkTarget))
                    $comparison = [StringComparison]::Ordinal
                    if ($windows) { $comparison = [StringComparison]::OrdinalIgnoreCase }
                    if ([string]::Equals($targetPath, [IO.Path]::GetFullPath($destination), $comparison)) {
                        return 'SymbolicLink'
                    }
                }
            } catch { } # Fall back when symbolic link creation or validation fails.
            if ($created) {
                try { $created.Delete() } catch { }
            }
        }
        if ($windows) { $linkTypes = @('Junction') }
    }
    Push-Location -LiteralPath $linkFolder
    try {
        foreach ($itemType in $linkTypes) {
            if ($itemType -eq 'Junction' -and -not $windows) { break }
            try { [void](New-Item -Path ([IO.Path]::GetFileName($link)) -ItemType $itemType -Target $destination) }
            catch { } # Check the resulting item even when creation reports an error.
            $linkType = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue |
                Select-Object -ExpandProperty LinkType
            if ($linkType -in $linkTypes) { return $linkType }
        }
    } finally { Pop-Location }
}
function Remove-DirectoryLink($link) {
    $linkType = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty LinkType
    if ($linkType -in 'SymbolicLink', 'Junction') { (Get-Item -LiteralPath $link -Force).Delete() }
}

function Test-Case($id) {
    switch ($id) {
        'C01' {
            Run-Installer 0 $repo @($project)
            Assert-Install $project $repo
        }
        'C02' {
            Run-Installer 0 $repo @($project)
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project)
            Assert-NoWrites
            if (-not ($installerOutput -cmatch '^unchanged ')) { throw 'Second install did not report unchanged' }
            Assert-Tree $project $before
        }
        'C03' {
            Run-Installer 0 $repo @($project)
            Run-Installer 0 $repo @($project, '-Uninstall')
            Assert-Tree $project $empty
        }
        'C04' {
            $userFiles = @('CLAUDE.md', 'AGENTS.md', '.claude/settings.json', '.claude/agents/my-agent.md', '.claude/rules/mine.md')
            foreach ($relative in $userFiles) { Write-Fixture (Join-Path $project $relative) }
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project)
            foreach ($relative in $userFiles) { Assert-File (Join-Path $project $relative) (Join-Path $before $relative) }
            Run-Installer 0 $repo @($project, '-Uninstall')
            Assert-Tree $project $before
        }
        'C05' {
            Write-Fixture (Join-Path $project '.claude/agents/team-opus-high.md')
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            if ($installerOutput -cnotcontains 'Rename or move your file, then run again.') { throw 'Foreign-path remedy missing' }
            Assert-Tree $project $before
            Run-Installer 1 $repo @($project, '-Force')
            Assert-Tree $project $before
        }
        'C06' {
            Run-Installer 0 $repo @($project)
            $liveDocument = Join-Path $project ".claude/$document"
            Write-Fixture $liveDocument
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            $pristine = Join-Path $project '.claude/team/pristine'
            $remedy = 'Run with --force / -Force to overwrite or remove them, or restore them from ' +
                "$pristine$([IO.Path]::DirectorySeparatorChar)."
            if ($installerOutput -cnotcontains $remedy) { throw 'Modified-file remedy missing' }
            Assert-Tree $project $before
            Run-Installer 0 $repo @($project, '-Force', '-DryRun')
            if ($installerOutput -cnotcontains "would update $liveDocument (modified)") { throw 'Dry-run update did not report a modification' }
            Assert-NoWrites
            Assert-Tree $project $before
            Run-Installer 0 $repo @($project, '-Force')
            Assert-File $liveDocument (Join-Path $repo "kit/.claude/$document")
            Write-Fixture $liveDocument
            Run-Installer 1 $repo @($project, '-Uninstall')
            Assert-Tree $project $before
            Run-Installer 0 $repo @($project, '-Uninstall', '-Force')
            if ($installerOutput -cnotcontains "remove $liveDocument (modified)") { throw 'Forced removal did not report a modification' }
            Assert-Tree $project $empty
        }
        'C07' {
            Run-Installer 0 $repo @($project)
            Set-FableOff $project
            Run-Installer 0 $repo @($project)
            Assert-File (Join-Path $project ".claude/$settings") (Join-Path $caseDir 'settings')
            Run-Installer 0 $repo @($project, '-Uninstall')
            if (-not ($installerOutput -cmatch '^remove .*team-settings\.md \(Fable: off\)$')) { throw 'Removed settings did not report Fable: off' }
            $liveSettings = Join-Path $project ".claude/$settings"
            Assert-Absent $liveSettings
            Run-Installer 0 $repo @($project)
            [IO.File]::AppendAllText($liveSettings, "`nFable: on`n", $encoding)
            Run-Installer 0 $repo @($project, '-Uninstall')
            if ($installerOutput -cnotcontains "remove $liveSettings (Fable: unreadable)") { throw 'Duplicate Fable lines were not reported as unreadable' }
            Assert-Absent $liveSettings
        }
        'C08' {
            $next = New-Next
            Run-Installer 0 $repo @($project)
            Set-FableOff $project
            Run-Installer 0 $next @($project)
            Assert-File (Join-Path $project ".claude/$document") (Join-Path $next "kit/.claude/$document")
            Assert-Absent (Join-Path $project '.claude/team/RECORD.md')
            Assert-Absent (Join-Path $project '.claude/team/pristine/team/RECORD.md')
            Assert-File (Join-Path $project '.claude/team/EXTRA.md') (Join-Path $next 'kit/.claude/team/EXTRA.md')
            Assert-Version $project $next
            Assert-File (Join-Path $project ".claude/$settings") (Join-Path $caseDir 'settings')
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            Assert-Tree $project $before
            Run-Installer 0 $repo @($project, '-Force')
            if (-not ($installerOutput -cmatch '^downgraded ')) { throw 'Forced downgrade summary missing' }
            Assert-Version $project $repo
        }
        'C09' {
            $next = New-Next
            $liveRecord = Join-Path $project ".claude/$record"
            Write-Fixture $liveRecord
            Write-Fixture (Join-Path $before ".claude/$record")
            Run-Installer 0 $repo @($project)
            Assert-Bytes $liveRecord $userBytes
            [IO.File]::Delete((Join-Path $project ".claude/$agent"))
            Run-Installer 0 $repo @($project)
            Assert-Bytes $liveRecord $userBytes
            Run-Installer 0 $next @($project)
            Assert-Bytes $liveRecord $userBytes
            Run-Installer 0 $next @($project, '-Uninstall')
            Assert-Tree $project $before
        }
        'C10' {
            $next = New-Next
            Run-Installer 0 $repo @($project, '-DryRun')
            Assert-DryActions install
            Assert-Tree $project $empty
            Run-Installer 0 $repo @($project)
            $beforeUpgrade = Join-Path $caseDir 'before-upgrade'
            Copy-Tree $project $beforeUpgrade
            Run-Installer 0 $next @($project, '-DryRun')
            Assert-DryActions upgrade
            Assert-Tree $project $beforeUpgrade
            [IO.File]::Delete((Join-Path $project ".claude/$agent"))
            $beforeRepair = Join-Path $caseDir 'before-repair'
            Copy-Tree $project $beforeRepair
            Run-Installer 0 $repo @($project, '-DryRun')
            Assert-DryActions repair
            Assert-Tree $project $beforeRepair
            Run-Installer 0 $repo @($project)
            Write-Fixture (Join-Path $project ".claude/$document")
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project, '-Uninstall', '-DryRun')
            Assert-Tree $project $before
        }
        'C11' {
            $testHome = $project
            $homeClaude = Join-Path $testHome '.claude'
            Run-Installer 0 $repo @('-User')
            if ($installerOutput -cnotcontains "Records are written to each project's .claude/team-records/ and are yours to commit or ignore.") { throw 'User-level records note missing' }
            Assert-Install $testHome $repo -UserHome
            Copy-Tree $homeClaude $before
            Run-Installer 0 $repo @('-User')
            Assert-NoWrites
            Assert-Tree $homeClaude $before
            Run-Installer 0 $repo @('-User', '-Uninstall')
            Assert-Absent $homeClaude
            Assert-Tree $testHome $empty $hostStatePaths
        }
        'C12' {
            [string[]]$repoEntries = @(Save-RepoSnapshot)
            $missing = Join-Path $caseDir 'missing [a] project'
            Assert-Usage
            Assert-Usage @('-User', $project)
            Assert-Usage @($missing)
            Assert-Usage @($project, '-Unknown')
            Assert-Usage @($repo)
        }
        'C13' {
            Run-Installer 0 $repo @($project)
            [IO.Directory]::Delete((Join-Path $project '.claude/team/pristine'), $true)
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            if (-not ($installerOutput -cmatch '^Note your Fable: value in .*team-settings\.md, then delete ')) { throw 'Damaged-installation remedy missing' }
            Assert-Tree $project $before
            Run-Installer 1 $repo @($project, '-Uninstall')
            Assert-Tree $project $before
        }
        'C14' {
            Run-Installer 0 $repo @($project)
            $liveAgent = Join-Path $project ".claude/$agent"
            [IO.File]::Delete($liveAgent)
            Run-Installer 0 $repo @($project)
            Assert-File $liveAgent (Join-Path $repo "kit/.claude/$agent")
        }
        'C15' {
            Write-Fixture (Join-Path $project '.claude/agents/my-agent.md')
            Write-Fixture (Join-Path $project '.claude/rules/mine.md')
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project)
            Run-Installer 0 $repo @($project, '-Uninstall')
            Assert-Tree $project $before
        }
        'C16' {
            $other = Join-Path $caseDir 'other [a] project'
            New-Directory $other
            Set-InterruptedInstall $project
            Run-Installer 0 $repo @($project)
            Assert-Install $project $repo
            Set-InterruptedInstall $other
            Run-Installer 0 $repo @($other, '-Uninstall')
            Assert-Tree $other $empty
        }
        'C17' {
            $next = New-Next
            $nextAgent = Join-Path $next "kit/.claude/$agent"
            Write-Latin1 $nextAgent "$(Read-Latin1 $nextAgent)`nNext agent revision.`n"
            $other = Join-Path $caseDir 'other [a] project'
            $clean = Join-Path $caseDir 'clean [a] project'
            New-Directory $other
            New-Directory $clean
            Set-InterruptedUpgrade $project $next
            Run-Installer 0 $next @($project)
            Run-Installer 0 $next @($clean)
            Assert-Tree $project $clean
            Set-InterruptedUpgrade $other $next
            Run-Installer 0 $next @($other, '-Uninstall')
            Assert-Tree $other $empty
        }
        'C18' {
            Run-Installer 0 $repo @($project)
            Run-Installer 0 $repo @($project, '-Uninstall')
            if ($installerOutput -cmatch '^Records were kept ') { throw 'Records note printed without records' }
            Run-Installer 0 $repo @($project)
            New-Directory (Join-Path $project '.claude/team-records')
            Run-Installer 0 $repo @($project, '-Uninstall')
            if (-not ($installerOutput -cmatch '^Records were kept ')) { throw 'Records note missing' }
        }
        'C19' {
            $PSNativeCommandUseErrorActionPreference = $false
            if (-not $windows) {
                $uid = & id -u
                if ($LASTEXITCODE -ne 0) { throw 'Could not determine effective user ID' }
                if ($uid -eq '0') { return 'skip' }
                $unixTest = Get-Command test -CommandType Application -TotalCount 1 -ErrorAction SilentlyContinue
                if (-not $unixTest) { return 'skip' }
            }
            Run-Installer 0 $repo @($project)
            $liveDocument = Join-Path $project ".claude/$document"
            Write-Fixture $liveDocument
            $lock = $null
            $rules = Split-Path -Parent $liveDocument
            $sealed = $false
            try {
                if ($windows) {
                    try { $lock = [IO.File]::Open($liveDocument, 'Open', 'ReadWrite', 'None') } catch { return 'skip' }
                    try { [IO.File]::OpenRead($liveDocument).Dispose(); return 'skip' }
                    catch [IO.IOException] {
                        if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 32) { return 'skip' }
                    }
                } else {
                    & chmod a-w $rules
                    if ($LASTEXITCODE -ne 0) { return 'skip' }
                    $sealed = $true
                    & $unixTest.Source -w $rules
                    if ($LASTEXITCODE -ne 1) { return 'skip' }
                }
                Run-Installer 3 $repo @($project, '-Force')
                $message = "I/O error at $liveDocument. Fix the cause (for example a locked file or a directory you cannot write), then run the same command again."
                $messageIndex = [Array]::IndexOf($installerOutput, $message)
                if ($messageIndex -lt 0) { throw 'I/O error did not give retry instructions' }
                if ($messageIndex + 1 -ge $installerOutput.Count -or $installerOutput[$messageIndex + 1] -cnotmatch '^Cause: .') {
                    throw 'I/O error was not followed by a cause'
                }
            } finally {
                if ($lock) { $lock.Dispose() }
                if ($sealed) {
                    & chmod u+w $rules
                    if ($LASTEXITCODE -ne 0) { throw 'Could not restore directory write permission' }
                }
            }
            Run-Installer 0 $repo @($project, '-Force')
            Assert-File $liveDocument (Join-Path $repo "kit/.claude/$document")
        }
        'C20' {
            $next = New-Next
            Write-Fixture (Join-Path $next 'kit/.claude/agents/.DS_Store')
            $liveJunk = Join-Path $project '.claude/.DS_Store'
            Write-Fixture $liveJunk
            Copy-Tree $project $before
            Run-Installer 0 $next @($project)
            Assert-Bytes $liveJunk $userBytes
            $copies = Join-Path $project '.claude/team/pristine'
            if (Get-ChildItem -LiteralPath $copies -Recurse -Force -Filter '.DS_Store') { throw '.DS_Store was copied to pristine' }
            if ($installerOutput -cmatch '\.DS_Store') { throw '.DS_Store was reported as owned' }
            $junk = Join-Path $copies 'agents/Thumbs.db'
            Write-Fixture $junk
            Run-Installer 0 $next @($project, '-Uninstall', '-DryRun')
            if ($installerOutput -cnotcontains "would remove $junk") { throw 'Pristine junk missing from dry-run output' }
            if (-not [IO.File]::Exists($junk)) { throw 'Dry run removed pristine junk' }
            Run-Installer 0 $next @($project, '-Uninstall')
            if ($installerOutput -cnotcontains "remove $junk") { throw 'Pristine junk missing from uninstall output' }
            if ($installerOutput -cmatch '\.DS_Store') { throw '.DS_Store was reported as owned' }
            Assert-Tree $project $before
        }
        'C21' {
            $linkedProject = Join-Path $caseDir 'linked-target'
            $destination = Join-Path $linkedProject '.claude'
            $link = Join-Path $project '.claude'
            New-Directory $destination
            $linkType = New-DirectoryLink $link $destination @('..', 'linked-target', '.claude')
            $requireRelativeLink = [IO.Directory].GetMethod('CreateSymbolicLink') -and
                (-not $windows -or $env:TEAMKIT_REQUIRE_RELATIVE_LINK -eq '1')
            if (-not $linkType -and -not $requireRelativeLink) { return 'skip' }
            try {
                if ($requireRelativeLink -and $linkType -ne 'SymbolicLink') {
                    throw 'Expected a symbolic link for the C21 target'
                }
                $linkItem = Get-Item -LiteralPath $link -Force
                if ($requireRelativeLink -and (-not $linkItem.LinkTarget -or [IO.Path]::IsPathRooted($linkItem.LinkTarget))) {
                    throw 'Expected a relative stored target for the C21 symbolic link'
                }
                $linkTarget = $linkItem.Target
                if ($linkTarget -is [array]) { $linkTarget = $linkTarget[0] }
                $rooted = [IO.Path]::IsPathRooted($linkTarget)
                if (-not $rooted) {
                    $linkTarget = [IO.Path]::Combine($project, $linkTarget)
                }
                Run-Installer 0 $repo @($project)
                $linkNotes = @($installerOutput -cmatch '^Note: .* is a link to ')
                if ($linkNotes.Count -ne 1) {
                    throw 'Expected exactly one link note'
                }
                if (-not $linkNotes[0].EndsWith(" is a link to $linkTarget.", [StringComparison]::Ordinal)) {
                    throw "Expected link note to end with ' is a link to $linkTarget.'"
                }
                Assert-Install $linkedProject $repo
                Run-Installer 0 $repo @($project, '-Uninstall')
                if ((Get-Item -LiteralPath $link -Force).LinkType -ne $linkType) { throw 'Target link was removed' }
                Assert-Tree $destination $empty
            } finally {
                Remove-DirectoryLink $link
            }
        }
        'C22' {
            $next = New-KitCopy 'read-only [a] repo'
            $kit = Join-Path $next 'kit/.claude'
            $nextDocument = Join-Path $kit $document
            $text = [regex]::Replace((Read-Latin1 $nextDocument), '\A([^\r\n]*)(\r?\n)Version: [0-9.]+', "`${1} (read-only)`${2}Version: 0.0.0")
            Write-Latin1 $nextDocument $text
            $files = @(Get-ChildItem -LiteralPath $kit -Recurse -File -Force)
            try {
                if (-not (Set-ReadOnlyFiles $files)) { return 'skip' }
                Run-Installer 0 $next @($project)
            } finally {
                foreach ($file in $files) { if ($file.IsReadOnly) { $file.IsReadOnly = $false } }
            }
            foreach ($file in $files) {
                $relative = $file.FullName.Substring($kit.Length + 1)
                foreach ($prefix in @('.claude', '.claude/team/pristine')) {
                    $installed = Join-Path (Join-Path $project $prefix) $relative
                    Assert-File $installed $file.FullName
                    if ([IO.File]::GetAttributes($installed) -band [IO.FileAttributes]::ReadOnly) { throw "Kit file is read-only: $installed" }
                }
            }
            Run-Installer 0 $repo @($project)
            if (-not ($installerOutput -cmatch '^upgraded ')) { throw 'Writable kit did not upgrade' }
            Assert-Version $project $repo
            Assert-File (Join-Path $project ".claude/$document") (Join-Path $repo "kit/.claude/$document")
            Assert-File (Join-Path $project ".claude/team/pristine/$document") (Join-Path $repo "kit/.claude/$document")
            $next = New-Next
            $target = Join-Path $project '.claude'
            try {
                if (-not (Set-ReadOnlyFiles (Get-ChildItem -LiteralPath $target -Recurse -File -Force))) { return 'skip' }
                Run-Installer 0 $next @($project)
                Assert-File (Join-Path $target $document) (Join-Path $next "kit/.claude/$document")
                if (-not (Set-ReadOnlyFiles (Get-ChildItem -LiteralPath $target -Recurse -File -Force))) { return 'skip' }
                Run-Installer 0 $next @($project, '-Uninstall')
                Assert-Tree $project $empty
            } finally {
                if ([IO.Directory]::Exists($target)) {
                    foreach ($file in (Get-ChildItem -LiteralPath $target -Recurse -File -Force)) {
                        if ($file.IsReadOnly) { $file.IsReadOnly = $false }
                    }
                }
            }
        }
        'C23' {
            Run-Installer 0 $repo @($project)
            Copy-Tree $project $before
            $stage = Join-Path $project '.claude/team/pristine/.install-tmp~'
            Write-Fixture $stage
            Run-Installer 0 $repo @($project)
            Assert-Absent $stage
            Assert-Tree $project $before
        }
        'C24' {
            New-Directory (Join-Path $project '.claude/team')
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project, '-Uninstall')
            if ($installerOutput -cnotcontains "not installed $(Join-Path $project '.claude')") { throw 'Not-installed summary missing' }
            Assert-Tree $project $before
        }
        'C25' {
            Run-Installer 0 $repo @($project)
            $opus = 'agents/team-opus-high.md'
            $pristine = Join-Path $project '.claude/team/pristine'
            $pristineOpus = Join-Path $pristine $opus
            [IO.File]::Delete($pristineOpus)
            Run-Installer 0 $repo @($project)
            Assert-File $pristineOpus (Join-Path $repo "kit/.claude/$opus")
            Set-FableOff $project
            $pristineSettings = Join-Path $pristine $settings
            [IO.File]::Delete($pristineSettings)
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            $liveSettings = Join-Path $project ".claude/$settings"
            if ($installerOutput -cnotcontains 'Rename or move your file, then run again.') { throw 'Foreign-path remedy missing' }
            if ($installerOutput -cnotcontains "$liveSettings (note your Fable value first)") { throw 'Foreign settings path or Fable note missing' }
            Assert-Tree $project $before
            [IO.File]::Copy((Join-Path $repo "kit/.claude/$settings"), $pristineSettings)
            $next = New-Next
            $newAgent = 'agents/team-new.md'
            Write-Latin1 (Join-Path $next "kit/.claude/$newAgent") "# New kit agent`n"
            $liveAgent = Join-Path $project ".claude/$newAgent"
            Write-Fixture $liveAgent
            $beforeNext = Join-Path $caseDir 'before-next'
            Copy-Tree $project $beforeNext
            Run-Installer 1 $next @($project)
            if ($installerOutput -cnotcontains 'Rename or move your file, then run again.') { throw 'Foreign-path remedy missing' }
            if ($installerOutput -cnotcontains $liveAgent) { throw 'Foreign agent path missing' }
            Assert-Tree $project $beforeNext
        }
        'C26' {
            $shell = Get-Command sh -CommandType Application -TotalCount 1 -ErrorAction SilentlyContinue
            if (-not $shell) { return 'skip' }
            $shellScript = Join-Path $repo 'install.sh'
            $shellProject = $project
            $shellHome = $testHome
            if ($windows) {
                $shellScript = $shellScript.Replace('\', '/')
                $shellProject = $shellProject.Replace('\', '/')
                $shellHome = $shellHome.Replace('\', '/')
            }
            $savedHome = [Environment]::GetEnvironmentVariable('HOME', 'Process')
            Push-Location -LiteralPath $runDir
            try {
                $env:HOME = $shellHome
                & {
                    $ErrorActionPreference = 'Continue'
                    $PSNativeCommandUseErrorActionPreference = $false
                    $otherOutput = @(& $shell.Source $shellScript $shellProject 2>&1)
                    if ($LASTEXITCODE -ne 0) { throw "Shell installer failed: $($otherOutput -join ' ')" }
                }
            } finally {
                [Environment]::SetEnvironmentVariable('HOME', $savedHome, 'Process')
                Pop-Location
            }
            Assert-Install $project $repo
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project)
            Assert-NoWrites
            if (-not ($installerOutput -cmatch '^unchanged ')) { throw 'Mixed install did not report unchanged' }
            Assert-Tree $project $before
            Run-Installer 0 $repo @($project, '-Uninstall')
            Assert-Tree $project $empty
        }
        'C27' {
            Write-Fixture (Join-Path $project '.claude')
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            if (-not ($installerOutput -cmatch '^Unsafe path:')) { throw 'Install did not report an unsafe .claude file' }
            Assert-Tree $project $before
            Run-Installer 1 $repo @($project, '-Uninstall')
            if (-not ($installerOutput -cmatch '^Unsafe path:')) { throw 'Uninstall did not report an unsafe .claude file' }
            Assert-Tree $project $before
        }
        'C28' {
            Run-Installer 0 $repo @($project)
            Write-Latin1 (Join-Path $project '.claude/team/VERSION') "0.3`n"
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            if (-not ($installerOutput -cmatch '^Invalid installed version:')) { throw 'Invalid installed version diagnostic missing' }
            Assert-Tree $project $before
        }
        'C29' {
            $next = New-KitCopy
            Write-Fixture (Join-Path $next 'kit/.claude/team-records/x.md')
            $beforeHome = New-HomeSnapshot
            Run-Installer 2 $next @($project)
            if (-not ($installerOutput -cmatch '^Reserved kit path:')) { throw 'Reserved kit path diagnostic missing' }
            Assert-Tree $project $empty
            Assert-Tree $testHome $beforeHome $hostStatePaths
            Assert-Tree $runDir $empty
        }
        'C30' {
            $link = Join-Path $project '.claude/rules'
            $destination = Join-Path $caseDir 'linked-target'
            $beforeTarget = Join-Path $caseDir 'before-target'
            Write-Fixture (Join-Path $destination 'notes.md')
            New-Directory (Join-Path $project '.claude')
            Copy-Tree $project $before
            Copy-Tree $destination $beforeTarget
            $linkType = New-DirectoryLink $link $destination
            if (-not $linkType) { return 'skip' }
            try {
                $linkTarget = (Get-Item -LiteralPath $link -Force).Target -join [char]10
                Run-Installer 1 $repo @($project)
                if (-not ($installerOutput -cmatch 'link \.claude itself instead')) { throw 'Linked rules remedy missing' }
                $rules = Get-Item -LiteralPath $link -Force
                if ($rules.LinkType -ne $linkType -or ($rules.Target -join [char]10) -cne $linkTarget) { throw 'Rules link changed' }
                Assert-Tree $destination $beforeTarget
            } finally {
                Remove-DirectoryLink $link
            }
            Assert-Tree $project $before
        }
        'C31' {
            [string[]]$repoEntries = @(Save-RepoSnapshot)
            $beforeHome = New-HomeSnapshot
            Run-Installer 0 $repo @('-Help')
            if (-not ($installerOutput -cmatch '^Usage:')) { throw 'Help usage missing' }
            Assert-NoWrites
            Assert-Tree $project $empty
            Assert-Tree $testHome $beforeHome $hostStatePaths
            Assert-Tree $runDir $empty
            Assert-RepoSnapshot $repoEntries
        }
        'C32' {
            $notes = Join-Path $project '.claude/team/pristine/notes.md'
            Write-Fixture $notes
            Copy-Tree $project $before
            Run-Installer 1 $repo @($project)
            if ($installerOutput -cnotcontains "Path blocks installation: $notes") { throw 'Install did not report foreign pristine notes' }
            Assert-Tree $project $before
            Run-Installer 1 $repo @($project, '-Uninstall')
            if ($installerOutput -cnotcontains "Path blocks installation: $notes") { throw 'Uninstall did not report foreign pristine notes' }
            Assert-Tree $project $before
        }
        'C33' {
            $next = New-Next
            $kitExtra = Join-Path $next 'kit/.claude/extra/team-extra.md'
            $liveExtra = Join-Path $project '.claude/extra/team-extra.md'
            Write-Fixture $kitExtra
            Run-Installer 0 $next @($project)
            Assert-File $liveExtra $kitExtra
            Run-Installer 0 $repo @($project, '-Force')
            Assert-Absent (Join-Path $project '.claude/extra')
            Assert-Absent (Join-Path $project '.claude/team/pristine/extra')
            Run-Installer 0 $next @($project)
            Assert-File $liveExtra $kitExtra
            Run-Installer 0 $next @($project, '-Uninstall')
            Assert-Tree $project $empty
        }
        'C34' {
            Run-Installer 0 $repo @($project)
            $escape = [char]0x1b
            if ([IO.Path]::GetInvalidFileNameChars() -contains $escape) { return 'skip' }
            $pristine = Join-Path $project '.claude/team/pristine'
            try {
                Write-Fixture (Join-Path $pristine "junk${escape}name.txt")
            } catch [ArgumentException], [IO.IOException], [NotSupportedException], [UnauthorizedAccessException] {
                return 'skip'
            }
            Copy-Tree $project $before
            Run-Installer 0 $repo @($project, '-Uninstall', '-DryRun')
            if ($installerOutput -cmatch '\x1b') { throw 'Dry-run output contains an escape byte' }
            $displayJunk = Join-Path $pristine 'junk?name.txt'
            if ($installerOutput -cnotcontains "would remove $displayJunk") { throw 'Pristine junk path was not sanitized' }
            Assert-NoWrites
            Assert-Tree $project $before
        }
        'C35' {
            $beforeHome = New-HomeSnapshot
            Run-Installer 0 $repo @('-User')
            Run-Installer 0 $repo @($project)
            $precedenceNote = 'A project install takes precedence over a user-level install in that project.'
            if ($installerOutput -cnotcontains $precedenceNote) {
                throw 'Project precedence note missing'
            }
            Run-Installer 0 $repo @($project, '-Uninstall')
            Run-Installer 0 $repo @('-User', '-Uninstall')
            Assert-Tree $project $empty
            Assert-Tree $testHome $beforeHome $hostStatePaths
        }
        'C36' {
            Run-Installer 0 $repo @($project)
            [IO.File]::Delete((Join-Path $project ".claude/team/pristine/$agent"))
            Run-Installer 0 $repo @($project, '-Uninstall')
            Assert-Tree $project $empty
        }
        default { throw "Unknown case $id" }
    }
}

$cases = @'
C01 fresh
C02 idempotent
C03 uninstall-clean
C04 user-files
C05 foreign
C06 modified
C07 settings-kept
C08 upgrade
C09 records-kept
C10 dry-run
C11 user-level
C12 usage
C13 damaged
C14 repair
C15 existing-dirs
C16 interrupted-install
C17 interrupted-upgrade
C18 records-note
C19 io-error
C20 junk-files
C21 symlinked-target
C22 read-only-kit
C23 stage-leftover
C24 uninstall-not-installed
C25 adopt-live
C26 mixed-installers
C27 claude-file
C28 invalid-version
C29 reserved-kit-path
C30 linked-rules
C31 help
C32 foreign-pristine
C33 dropped-directory
C34 control-characters
C35 precedence
C36 adopt-uninstall
'@ -split '\r?\n'
$passed = 0
$failed = 0
$skipped = 0
[string[]]$hostStatePaths = @(Get-HostStatePaths)
if ($hostStatePaths.Count -eq 0) { "Host state in a child's home: none" }
else { "Host state in a child's home: $($hostStatePaths -join ', ')" }
if (-not $windows -and $hostStatePaths.Count -gt 0) {
    throw ("PowerShell wrote its own state into a child's home on this OS despite " +
        "XDG_CACHE_HOME, XDG_DATA_HOME and XDG_CONFIG_HOME: $($hostStatePaths -join ', ')")
}
foreach ($caseName in $cases) {
    $caseDir = Join-Path ([IO.Path]::GetTempPath()) ('team-kit-tests-' + [guid]::NewGuid().ToString('N'))
    $project = Join-Path $caseDir 'proj [a] b'
    $testHome = Join-Path $caseDir 'home [a] b'
    $runDir = Join-Path $caseDir 'cwd [a] b'
    $hostStateRoot = Join-Path $caseDir 'host state'
    $empty = Join-Path $caseDir 'empty'
    $before = Join-Path $caseDir 'before'
    try {
        try {
            New-Directory $project
            New-Directory $testHome
            New-Directory $runDir
            New-Directory $empty
            $result = Test-Case ($caseName.Split(' ')[0])
        } finally {
            if ([IO.Directory]::Exists($caseDir)) { [IO.Directory]::Delete($caseDir, $true) }
        }
        if ('skip' -ceq $result) { "SKIP $caseName"; $skipped++ }
        else { "PASS $caseName"; $passed++ }
    } catch {
        "FAIL ${caseName}: $($_.Exception.Message -replace '\r?\n', ' ')"
        $failed++
    }
}
"$passed passed, $failed failed, $skipped skipped"
if ($cases.Count -ne 36 -or $passed + $failed + $skipped -ne $cases.Count) { throw 'Expected 36 case results' }
if ($failed) { exit 1 }
exit 0
