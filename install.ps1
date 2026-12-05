# ---- contract header ----
# Install, repair, upgrade, downgrade or uninstall TEAMkit, the team governance kit for Claude Code.
# Target -User or an existing project. Flags: -Uninstall, -Force, -DryRun, -h or -Help.
# install.sh prints physical paths and names a linked .claude's fully resolved destination.
# install.ps1 prints the target and its plan as full paths without resolving links, and names a linked .claude's
# target as stored (joined to the link's folder when relative).
# Exit codes: 0 success, 1 refusal, 2 usage or kit error, 3 I/O error or a changed path.
# Byte-exact copies in team/pristine establish ownership. Without VERSION, only current payload paths are trusted.
# With VERSION present, a live file without a pristine copy is adopted if its bytes match the kit.
# The stage and other non-Markdown files in pristine belong to the installer.
# VERSION alone signals damage. The installer never edits an unowned live file or touches .claude/team-records/.
# The plan is checked before writing. Each file is staged completely before it is moved into place.
# Install creates copies before VERSION and new live files after it. Upgrade updates live files before their copies.
# Uninstall removes live files before their copies and removes all copies before VERSION.

# ---- constants and state ----
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$script:settings = 'rules/team-settings.md'
$script:versionPath = 'team/VERSION'
$script:pristine = 'team/pristine'
$script:stage = "$script:pristine/.install-tmp~"
$script:separator = [IO.Path]::DirectorySeparatorChar
$script:windows = $script:separator -eq '\'
$script:unixTest = $null
$script:user = $false
$script:uninstall = $false
$script:force = $false
$script:dry = $false
$script:help = $false
$script:project = ''
$script:precedence = $false
$script:plan = [Collections.Generic.List[hashtable]]::new()
$script:removed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$script:dirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$script:changes = $false
$script:old = ''
$script:owned = @()
$script:installed = $false
$script:staged = $false
$script:modified = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$script:reportedModified = $false
$script:emptyParents = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$script:foreign = [Collections.Generic.List[string]]::new()
$script:downgrade = $false
$script:summary = ''
# The path named by an I/O error.
$script:ioPath = ''

# ---- output and exits ----

# sh: installer command in usage and main. Arguments: none. Reads PSEdition. Sets no script state.
function Get-InstallerCommand {
    $hostName = 'pwsh'
    if ($PSVersionTable.PSEdition -eq 'Desktop') {
        $hostName = 'powershell'
    }
    "$hostName -NoProfile -ExecutionPolicy Bypass -File install.ps1"
}

# sh: usage. Arguments: output writer. Reads PSEdition via Get-InstallerCommand. Sets no script state.
function Write-Usage($writer) {
    $command = Get-InstallerCommand
    $writer.WriteLine("Usage: $command (-User | <ProjectDir>) [-Uninstall] [-Force] [-DryRun]")
    $writer.WriteLine("       $command -h | -Help")
}

# sh: precedence_note. Arguments: none. Reads precedence. Sets no script state.
function Write-PrecedenceNote {
    if ($script:precedence) {
        [Console]::Out.WriteLine('A project install takes precedence over a user-level install in that project.')
    }
}

# sh: link_note. Arguments: none. Reads target and display. Sets ioPath through Test-Link.
function Write-LinkNote {
    if ([IO.Directory]::Exists($script:target) -and (Test-Link $script:target)) {
        $destination = (Get-Item -LiteralPath $script:target -Force).Target
        if ($destination -is [array]) {
            $destination = $destination[0]
        }
        if ([string]::IsNullOrEmpty($destination)) {
            throw 'Link target is missing.'
        }
        if (-not [IO.Path]::IsPathRooted($destination)) {
            $parent = [IO.Path]::GetDirectoryName($script:target)
            $destination = [IO.Path]::Combine($parent, $destination)
        }
        "Note: $script:display is a link to $(Format-Path $destination)."
    }
}

# sh: usage_error. Arguments: message. Reads PSEdition via Write-Usage. Sets no script state.
function Exit-UsageError($message) {
    [Console]::Error.WriteLine($message)
    Write-Usage ([Console]::Error)
    exit 2
}

# sh: refuse. Arguments: optional message lines. Reads precedence. Sets no script state.
function Exit-Refused([string[]]$messages) {
    foreach ($message in $messages) {
        [Console]::Error.WriteLine($message)
    }
    Write-PrecedenceNote
    exit 1
}

# sh: foreign_path. Arguments: absolute path. Reads precedence. Sets no script state.
function Exit-ForeignPath($path) {
    $display = Format-Path $path
    Exit-Refused @("Path blocks installation: $display", 'Rename or move your file, then run again.')
}

# sh: unsafe_path. Arguments: absolute path and reason. Reads target and precedence. Sets ioPath when probing.
function Exit-UnsafePath($path, $reason) {
    $display = Format-Path $path
    if ($path -cin @((Get-TargetPath 'rules'), (Get-TargetPath 'agents')) -and (Test-Link $path)) {
        Exit-Refused @("Unsafe path: $display", 'link .claude itself instead, or replace the link with a directory')
    }
    Exit-Refused @("Unsafe path: $display", "$display $reason")
}

# sh: io_error. Arguments: caught exception. Reads ioPath and precedence. Sets no script state.
function Exit-IoError($exception) {
    $path = Format-Path $script:ioPath
    $retry = 'Fix the cause (for example a locked file or a directory you cannot write),'
    [Console]::Error.WriteLine("I/O error at $path. $retry then run the same command again.")
    $cause = Format-Path ($exception.GetBaseException().Message -replace '\r\n|\r|\n', ' ')
    if ($cause) {
        [Console]::Error.WriteLine("Cause: $cause")
    }
    Write-PrecedenceNote
    exit 3
}

# sh: summarize. Arguments: past-tense and infinitive summaries. Reads dry. Sets summary.
function Set-Summary($applied, $proposed) {
    if ($script:dry) {
        $script:summary = "would $proposed"
    } else {
        $script:summary = $applied
    }
}

# sh: records_note. Arguments: none. Reads uninstall, user, target and separator. Sets no script state.
function Write-RecordsNote {
    $records = Get-TargetPath 'team-records'
    if ($script:uninstall) {
        if ([IO.Directory]::Exists($records) -or [IO.File]::Exists($records)) {
            "Records were kept at $(Format-Path $records)$script:separator."
        }
    } elseif ($script:user) {
        "Records are written to each project's .claude/team-records/ and are yours to commit or ignore."
    } else {
        "Records are written to $(Format-Path $records)$script:separator and are yours to commit or ignore."
    }
}

# ---- path display ----

# sh: display_path. Arguments: path. Reads and sets no script state.
function Format-Path($path) {
    $path -replace '[\x01-\x1f\x7f\x80-\x9f]', '?'
}

# sh: inline path construction in inspect and run_plan. Arguments: relative path.
# Reads target and separator. Sets no script state.
function Get-TargetPath($relative) {
    if ($relative -ceq '.') {
        return $script:target
    }
    [IO.Path]::Combine($script:target, $relative.Replace([char]'/', $script:separator))
}

# sh: inline parent expansion in inspect and parents. Arguments: slash-delimited relative path.
# Reads and sets no script state.
function Get-ParentPath($relative) {
    $split = $relative.LastIndexOf([char]'/')
    if ($split -lt 0) {
        return '.'
    }
    $relative.Substring(0, $split)
}

# ---- filesystem probes ----

# sh: inline regular-file test in file_kind.
# Arguments: predicate and path. Reads unixTest. Sets no script state.
function Test-UnixPath($predicate, $path) {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $script:unixTest
    $start.UseShellExecute = $false
    $start.ArgumentList.Add($predicate)
    $start.ArgumentList.Add($path)
    $process = [Diagnostics.Process]::Start($start)
    try {
        $process.WaitForExit()
        return $process.ExitCode -eq 0
    } finally {
        $process.Dispose()
    }
}

# sh: walk. Also implements find in plan_uninstall. Arguments: directory, mode (kit, pristine or directories), prefix.
# Reads windows, unixTest and separator. Sets ioPath. Callers sort the returned paths.
function Get-TreePaths($root, $mode, $prefix = '') {
    $script:ioPath = $root
    foreach ($entry in [IO.Directory]::GetFileSystemEntries($root)) {
        $relative = $prefix + [IO.Path]::GetFileName($entry)
        $kind = Get-FileKind $entry
        if ($mode -eq 'directories') {
            if ($kind -eq 'dir') {
                $relative
                Get-TreePaths $entry $mode "$relative/"
            }
            continue
        }
        if ($kind -eq 'file' -and $relative -cnotlike '*.md') {
            continue
        }
        $display = Format-Path ('.' + $script:separator + $relative.Replace([char]'/', $script:separator))
        if ($relative -cnotmatch '\A[A-Za-z0-9._/-]+\z' -or $kind -notin 'file', 'dir') {
            [Console]::Error.WriteLine("Unreadable or unsupported path: $display")
            throw 'Unsupported path.'
        }
        if ($kind -eq 'dir') {
            Get-TreePaths $entry $mode "$relative/"
        } else {
            if ($mode -eq 'kit') {
                try {
                    [IO.File]::OpenRead($entry).Dispose()
                } catch {
                    [Console]::Error.WriteLine("Unreadable or unsupported path: $display")
                    throw
                }
            }
            $relative
        }
    }
}

# sh: inline link test in file_kind and unsafe_path. Arguments: absolute path and optional attributes.
# Sets ioPath, reads no script state.
function Test-Link($path, $attributes = $null) {
    $script:ioPath = $path
    if ($null -eq $attributes) {
        try {
            $attributes = [IO.File]::GetAttributes($path)
        } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
            return $false
        }
    }
    return (($attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -and
        (Get-Item -LiteralPath $path -Force).LinkType -in 'SymbolicLink', 'Junction')
}

# sh: file_kind. Arguments: absolute path. Reads windows and unixTest. Sets ioPath.
function Get-FileKind($path) {
    $script:ioPath = $path
    try {
        $attributes = [IO.File]::GetAttributes($path)
    } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
        return 'missing'
    }
    if (Test-Link $path $attributes) {
        return 'other'
    }
    if ($attributes -band [IO.FileAttributes]::Directory) {
        return 'dir'
    }
    if ($attributes -band [IO.FileAttributes]::Device) {
        return 'other'
    }
    if (-not $script:windows -and -not (Test-UnixPath '-f' $path)) {
        return 'other'
    }
    return 'file'
}

# sh: inspect. Arguments: relative path. Reads target and removed (also the kind probe's inputs). Sets ioPath.
# Returns the kind and the absolute path, or the first missing or blocking ancestor.
function Get-PathInspection($relative) {
    if ($relative -cne '.') {
        $parent = Get-PathInspection (Get-ParentPath $relative)
        if ($parent.Kind -ne 'dir') {
            if ($parent.Kind -eq 'missing') {
                return $parent
            }
            return @{
                Kind = 'blocked'
                Path = $parent.Path
            }
        }
    }
    $path = Get-TargetPath $relative
    if (Test-PlannedRemoval $relative) {
        $kind = 'missing'
    } elseif ($relative -ceq '.' -and [IO.Directory]::Exists($path)) {
        # The user may link .claude itself to a directory.
        $kind = 'dir'
    } else {
        $kind = Get-FileKind $path
    }
    return @{
        Kind = $kind
        Path = $path
    }
}

# sh: compare. Also implements cmp in plan_version. Arguments: path and expected path or bytes. Sets ioPath.
function Test-SameBytes($path, $expected) {
    $script:ioPath = $path
    $actual = [IO.File]::ReadAllBytes($path)
    if ($expected -is [string]) {
        $expected = [IO.File]::ReadAllBytes($expected)
    }
    if ($actual.Length -ne $expected.Length) {
        return $false
    }
    $index = 0
    while ($index -lt $actual.Length) {
        if ($actual[$index] -ne $expected[$index]) {
            return $false
        }
        $index++
    }
    return $true
}

# ---- ownership policy ----

# sh: contains. Arguments: list and entry. Reads and sets no script state.
function Test-ListEntry($list, $entry) {
    $list -ccontains $entry
}

# sh: reserved. Arguments: relative path. Reads and sets no script state.
function Test-ReservedPath($relative) {
    $pattern = '\A(?:team-records\.*(?:/|\z)|team\.*\z|team\.*/(?:VERSION|pristine)\.*(?:/|\z))'
    [regex]::IsMatch($relative, $pattern, 'IgnoreCase, CultureInvariant')
}

# sh: is_settings. Arguments: relative path. Reads settings. Sets no script state.
function Test-SettingsPath($relative) {
    $relative -ceq $script:settings
}

# sh: can_adopt. Arguments: relative path and absolute path of a regular live payload file.
# Reads old, pristine, kit and probe inputs. Sets ioPath.
function Test-AdoptableFile($relative, $path) {
    $script:old -and (Get-PathInspection "$script:pristine/$relative").Kind -eq 'missing' -and
        (Test-SameBytes $path ([IO.Path]::Combine($script:kit, $relative)))
}

# sh: newer. Arguments: none. Reads old and version. Sets no script state.
function Test-NewerVersion {
    # Compare decimal lengths and then digits to avoid numeric overflow or rounding.
    $installed = $script:old.Split('.')
    $kit = $script:version.Split('.')
    foreach ($index in 0..2) {
        $left = $installed[$index].TrimStart([char]'0')
        $right = $kit[$index].TrimStart([char]'0')
        if ($left.Length -ne $right.Length) {
            return $left.Length -gt $right.Length
        }
        $order = [string]::CompareOrdinal($left, $right)
        if ($order -ne 0) {
            return $order -gt 0
        }
    }
    return $false
}

# sh: damaged. Arguments: missing absolute path. Reads target, payload, settings, versionPath and precedence.
# Sets no script state.
function Exit-DamagedInstallation($missing) {
    $files = foreach ($relative in $script:payload) {
        Format-Path (Get-TargetPath $relative)
    }
    $kitFiles = $files -join ', '
    $settingsPath = Format-Path (Get-TargetPath $script:settings)
    $marker = Format-Path (Get-TargetPath $script:versionPath)
    $remedy = "Note your Fable: value in $settingsPath, then delete " +
        "$marker and every kit file ($kitFiles), then run again."
    Exit-Refused @("Damaged installation: missing $(Format-Path $missing).", $remedy)
}

# sh: version_bytes. Arguments: version, optionally with the on-disk carriage return.
# Reads and sets no script state.
function Get-VersionBytes($version) {
    return ,([Text.Encoding]::ASCII.GetBytes("$version`n"))
}

# sh: read_version. Arguments: absolute path. Reads precedence. Sets ioPath and old.
function Read-InstalledVersion($path) {
    $script:ioPath = $path
    $encoding = [Text.Encoding]::GetEncoding(28591)
    $text = $encoding.GetString([IO.File]::ReadAllBytes($path))
    $line = [regex]::Match($text, '\A([0-9]+\.[0-9]+\.[0-9]+)\r?')
    $expected = $encoding.GetString((Get-VersionBytes $line.Value))
    if (-not $line.Success -or -not [string]::Equals($text, $expected, [StringComparison]::Ordinal)) {
        $display = Format-Path $path
        Exit-Refused @("Invalid installed version: $display",
            "Restore a single version number (major.minor.patch) in $display, then run again.")
    }
    $script:old = $line.Groups[1].Value
}

# sh: read_installation. Arguments: none. Reads target, pristine, versionPath, stage, uninstall and refusal state.
# Sets installed, staged, owned, old and ioPath.
function Read-Installation {
    $probe = Get-PathInspection '.'
    if ($probe.Kind -notin 'dir', 'missing') {
        Exit-UnsafePath $script:target 'must be a directory or a link to a directory.'
    }
    $probe = Get-PathInspection 'team'
    if ($probe.Kind -eq 'missing' -or ($probe.Kind -eq 'file' -and $script:uninstall)) {
        return
    }
    if ($probe.Kind -eq 'file') {
        Exit-ForeignPath $probe.Path
    }
    if ($probe.Kind -ne 'dir') {
        Exit-UnsafePath $probe.Path 'must be a directory and cannot be a link.'
    }

    $copies = Get-PathInspection $script:pristine
    $marker = Get-PathInspection $script:versionPath
    if ($copies.Kind -eq 'missing' -and $marker.Kind -eq 'missing') {
        return
    }
    if ($copies.Kind -eq 'missing' -and $marker.Kind -eq 'file') {
        Exit-DamagedInstallation (Get-TargetPath $script:pristine)
    }
    if ($copies.Kind -ne 'dir' -or $marker.Kind -notin 'missing', 'file') {
        $copiesDisplay = Format-Path (Get-TargetPath $script:pristine)
        $markerDisplay = Format-Path $marker.Path
        $remedy = "$copiesDisplay must be a directory and $markerDisplay must be " +
            'a regular file if present. Neither may be a link.'
        Exit-Refused @("Unsafe ownership markers: $copiesDisplay and $markerDisplay", $remedy)
    }
    if ($marker.Kind -eq 'file') {
        Read-InstalledVersion $marker.Path
    }
    $probe = Get-PathInspection $script:stage
    if ($probe.Kind -eq 'file') {
        $script:staged = $true
    } elseif ($probe.Kind -ne 'missing') {
        Exit-UnsafePath $probe.Path 'must be a regular file and cannot be a link.'
    }

    try {
        [string[]]$script:owned = @(Get-TreePaths $copies.Path 'pristine')
        [Array]::Sort($script:owned, [StringComparer]::Ordinal)
    } catch {
        Exit-UnsafePath $copies.Path 'must contain only readable directories and supported paths, without links.'
    }
    $script:installed = $true
}

# sh: confirm_owned. Arguments: owned relative path.
# Reads old, target, pristine, kit, payload, force, settings, separator and reportedModified.
# Sets modified, reportedModified and ioPath.
function Confirm-OwnedFile($relative) {
    $copy = Get-TargetPath "$script:pristine/$relative"
    if (-not $script:old -and -not (Test-ListEntry $script:payload $relative)) {
        # A legitimate uninstall has removed every copy by the time it removes VERSION.
        Exit-ForeignPath $copy
    }
    if (Test-ReservedPath $relative) {
        Exit-UnsafePath $copy 'is in a reserved location for kit ownership.'
    }
    $probe = Get-PathInspection $relative
    if ($probe.Kind -eq 'missing') {
        return
    }
    if ($probe.Kind -ne 'file') {
        Exit-UnsafePath $probe.Path 'blocks access to an owned file or is not a regular file.'
    }
    if (Test-SettingsPath $relative) {
        return
    }
    # Matching either snapshot is normal after a partially applied upgrade.
    if (Test-SameBytes $probe.Path $copy) {
        return
    }
    if ((Test-ListEntry $script:payload $relative) -and
        (Test-SameBytes $probe.Path ([IO.Path]::Combine($script:kit, $relative)))) {
        return
    }
    [void]$script:modified.Add($relative)
    if (-not $script:force) {
        if (-not $script:reportedModified) {
            $pristineDisplay = Format-Path (Get-TargetPath $script:pristine)
            $remedy = 'Run with --force / -Force to overwrite or remove them, or restore them from ' +
                "$pristineDisplay$script:separator."
            [Console]::Error.WriteLine('Modified owned files:')
            [Console]::Error.WriteLine($remedy)
            $script:reportedModified = $true
        }
        [Console]::Error.WriteLine((Format-Path $probe.Path))
    }
}

# sh: read_fable. Arguments: settings path. Reads and sets no script state.
function Read-FableValue($path) {
    try {
        $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($path))
    } catch {
        return 'unreadable'
    }
    $lines = [regex]::Matches($text, '(?m)^Fable:[^\n]*')
    if ($lines.Count -eq 1) {
        $value = [regex]::Match($lines[0].Value, '\AFable:[ \t]*(auto|on|off)\r?\z')
        if ($value.Success) {
            return $value.Groups[1].Value
        }
    }
    return 'unreadable'
}

# ---- planning ----

# sh: each. Arguments: entries, command and optional leading arguments.
# Reads and sets script state only through the called command.
# A callback succeeds (0) or exits the installer itself. A failure makes the caller report an I/O error.
function Invoke-ForEachEntry($entries, $command, $leading = @()) {
    foreach ($entry in $entries) {
        if ($entry) {
            & $command @leading $entry
        }
    }
}

# sh: add. Arguments: action, role, relative path and expected kind. Reads plan and removed.
# Appends to plan and, for removals, removed. Sets changes.
function Add-PlanAction($action, $role, $relative, $expected) {
    $script:plan.Add(@{
        Action = $action
        Role = $role
        Relative = $relative
        Expected = $expected
    })
    if ($action -ne 'keep') {
        $script:changes = $true
    }
    if ($action -eq 'remove') {
        [void]$script:removed.Add($relative)
    }
}

# sh: was_removed. Arguments: relative path. Reads removed. Sets no script state.
function Test-PlannedRemoval($relative) {
    $script:removed.Contains($relative)
}

# sh: remember_parents. Arguments: payload relative path and optional path prefix. Reads and adds to emptyParents.
function Add-RemovalParents($relative, $prefix = '') {
    while ($relative.Contains('/')) {
        $relative = Get-ParentPath $relative
        [void]$script:emptyParents.Add($prefix + $relative)
    }
}

# sh: obsolete. Arguments: owned relative path. Reads uninstall, payload, pristine, settings and probe inputs.
# Sets ioPath, emptyParents and plan state.
function Add-ObsoleteFile($relative) {
    if (-not $script:uninstall -and (Test-ListEntry $script:payload $relative)) {
        return
    }
    $probe = Get-PathInspection $relative
    if (-not $script:uninstall -and (Test-SettingsPath $relative)) {
        if ($probe.Kind -eq 'file') {
            Add-PlanAction keep live $relative file
        }
        return
    }
    if ($probe.Kind -eq 'file') {
        Add-PlanAction remove live $relative file
        Add-RemovalParents $relative
    } elseif ($script:uninstall) {
        # A previous run may already have removed the live file. Its copy still identifies its directories.
        Add-RemovalParents $relative
    }
    Add-PlanAction remove copy "$script:pristine/$relative" file
    if (-not $script:uninstall) {
        Add-RemovalParents $relative "$script:pristine/"
    }
}

# sh: adopt_on_uninstall. Arguments: payload relative path. Reads owned and adoption inputs.
# Sets ioPath, emptyParents and plan state.
function Add-AdoptedRemoval($relative) {
    if (Test-ListEntry $script:owned $relative) {
        return
    }
    $probe = Get-PathInspection $relative
    if ($probe.Kind -eq 'file' -and (Test-AdoptableFile $relative $probe.Path)) {
        Add-PlanAction remove live $relative file
        Add-RemovalParents $relative
    }
}

# sh: parents. Arguments: relative directory path. Reads dirs and probe inputs. Sets dirs, ioPath and plan state.
function Add-MissingParents($relative) {
    if ($script:dirs.Contains($relative)) {
        return
    }
    $probe = Get-PathInspection $relative
    if ($probe.Kind -eq 'dir') {
        return
    }
    if ($probe.Kind -eq 'file') {
        Exit-ForeignPath $probe.Path
    }
    if ($probe.Kind -ne 'missing') {
        Exit-UnsafePath $probe.Path 'blocks access to a directory or is a link.'
    }
    if ($relative -cne '.') {
        Add-MissingParents (Get-ParentPath $relative)
    }
    Add-PlanAction create dir $relative missing
    [void]$script:dirs.Add($relative)
}

# sh: plan_copy. Arguments: phase (create or existing), role (live or copy) and payload relative path.
# Reads pristine, owned, old, kit, settings and probe inputs. Sets foreign, ioPath, dirs and plan state.
function Add-PayloadPlacement($phase, $role, $relative) {
    $destination = $relative
    if ($role -eq 'copy') {
        $destination = "$script:pristine/$relative"
    }
    $probe = Get-PathInspection $destination
    if (($phase -eq 'create') -ne ($probe.Kind -eq 'missing')) {
        return
    }
    if ($probe.Kind -eq 'blocked' -and (Get-FileKind $probe.Path) -eq 'file') {
        Exit-ForeignPath $probe.Path
    }
    if ($probe.Kind -in 'other', 'blocked') {
        Exit-UnsafePath $probe.Path 'is a link or an unsupported file type.'
    }
    $source = [IO.Path]::Combine($script:kit, $relative)
    if ($probe.Kind -ne 'missing' -and -not (Test-ListEntry $script:owned $relative)) {
        if ($role -eq 'live' -and $probe.Kind -eq 'file' -and (Test-AdoptableFile $relative $probe.Path)) {
            Add-PlanAction keep live $relative file
            return
        }
        $display = Format-Path $probe.Path
        if ($role -eq 'live' -and (Test-SettingsPath $relative)) {
            $display += ' (note your Fable value first)'
        }
        $script:foreign.Add($display)
        return
    }
    if ($probe.Kind -eq 'missing') {
        Add-MissingParents (Get-ParentPath $destination)
        Add-PlanAction create $role $destination missing
        return
    }
    if ($probe.Kind -ne 'file') {
        Exit-UnsafePath $probe.Path 'must be a regular file and cannot be a link.'
    }
    if (($role -eq 'live' -and (Test-SettingsPath $relative)) -or (Test-SameBytes $probe.Path $source)) {
        Add-PlanAction keep $role $destination file
    } else {
        Add-PlanAction update $role $destination file
    }
}

# sh: plan_version. Arguments: none. Reads old, version, versionPath and target. Sets ioPath and plan state.
function Add-VersionPlacement {
    if (-not $script:old) {
        Add-PlanAction create version $script:versionPath missing
    } elseif (Test-SameBytes (Get-TargetPath $script:versionPath) (Get-VersionBytes $script:version)) {
        Add-PlanAction keep version $script:versionPath file
    } else {
        Add-PlanAction update version $script:versionPath file
    }
}

# sh: empty_dir. Arguments: relative directory path.
# Reads target, uninstall, payload, pristine, separator and probe inputs.
# Sets ioPath and plan state.
function Add-EmptyDirectoryRemoval($relative) {
    if (-not $script:uninstall) {
        $payloadDirectory = $relative
        if ($relative.StartsWith("$script:pristine/", [StringComparison]::Ordinal)) {
            $payloadDirectory = $relative.Substring($script:pristine.Length + 1)
        }
        foreach ($payloadPath in $script:payload) {
            if ($payloadPath.StartsWith("$payloadDirectory/", [StringComparison]::Ordinal)) {
                return
            }
        }
    }
    try {
        $probe = Get-PathInspection $relative
        if ($probe.Kind -ne 'dir' -or (Get-FileKind $probe.Path) -ne 'dir') {
            return
        }
        foreach ($entry in [IO.Directory]::GetFileSystemEntries($probe.Path)) {
            $child = $entry.Substring($script:target.Length + 1).Replace($script:separator, [char]'/')
            if (-not (Test-PlannedRemoval $child)) {
                return
            }
        }
    } catch {
        # A directory that cannot be inspected is left alone.
        return
    }
    Add-PlanAction remove dir $relative dir
}

# sh: pristine_junk. Arguments: absolute junk path. Reads target and separator. Sets plan state.
function Add-PristineJunkRemoval($path) {
    $relative = $path.Substring($script:target.Length + 1).Replace($script:separator, [char]'/')
    Add-PlanAction remove junk $relative file
}

# sh: pristine_dir. Arguments: directory relative to pristine, with dot for the root.
# Reads target, pristine, stage and kind probe inputs. Sets ioPath and plan state.
function Add-PristineDirectoryRemoval($relative) {
    $directory = $script:pristine
    if ($relative -cne '.') {
        $directory += "/$relative"
    }
    $path = Get-TargetPath $directory
    $scratch = Get-TargetPath $script:stage
    $script:ioPath = $path
    [string[]]$files = @(foreach ($entry in [IO.Directory]::GetFileSystemEntries($path)) {
        if ($entry -cnotlike '*.md' -and $entry -cne $scratch -and (Get-FileKind $entry) -eq 'file') {
            $entry
        }
    })
    [string[]]$keys = @(foreach ($file in $files) {
        [BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes([IO.Path]::GetFileName($file)))
    })
    [Array]::Sort($keys, $files, [StringComparer]::Ordinal)
    Invoke-ForEachEntry $files Add-PristineJunkRemoval
    Add-PlanAction remove dir $directory dir
}

# sh: plan_uninstall. Arguments: none. Reads target, pristine, versionPath, old, dry and cleanup inputs.
# Sets summary, ioPath and plan state.
function Add-UninstallPlan {
    [string[]]$directories = @(Get-TreePaths (Get-TargetPath $script:pristine) 'directories')
    [Array]::Sort($directories, [StringComparer]::Ordinal)
    [Array]::Reverse($directories)
    $directories += '.'
    if ($script:old) {
        Add-PlanAction remove version $script:versionPath file
    }
    Invoke-ForEachEntry $directories Add-PristineDirectoryRemoval
    Add-EmptyDirectoryRemoval 'team'
    Add-EmptyDirectoryRemoval '.'
    Set-Summary ("uninstalled $script:old".TrimEnd()) ("uninstall $script:old".TrimEnd())
}

# sh: plan_install. Arguments: none. Reads payload, version, old, downgrade, changes and placement inputs.
# Sets foreign, summary, ioPath, dirs and plan state.
function Add-InstallPlan {
    Invoke-ForEachEntry $script:payload Add-PayloadPlacement @('create', 'copy')
    Invoke-ForEachEntry $script:payload Add-PayloadPlacement @('existing', 'live')
    Invoke-ForEachEntry $script:payload Add-PayloadPlacement @('existing', 'copy')
    Add-VersionPlacement
    Invoke-ForEachEntry $script:payload Add-PayloadPlacement @('create', 'live')
    if ($script:foreign.Count) {
        $remedy = 'Rename or move your file, then run again.'
        Exit-Refused (@('Foreign kit paths:', $remedy) + $script:foreign.ToArray())
    }
    if (-not $script:old) {
        Set-Summary "installed $script:version" "install $script:version"
    } elseif ($script:downgrade) {
        Set-Summary "downgraded $script:version" "downgrade $script:version"
    } elseif ($script:old -cne $script:version) {
        Set-Summary "upgraded $script:version" "upgrade $script:version"
    } elseif ($script:changes) {
        Set-Summary "repaired $script:version" "repair $script:version"
    } else {
        Set-Summary "unchanged $script:version" "leave $script:version unchanged"
    }
}

# sh: prepare_plan. Arguments: none. Reads installation, flags and kit state.
# Sets downgrade, ownership and planning state, including summary and ioPath.
function Initialize-Plan {
    if ($script:uninstall -and -not $script:installed) {
        Set-Summary 'not installed' 'do nothing (not installed)'
        return
    }
    if (-not $script:uninstall -and $script:old -and (Test-NewerVersion)) {
        $script:downgrade = $true
        if (-not $script:force) {
            Exit-Refused @("Installed version $script:old is newer than kit version $script:version.",
                'Use the newer kit or run with --force / -Force.')
        }
    }
    Invoke-ForEachEntry $script:owned Confirm-OwnedFile
    if ($script:reportedModified) {
        Exit-Refused
    }
    Invoke-ForEachEntry $script:owned Add-ObsoleteFile
    if ($script:uninstall -and $script:old) {
        Invoke-ForEachEntry $script:payload Add-AdoptedRemoval
    }
    if ($script:staged) {
        Add-PlanAction remove temp $script:stage file
    }
    # Reverse byte order places descendants before their parents, as in the pristine tree.
    [string[]]$parents = @($script:emptyParents | ForEach-Object { $_ })
    [Array]::Sort($parents, [StringComparer]::Ordinal)
    [Array]::Reverse($parents)
    Invoke-ForEachEntry $parents Add-EmptyDirectoryRemoval
    if ($script:uninstall) {
        Add-UninstallPlan
    } else {
        Add-InstallPlan
    }
}

# ---- applying ----

# sh: apply_changed. Arguments: absolute path. Reads precedence. Sets no script state.
function Exit-ChangedPath($path) {
    $display = Format-Path $path
    [Console]::Error.WriteLine("Changed during the run: $display. Run the same command again.")
    Write-PrecedenceNote
    exit 3
}

# sh: apply_parents. Arguments: absolute path. Reads target and the kind probe's inputs. Sets ioPath.
function Assert-ApplyParents($path) {
    if ($path -ceq $script:target) {
        return
    }
    $parent = [IO.Path]::GetDirectoryName($path)
    Assert-ApplyParents $parent
    if ($parent -ceq $script:target) {
        # As in planning, .claude itself may be a directory link.
        if (-not [IO.Directory]::Exists($parent)) {
            Exit-ChangedPath $parent
        }
    } elseif ((Get-FileKind $parent) -ne 'dir') {
        Exit-ChangedPath $parent
    }
}

# sh: require_kind. Arguments: absolute path and expected kind. Reads target and probe inputs. Sets ioPath.
function Assert-ExpectedKind($path, $expected) {
    Assert-ApplyParents $path
    if ((Get-FileKind $path) -ne $expected) {
        Exit-ChangedPath $path
    }
}

# sh: chmod u+w in apply_action. Arguments: absolute file path. Sets ioPath, reads no script state.
function Set-WritableFile($path) {
    $script:ioPath = $path
    $attributes = [IO.File]::GetAttributes($path)
    if ($attributes -band [IO.FileAttributes]::ReadOnly) {
        [IO.File]::SetAttributes($path, ($attributes -band (-bnot [IO.FileAttributes]::ReadOnly)))
    }
}

# sh: apply_action. Arguments: action, role, relative path, absolute path and expected kind.
# Reads target, stage, kit, pristine, version and probe inputs. Sets ioPath.
function Invoke-PlanAction($action, $role, $relative, $path, $expected) {
    if ($action -eq 'keep') {
        return
    }
    if ($role -eq 'dir') {
        if ($action -eq 'create') {
            [void][IO.Directory]::CreateDirectory($path)
        } else {
            [IO.Directory]::Delete($path)
        }
        return
    }
    if ($action -eq 'remove') {
        Set-WritableFile $path
        [IO.File]::Delete($path)
        return
    }

    $scratch = Get-TargetPath $script:stage
    if ($role -eq 'version') {
        $bytes = Get-VersionBytes $script:version
    } else {
        if ($role -eq 'copy') {
            $relative = $relative.Substring($script:pristine.Length + 1)
        }
        $source = [IO.Path]::Combine($script:kit, $relative)
        $bytes = [IO.File]::ReadAllBytes($source)
    }
    Assert-ExpectedKind $scratch 'missing'
    $stream = [IO.File]::Open($scratch, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
    try {
        $stream.Write($bytes, 0, $bytes.Length)
    } finally {
        $stream.Dispose()
    }
    Set-WritableFile $scratch

    # A residual window remains between checking a path and the operation on it.
    Assert-ExpectedKind $path $expected
    if ($action -eq 'create') {
        [IO.File]::Move($scratch, $path)
    } else {
        Set-WritableFile $path
        [IO.File]::Replace($scratch, $path, [NullString]::Value)
    }
}

# sh: print_action. Arguments: action, relative path and absolute path. Reads dry, force, modified and settings.
# Sets no script state.
function Write-PlanAction($action, $relative, $path) {
    $prefix = ''
    if ($script:dry -and $action -ne 'keep') {
        $prefix = 'would '
    }
    $suffix = ''
    if ($action -eq 'remove' -and (Test-SettingsPath $relative)) {
        $suffix = " (Fable: $(Read-FableValue $path))"
    }
    if ($action -in 'update', 'remove' -and $script:force -and $script:modified.Contains($relative)) {
        $suffix += ' (modified)'
    }
    "$prefix$action $(Format-Path $path)$suffix"
}

# sh: run_plan. Arguments: none. Reads dry, plan, target and called functions' inputs. Sets ioPath.
function Invoke-Plan {
    foreach ($item in $script:plan) {
        $path = Get-TargetPath $item.Relative
        try {
            Write-PlanAction $item.Action $item.Relative $path
            if (-not $script:dry) {
                Assert-ExpectedKind $path $item.Expected
                Invoke-PlanAction $item.Action $item.Role $item.Relative $path $item.Expected
            }
        } catch {
            $script:ioPath = $path
            Exit-IoError $_.Exception
        }
    }
}

# ---- main ----

# sh: read_arguments. Arguments: command-line tokens. Reads and sets user and project.
# Also sets uninstall, force, dry and help.
function Read-Arguments($tokens) {
    foreach ($token in $tokens) {
        $arg = [string]$token
        switch ($arg) {
            { $_ -in '-Uninstall', '--uninstall' } {
                $script:uninstall = $true
            }
            { $_ -in '-Force', '--force' } {
                $script:force = $true
            }
            { $_ -in '-DryRun', '--dry-run' } {
                $script:dry = $true
            }
            { $_ -in '-Help', '--help', '-h' } {
                $script:help = $true
            }
            { $_ -in '-User', '--user' } {
                if ($script:user -or $script:project) {
                    Exit-UsageError 'Specify exactly one target.'
                }
                $script:user = $true
            }
            default {
                if ($arg.StartsWith('-', [StringComparison]::Ordinal)) {
                    Exit-UsageError "Unknown option: $(Format-Path $arg)"
                }
                if (-not $arg -or $script:user -or $script:project) {
                    Exit-UsageError 'Specify exactly one target.'
                }
                $script:project = $arg
            }
        }
    }
}

# sh: resolve_paths. Arguments: none. Reads user, project, windows, homeDir and PSScriptRoot.
# Sets project, scriptDir, target, kit and display.
function Resolve-InstallerPaths {
    if ($script:user) {
        $script:project = $script:homeDir
    } elseif (-not $script:project) {
        Exit-UsageError 'Specify exactly one target.'
    }
    $cwd = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
    $projectDisplay = Format-Path $script:project
    try {
        $root = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, [string]$script:project))
    } catch {
        Exit-UsageError "Cannot resolve target directory: $projectDisplay"
    }
    if (-not $script:project -or -not [IO.Directory]::Exists($root)) {
        if ($script:user) {
            Exit-UsageError 'Home directory does not exist or is not a directory.'
        }
        Exit-UsageError "Project directory does not exist or is not a directory: $projectDisplay"
    }

    $script:scriptDir = $PSScriptRoot
    $comparison = [StringComparison]::Ordinal
    if ($script:windows) {
        $comparison = [StringComparison]::OrdinalIgnoreCase
    }
    if ([string]::Equals($root, $script:scriptDir, $comparison) -or
        ([IO.File]::Exists([IO.Path]::Combine($root, 'kit/.claude/rules/team-governance.md')) -and
        ([IO.File]::Exists([IO.Path]::Combine($root, 'install.sh')) -or
        [IO.File]::Exists([IO.Path]::Combine($root, 'install.ps1'))))) {
        Exit-UsageError 'The kit repository cannot be the project directory.'
    }
    $script:target = [IO.Path]::Combine($root, '.claude')
    $script:kit = [IO.Path]::Combine([IO.Path]::Combine($script:scriptDir, 'kit'), '.claude')
    $script:display = Format-Path $script:target
}

# sh: kit_path. Arguments: payload relative path. Reads and sets no script state.
function Assert-KitPath($relative) {
    if (Test-ReservedPath $relative) {
        Exit-UsageError "Reserved kit path: $(Format-Path $relative)"
    }
}

# sh: read_kit. Arguments: none. Reads kit and the tree probe's inputs. Sets ioPath, payload and version.
function Read-Kit {
    $display = Format-Path $script:kit
    try {
        if ((Get-FileKind ([IO.Path]::GetDirectoryName($script:kit))) -ne 'dir' -or
            (Get-FileKind $script:kit) -ne 'dir') {
            Exit-UsageError "Unreadable kit: $display"
        }
        [string[]]$script:payload = @(Get-TreePaths $script:kit 'kit')
        [Array]::Sort($script:payload, [StringComparer]::Ordinal)
        $document = [IO.Path]::Combine($script:kit, 'rules/team-governance.md')
        $script:ioPath = $document
        $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($document))
    } catch {
        Exit-UsageError "Unreadable kit: $display"
    }
    $pattern = '\A[^\n]*\nVersion: ([0-9]+\.[0-9]+\.[0-9]+)\r?(?:\n|\z)'
    $script:version = [regex]::Match($text, $pattern).Groups[1].Value
    if (-not $script:version) {
        Exit-UsageError 'Invalid kit version on line 2 of rules/team-governance.md.'
    }
    Invoke-ForEachEntry $script:payload Assert-KitPath
}

# sh: main. Arguments: command-line tokens.
# Reads flags, PSScriptRoot, windows, home environment, versionPath and called functions' inputs.
# Sets homeDir, unixTest, precedence and the argument, target, kit, installation and plan state via the functions above.
function Invoke-Installer($tokens) {
    if (-not $PSScriptRoot) {
        $command = Get-InstallerCommand
        Exit-UsageError "Cannot resolve the script directory. Run the installer from its file: $command <ProjectDir>"
    }
    Read-Arguments $tokens
    if ($script:help) {
        Write-Usage ([Console]::Out)
        exit 0
    }
    if ($script:windows) {
        $script:homeDir = $env:USERPROFILE
        if (-not $script:homeDir) {
            $script:homeDir = $HOME
        }
    } else {
        $script:homeDir = $env:HOME
    }
    if (-not $script:windows) {
        $test = Get-Command test -CommandType Application -TotalCount 1 -ErrorAction SilentlyContinue
        if (-not $test) {
            Exit-UsageError 'Cannot find the test utility.'
        }
        $script:unixTest = $test.Source
    }

    Resolve-InstallerPaths
    Read-Kit
    $script:precedence = $script:user
    if (-not $script:precedence -and $script:homeDir) {
        $homeMarker = [IO.Path]::Combine($script:homeDir, ".claude/$script:versionPath")
        try {
            [void][IO.File]::GetAttributes($homeMarker)
            $script:precedence = $true
        } catch {
            # An inaccessible user marker does not affect the project plan.
        }
    }

    try {
        Read-Installation
        Initialize-Plan
        Write-LinkNote
    } catch {
        Exit-IoError $_.Exception
    }
    Invoke-Plan
    "$script:summary $script:display"
    Write-RecordsNote
    Write-PrecedenceNote
    exit 0
}

Invoke-Installer $args
