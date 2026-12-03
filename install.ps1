# Install, repair, upgrade or uninstall the Claude Code team governance kit.
# Target -User or an existing project; see -Help for flags.
# Exit codes: 0 success, 1 refusal, 2 usage or kit error, 3 I/O error.
# Every file inside team/pristine belongs to the installer, including the byte-exact ownership copies.
# Pristine without VERSION is an interrupted install; VERSION alone is damage.
# Retrying install, repair or upgrade resumes from complete staged writes and kit/pristine matches.
# With VERSION present, a live file without a pristine copy is adopted if its bytes match the kit.
# Retrying uninstall resumes live-then-pristine removal.
# The installer never edits an unowned file or touches .claude/team-records/.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$settings = 'rules/team-settings.md'; $versionPath = 'team/VERSION'; $pristine = 'team/pristine'
$stage = "$pristine/.install-tmp~"
$separator = [IO.Path]::DirectorySeparatorChar; $windows = $separator -eq '\'
$plan = [Collections.Generic.List[hashtable]]::new()
$removed = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$dirs = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
function Write-Usage($writer) {
    $writer.WriteLine("Usage: powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 (-User | <ProjectDir>) [-Uninstall] [-Force] [-DryRun]$([Environment]::NewLine)       powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 -Help") }
function Exit-Usage($message) { [Console]::Error.WriteLine($message); Write-Usage ([Console]::Error); exit 2 }
function Write-Precedence { if ($precedence) { [Console]::Out.WriteLine('A project install takes precedence over a user-level install in that project.') } }
function Exit-Refused($message) { [Console]::Error.WriteLine(($message -join "`n")); Write-Precedence; exit 1 }
function Exit-Foreign($path) { Exit-Refused @("Path blocks installation: $path", 'Rename or move your file, then run again.') }
function Exit-Unsafe($path, $reason) {
    if ($path -cin @((Get-TargetPath 'rules'), (Get-TargetPath 'agents')) -and (Get-Link $path)) {
        Exit-Refused @("Unsafe path: $path", 'link .claude itself instead, or replace the link with a directory') }
    Exit-Refused @("Unsafe path: $path", "$path $reason") }
function Exit-IoError {
    [Console]::Error.WriteLine("I/O error at $script:ioPath. Fix the cause (for example a locked file or a directory you cannot write), then run the same command again.")
    Write-Precedence; exit 3 }
function Read-Arguments($tokens) {
    $flags = @{ '-User' = $false; '-Uninstall' = $false; '-Force' = $false; '-DryRun' = $false; '-Help' = $false }
    $project = ''
    foreach ($token in $tokens) {
        $arg = [string]$token
        if ($arg -ieq '-User' -and ($flags['-User'] -or $project)) { Exit-Usage 'Specify exactly one target.' }
        if ($flags.ContainsKey($arg)) { $flags[$arg] = $true; continue }
        if ($arg.StartsWith('-')) { Exit-Usage "Unknown option: $arg" }
        if (-not $arg -or $flags['-User'] -or $project) { Exit-Usage 'Specify exactly one target.' }
        $project = $arg }
    if ($flags['-Help']) { Write-Usage ([Console]::Out); exit 0 }
    if (-not ($flags['-User'] -or $project)) { Exit-Usage 'Specify exactly one target.' }
    $flags['Project'] = $project; return $flags }
function Get-Link($path) {
    $item = Get-Item -LiteralPath $path -Force
    if ($item.LinkType -in 'SymbolicLink', 'Junction') { $item } }
function Get-Kind($path, [switch]$FollowTarget) {
    $script:ioPath = $path
    try { $a = [IO.File]::GetAttributes($path) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return 'missing' }
    if (($a -band [IO.FileAttributes]::ReparsePoint) -and ($link = Get-Link $path)) {
        if (-not $FollowTarget -or -not $link.Target) { return 'other' }
        $destination = [IO.Path]::Combine([IO.Path]::GetDirectoryName($path), [string](@($link.Target)[0]))
        if ([IO.Directory]::Exists($destination)) { return 'dir' }; return 'other' }
    if ($a -band [IO.FileAttributes]::Directory) { return 'dir' }
    if ($a -band [IO.FileAttributes]::Device) { return 'other' }
    if (-not $windows) {
        $PSNativeCommandUseErrorActionPreference = $false; & $unixTest -f $path
        if ($LASTEXITCODE -ne 0) { return 'other' } }
    return 'file' }
function Get-TargetPath($rel) {
    if ($rel -ceq '.') { $target } else { [IO.Path]::Combine($target, $rel.Replace([char]'/', $separator)) } }
function Get-Parent($rel) { if ($rel.Contains('/')) { $rel.Substring(0, $rel.LastIndexOf('/')) } else { '.' } }
function Get-TargetKind($rel) {
    if ($rel -cne '.') {
        $parent = Get-Parent $rel; $kind = Get-TargetKind $parent
        if ($kind -eq 'missing') { return 'missing' }
        if ($kind -ne 'dir') { return 'blocked' } }
    if ($removed.Contains($rel)) { return 'missing' }
    Get-Kind (Get-TargetPath $rel) -FollowTarget:($rel -ceq '.') }
function Get-Tree($root, [switch]$KitTree, $prefix = '') {
    foreach ($entry in (Get-ChildItem -LiteralPath $root -Force)) {
        $rel = "$prefix$($entry.Name)"
        $kind = Get-Kind $entry.FullName
        if ($kind -eq 'file' -and $entry.Name -cnotlike '*.md') { continue }
        if ($entry.Name -cnotmatch '\A[A-Za-z0-9._-]+\z' -or $kind -notin 'file', 'dir') {
            [Console]::Error.WriteLine("Unreadable or unsupported path: $($entry.FullName)"); throw 'Unsupported path.' }
        if ($kind -eq 'dir') { Get-Tree $entry.FullName -KitTree:$KitTree -Prefix "$rel/" }
        else {
            if ($KitTree) { [IO.File]::OpenRead($entry.FullName).Dispose() }
            $rel } } }
function Test-Reserved($rel) { $rel -imatch '\A(?:team-records\.*(?:/|\z)|team\.*\z|team\.*/(?:VERSION|pristine)\.*(?:/|\z))' }
function Read-Version($path, [switch]$KitVersion) {
    $script:ioPath = $path; $text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($path))
    $pattern = '\A([0-9]+\.[0-9]+\.[0-9]+)\r?\n\z'
    if ($KitVersion) { $pattern = '\A[^\n]*\nVersion: ([0-9]+\.[0-9]+\.[0-9]+)\r?(?:\n|\z)' }
    [regex]::Match($text, $pattern).Groups[1].Value }
function Read-Fable($path) {
    try { $text = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($path)) } catch { return 'unreadable' }
    $value = [regex]::Match($text, '(?m)^Fable:[ \t]*([^\n]*?)\r?$').Groups[1].Value
    if ($value) { $value } else { 'unreadable' } }
function Test-Newer($old, $version) {
    $a = $old.Split('.'); $b = $version.Split('.')
    for ($i = 0; $i -lt 3; $i++) {
        $left = $a[$i].TrimStart([char]'0'); $right = $b[$i].TrimStart([char]'0')
        if ($left.Length -ne $right.Length) { return $left.Length -gt $right.Length }
        $order = [string]::CompareOrdinal($left, $right); if ($order) { return $order -gt 0 }
    }
    return $false }
function Test-SameBytes($path, $expected) {
    $script:ioPath = $path
    $actual = [IO.File]::ReadAllBytes($path)
    if ($expected -is [string]) { $expected = [IO.File]::ReadAllBytes($expected) }
    if ($actual.Length -ne $expected.Length) { return $false }
    for ($i = 0; $i -lt $actual.Length; $i++) { if ($actual[$i] -ne $expected[$i]) { return $false } }
    return $true }
function Exit-Damaged($missing) {
    $kitFiles = ($payload | ForEach-Object { Get-TargetPath $_ }) -join ', '
    Exit-Refused @("Damaged installation: missing $missing.",
        "Note your Fable: value in $(Get-TargetPath $settings), then delete $(Get-TargetPath $versionPath) and every kit file ($kitFiles), then run again.") }
function Read-Installation {
    if ((Get-TargetKind '.') -notin 'dir', 'missing') { Exit-Unsafe $target 'must be a directory or a link to a directory.' }
    $absent = @{ Version = ''; Files = @(); Present = $false; Staged = $false }
    $teamKind = Get-TargetKind 'team'; if ($teamKind -eq 'file' -and $uninstall) { return $absent }
    if ($teamKind -eq 'file') { Exit-Foreign $script:ioPath }
    if ($teamKind -eq 'other') { Exit-Unsafe $script:ioPath 'must be a directory and cannot be a link.' }
    $a = Get-TargetKind $pristine; $b = Get-TargetKind $versionPath
    if ($a -eq 'missing' -and $b -eq 'missing') { return $absent }
    $copies = Get-TargetPath $pristine; $marker = Get-TargetPath $versionPath
    if ($a -eq 'missing' -and $b -eq 'file') { Exit-Damaged $copies }
    if ($a -ne 'dir' -or $b -notin 'file', 'missing') { Exit-Refused @("Unsafe ownership markers: $copies and $marker", "$copies must be a directory and $marker must be a regular file if present. Neither may be a link.") }
    $stored = ''; if ($b -eq 'file') { $stored = Read-Version $marker }
    if ($b -eq 'file' -and -not $stored) { Exit-Refused @("Invalid installed version: $marker", "Restore a single version number (major.minor.patch) in $marker, then run again.") }
    $staged = Get-TargetKind $stage; if ($staged -notin 'missing', 'file') { Exit-Unsafe $script:ioPath 'must be a regular file and cannot be a link.' }
    try { [string[]]$files = @(Get-Tree $copies); [Array]::Sort($files, [StringComparer]::Ordinal)
        return @{ Version = $stored; Files = $files; Present = $true; Staged = ($staged -eq 'file') } }
    catch { Exit-Unsafe $copies 'must contain only readable directories and supported paths, without links.' } }
function Add-Action($action, $role, $rel) {
    $plan.Add(@{ Action = $action; Role = $role; Relative = $rel })
    if ($action -eq 'remove') { [void]$removed.Add($rel) } }
function Add-Parents($rel) {
    if ($dirs.Contains($rel)) { return }
    $kind = Get-TargetKind $rel; if ($kind -eq 'dir') { return }
    if ($kind -eq 'file') { Exit-Foreign $script:ioPath }
    if ($kind -ne 'missing') { Exit-Unsafe $script:ioPath 'blocks access to a directory or is a link.' }
    if ($rel -cne '.') { Add-Parents (Get-Parent $rel) }
    Add-Action create dir $rel; [void]$dirs.Add($rel) }
function Add-Obsolete {
    $modified = foreach ($rel in $owned.Files) {
        $path = Get-TargetPath $rel; if (Test-Reserved $rel) { Exit-Unsafe (Get-TargetPath "$pristine/$rel") 'is in a reserved location for kit ownership.' }
        $kind = Get-TargetKind $rel
        if ($kind -notin 'file', 'missing') { Exit-Unsafe $script:ioPath 'blocks access to an owned file or is not a regular file.' }
        if ($kind -eq 'file' -and -not $force -and $rel -cne $settings -and
            -not (Test-SameBytes $path (Get-TargetPath "$pristine/$rel")) -and
            ($payload -cnotcontains $rel -or -not (Test-SameBytes $path (Join-Path $kit $rel)))) { $path }
        if (-not $uninstall -and $payload -ccontains $rel) { continue }
        if (-not $uninstall -and $rel -ceq $settings) { if ($kind -eq 'file') { Add-Action keep live $rel }; continue }
        if ($kind -eq 'file') { Add-Action remove live $rel }
        Add-Action remove copy "$pristine/$rel" }
    if ($modified) { Exit-Refused (@('Modified owned files:', 'Run with --force / -Force to overwrite or remove them, or restore them.') + $modified) } }
function Add-Copies($role, $create) {
    foreach ($rel in $payload) {
        $dest = $rel; if ($role -eq 'copy') { $dest = "$pristine/$rel" }
        $kind = Get-TargetKind $dest; $path = $script:ioPath
        if ($create -ne ($kind -eq 'missing')) { continue }
        if ($kind -eq 'blocked' -and (Get-Kind $path) -eq 'file') { Exit-Foreign $path }
        if ($kind -in 'other', 'blocked') { Exit-Unsafe $path 'is a link or an unsupported file type.' }
        if ($kind -ne 'missing' -and $owned.Files -cnotcontains $rel) {
            if ($role -eq 'live' -and $kind -eq 'file' -and $old -and
                (Get-TargetKind "$pristine/$rel") -eq 'missing' -and (Test-SameBytes $path (Join-Path $kit $rel))) { Add-Action keep live $rel; continue }
            if ($role -eq 'live' -and $rel -ceq $settings) { $path += ' (note your Fable value first)' }
            $foreign.Add($path); continue
        }
        if ($kind -eq 'missing') { Add-Parents (Get-Parent $dest); Add-Action create $role $dest; continue }
        if ($kind -ne 'file') { Exit-Unsafe $path 'must be a regular file and cannot be a link.' }
        if (($role -eq 'live' -and $rel -ceq $settings) -or (Test-SameBytes $path (Join-Path $kit $rel))) { Add-Action keep $role $dest }
        else { Add-Action update $role $dest }
    } }
function Add-PristineCleanup($path) {
    $script:ioPath = $path; $files = @([IO.Directory]::GetFiles($path))
    [string[]]$keys = @(foreach ($file in $files) { [BitConverter]::ToString([Text.Encoding]::UTF8.GetBytes($file)) })
    [Array]::Sort($keys, $files, [StringComparer]::Ordinal)
    foreach ($file in $files) {
        $rel = $file.Substring($target.Length + 1).Replace($separator, [char]'/')
        if ($rel -cne $stage -and $rel -cnotlike '*.md') { Add-Action remove junk $rel } }
    Add-Action remove dir ($path.Substring($target.Length + 1).Replace($separator, [char]'/')) }
function Add-Uninstall {
    $copies = Get-TargetPath $pristine
    [string[]]$subdirs = @(Get-ChildItem -LiteralPath $copies -Recurse -Directory -Force | ForEach-Object { $_.FullName.Substring($target.Length + 1).Replace($separator, [char]'/') })
    [Array]::Sort($subdirs, [StringComparer]::Ordinal); [Array]::Reverse($subdirs)
    Add-EmptyDirs @('rules', 'agents')
    if ($old) { Add-Action remove version $versionPath }
    foreach ($rel in $subdirs) { Add-PristineCleanup (Get-TargetPath $rel) }
    Add-PristineCleanup $copies; Add-EmptyDirs @('team', '.') }
function Add-EmptyDirs($paths) {
    foreach ($rel in $paths) {
        try {
            $path = Get-TargetPath $rel
            if ((Get-TargetKind $rel) -ne 'dir' -or ($rel -ceq '.' -and (Get-Link $path))) { continue }
            $remaining = [IO.Directory]::GetFileSystemEntries($path).Where({
                -not $removed.Contains($_.Substring($target.Length + 1).Replace($separator, [char]'/')) }, 'First')
        } catch { continue }
        if (-not $remaining) { Add-Action remove dir $rel } } }
function Set-Writable($path) {
    $attributes = [IO.File]::GetAttributes($path)
    if ($attributes -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($path, ($attributes -band (-bnot [IO.FileAttributes]::ReadOnly))) } }
function Invoke-Plan {
    $scratch = Get-TargetPath $stage
    foreach ($item in $plan) {
        $rel = $item.Relative; $path = Get-TargetPath $rel; $script:ioPath = $path
        if ($item.Action -eq 'keep') { continue }
        if ($item.Action -eq 'update' -or ($item.Action -eq 'remove' -and $item.Role -ne 'dir')) { Set-Writable $path }
        if ($item.Role -eq 'dir') {
            if ($item.Action -eq 'create') { [void][IO.Directory]::CreateDirectory($path) } else { [IO.Directory]::Delete($path) }
        } elseif ($item.Action -eq 'remove') { [IO.File]::Delete($path) }
        else {
            if ($item.Role -eq 'copy') { $rel = $rel.Substring($pristine.Length + 1) }
            if ($item.Role -eq 'version') { [IO.File]::WriteAllBytes($scratch, [Text.Encoding]::ASCII.GetBytes("$version`n")) }
            else { [IO.File]::WriteAllBytes($scratch, [IO.File]::ReadAllBytes((Join-Path $kit $rel))); Set-Writable $scratch }
            if ($item.Action -eq 'create') { [IO.File]::Move($scratch, $path) }
            else { [IO.File]::Replace($scratch, $path, [NullString]::Value) } } } }
function Get-Summary($applied, $proposed) { if ($dry) { "would $proposed" } else { $applied } }
$options = Read-Arguments $args
$user = $options['-User']; $uninstall = $options['-Uninstall']; $force = $options['-Force']; $dry = $options['-DryRun']
$homeDir = $env:USERPROFILE; if (-not $homeDir) { $homeDir = $HOME }
$project = $options['Project']; if ($user) { $project = $homeDir; if (-not $project) { Exit-Usage 'Home directory does not exist or is not a directory.' } }
$cwd = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
try { $root = [IO.Path]::GetFullPath([IO.Path]::Combine($cwd, $project)) } catch { Exit-Usage "Cannot resolve target directory: $project" }
if (-not [IO.Directory]::Exists($root)) {
    if ($user) { Exit-Usage 'Home directory does not exist or is not a directory.' }
    Exit-Usage "Project directory does not exist or is not a directory: $project" }
if ($root -ceq $PSScriptRoot -or ([IO.File]::Exists((Join-Path $root 'kit/.claude/rules/team-governance.md')) -and
    ([IO.File]::Exists((Join-Path $root 'install.sh')) -or [IO.File]::Exists((Join-Path $root 'install.ps1'))))) {
    Exit-Usage 'The kit repository cannot be the project directory.' }
$target = Join-Path $root '.claude'; $kitParent = Join-Path $PSScriptRoot 'kit'; $kit = Join-Path $kitParent '.claude'
try {
    if (-not $windows) { $unixTest = (Get-Command test -CommandType Application -TotalCount 1).Source }
    if ((Get-Kind $kitParent) -ne 'dir' -or (Get-Kind $kit) -ne 'dir') { Exit-Usage "Unreadable kit: $kit" }
    [string[]]$payload = @(Get-Tree $kit -KitTree); [Array]::Sort($payload, [StringComparer]::Ordinal)
    $version = Read-Version (Join-Path $kit 'rules/team-governance.md') -KitVersion
} catch { Exit-Usage "Unreadable kit: $kit" }
if (-not $version) { Exit-Usage 'Invalid kit version on line 2 of rules/team-governance.md.' }
foreach ($rel in $payload) { if (Test-Reserved $rel) { Exit-Usage "Reserved kit path: $rel" } }
$precedence = $user
try { if ($homeDir) { [void][IO.File]::GetAttributes([IO.Path]::Combine($homeDir, '.claude/team/VERSION')); $precedence = $true } } catch { }
try {
    $owned = Read-Installation; $old = $owned.Version
    if ($uninstall -and -not $owned.Present) { $summary = Get-Summary 'not installed' 'do nothing (not installed)' }
    else {
        if (-not $uninstall -and -not $force -and $old -and (Test-Newer $old $version)) {
            Exit-Refused @("Installed version $old is newer than kit version $version.", 'Use the newer kit or run with --force / -Force.') }
        Add-Obsolete
        if ($owned.Staged) { Add-Action remove temp $stage }
        if ($uninstall) { Add-Uninstall; $summary = Get-Summary ("uninstalled $old".TrimEnd()) ("uninstall $old".TrimEnd()) }
        else {
            $foreign = [Collections.Generic.List[string]]::new()
            Add-Copies copy $true
            Add-Copies live $false
            Add-Copies copy $false
            if (-not $old) { Add-Action create version $versionPath }
            elseif (Test-SameBytes (Get-TargetPath $versionPath) ([Text.Encoding]::ASCII.GetBytes("$version`n"))) { Add-Action keep version $versionPath }
            else { Add-Action update version $versionPath }
            Add-Copies live $true
            if ($foreign.Count) { Exit-Refused (@('Foreign kit paths:', 'Rename or move your file, then run again.') + $foreign.ToArray()) }
            if (-not $old) { $summary = Get-Summary "installed $version" "install $version" }
            elseif ($old -cne $version) { $summary = Get-Summary "upgraded $version" "upgrade $version" }
            elseif ($plan.Where({ $_.Action -ne 'keep' }, 'First').Count) { $summary = Get-Summary "repaired $version" "repair $version" }
            else { $summary = Get-Summary "unchanged $version" "leave $version unchanged" } } }
} catch { Exit-IoError }
foreach ($item in $plan) {
    $prefix = ''; if ($dry -and $item.Action -ne 'keep') { $prefix = 'would ' }
    $path = Get-TargetPath $item.Relative; $suffix = ''
    if ($item.Action -eq 'remove' -and $item.Relative -ceq $settings) { $suffix = " (Fable: $(Read-Fable $path))" }
    "$prefix$($item.Action) $($path.Replace("`n", '\n'))$suffix" }
if (-not $dry) { try { Invoke-Plan } catch { Exit-IoError } }
"$summary $($target.Replace("`n", '\n'))"
$records = Join-Path $target 'team-records'
if ($uninstall -and (Test-Path -LiteralPath $records)) { "Records were kept at $($records.Replace("`n", '\n'))$separator." }
elseif (-not $uninstall -and -not $user) { "Records are written to $($records.Replace("`n", '\n'))$separator and are yours to commit or ignore." }
Write-Precedence; exit 0
