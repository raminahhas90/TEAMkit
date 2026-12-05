#!/bin/sh
# Run the installer properties in isolated projects using the root and next kits.
export LC_ALL=C
CDPATH=
repo=$(cd -P -- "$(dirname -- "$0")/.." && pwd -P) || exit 1
suite=$(mktemp -d "${TMPDIR:-/tmp}/team-kit-tests.XXXXXX") || exit 1
trap 'rm -rf -- "$suite"' 0
trap 'exit 1' HUP INT TERM

document=rules/team-governance.md
settings=rules/team-settings.md
agent=agents/team-sonnet-high.md
record=team-records/2026-01-01-example.md
passed=0 failed=0 skipped=0

fail() { printf '%s\n' "$*" >&2; exit 1; }
run() {
    expected_exit=$1
    installer=$2
    shift 2
    actual_exit=0
    (cd -- "$run_dir" && HOME="$test_home" sh "$installer/install.sh" "$@" </dev/null) > "$output" 2>&1 || actual_exit=$?
    if [ "$actual_exit" -ne "$expected_exit" ]; then
        fail "Expected exit $expected_exit, got $actual_exit for $*: $(cat "$output")"
    fi
}
no_writes() {
    if grep -Eq '^(create|update|remove) ' "$output"; then fail 'Installer reported a write'; fi
}
expect_dry_actions() {
    grep -Eq '^would (create|update|remove) ' "$output" || fail 'No dry-run action printed'
    grep -q "^would $1 " "$output" || fail 'Dry-run summary missing'
    no_writes
}
same_file() { cmp -s "$1" "$2" || fail "Different or missing file: $1"; }
same_tree() { diff -r "$1" "$2" || fail "Tree differs: $1"; }
absent() { [ ! -e "$1" ] && [ ! -L "$1" ] || fail "Unexpected path: $1"; }
fixture() {
    mkdir -p "${1%/*}"
    printf 'User \303\251\r\nLast line' > "$1"
}
version() {
    awk 'NR == 2 { sub(/\r$/, ""); sub(/^Version: /, ""); print; exit }' \
        "$1/kit/.claude/$document"
}
expect_version() {
    printf '%s\n' "$(version "$2")" > "$case_dir/version"
    same_file "$1/.claude/team/VERSION" "$case_dir/version"
}
expect_install() {
    mkdir "$case_dir/expected"
    cp -R "$2/kit/.claude" "$case_dir/expected/.claude"
    mkdir -p "$case_dir/expected/.claude/team"
    cp -R "$2/kit/.claude" "$case_dir/expected/.claude/team/pristine"
    printf '%s\n' "$(version "$2")" > "$case_dir/expected/.claude/team/VERSION"
    same_tree "$1" "$case_dir/expected"
}
keep_fable_off() {
    sed 's/^Fable: [^[:cntrl:]]*/Fable: off/' "$1/.claude/$settings" > "$case_dir/settings"
    grep -q '^Fable: off' "$case_dir/settings" || fail 'Fable setting is missing'
    cp "$case_dir/settings" "$1/.claude/$settings"
}
copy_kit() {
    next="$case_dir/${1:-next [a] repo}"
    mkdir "$next"
    cp "$repo/install.sh" "$repo/install.ps1" "$next/"
    cp -R "$repo/kit" "$next/kit"
}
make_read_only() {
    find "$1" -type f -exec chmod a-w {} + || exit 77
    find "$1" -type f -print > "$case_dir/read-only-files"
    while IFS= read -r file; do [ ! -w "$file" ] || exit 77; done < "$case_dir/read-only-files"
}
make_next() {
    copy_kit
    current=$(version "$repo")
    next_version="1${current%%.*}.0.0"
    sed "2s/^Version: [0-9.][0-9.]*/Version: $next_version/; 1s/$/ (next)/" \
        "$repo/kit/.claude/$document" > "$next/kit/.claude/$document"
    rm "$next/kit/.claude/team/RECORD.md"
    printf '# Extra\n' > "$next/kit/.claude/team/EXTRA.md"
}
delete_live() {
    (cd -- "$repo/kit/.claude" && find . -type f) > "$case_dir/payload"
    while IFS= read -r rel; do rm "$1/.claude/$rel"; done < "$case_dir/payload"
}
interrupted_install() {
    run 0 "$repo" "$1"
    rm "$1/.claude/team/VERSION"
    delete_live "$1"
}
interrupted_upgrade() {
    run 0 "$repo" "$1"
    cp "$next/kit/.claude/$document" "$1/.claude/$document"
    cp "$next/kit/.claude/$agent" "$1/.claude/$agent"
}
repo_entries() { find "$repo/." ! -name . -prune | sort; }
snapshot_repo() {
    repo_entries > "$case_dir/repo-entries"
    if [ -d "$repo/.claude" ]; then cp -R "$repo/.claude" "$before"; fi
}
same_repo() {
    repo_entries > "$case_dir/after-entries"
    same_file "$case_dir/after-entries" "$case_dir/repo-entries"
    if [ -d "$before" ]; then same_tree "$repo/.claude" "$before"; else absent "$repo/.claude"; fi
}
check_usage() {
    run 2 "$repo" "$@"
    same_tree "$project" "$empty"
    same_tree "$test_home" "$empty"
    same_tree "$run_dir" "$empty"
    absent "$missing"
    same_repo
}

run_locked() {
    command -v powershell >/dev/null 2>&1 || exit 77
    shell=$(command -v sh) || exit 77
    case "$shell" in *.exe) ;; *) shell="$shell.exe";; esac
    lock_path=$(cygpath -w "$live") && shell_path=$(cygpath -w "$shell") && [ -x "$shell" ] || exit 77
    actual_exit=0
    (
        cd -- "$run_dir"
        HOME="$test_home" TEAM_KIT_TEST_LOCK="$lock_path" TEAM_KIT_TEST_SH="$shell_path" \
        TEAM_KIT_TEST_SCRIPT="$repo/install.sh" TEAM_KIT_TEST_PROJECT="$project" \
        MSYS2_ENV_CONV_EXCL='HOME;TEAM_KIT_TEST_SCRIPT;TEAM_KIT_TEST_PROJECT' \
        powershell -NoProfile -NonInteractive -Command '
            try { $lock = [IO.File]::Open($env:TEAM_KIT_TEST_LOCK, "Open", "ReadWrite", "None") } catch { exit 77 }
            try {
                try { [IO.File]::OpenRead($env:TEAM_KIT_TEST_LOCK).Dispose(); exit 77 }
                catch [IO.IOException] { if (($_.Exception.GetBaseException().HResult -band 0xffff) -ne 32) { exit 77 } }
                & $env:TEAM_KIT_TEST_SH $env:TEAM_KIT_TEST_SCRIPT $env:TEAM_KIT_TEST_PROJECT --force
                exit $LASTEXITCODE
            } finally { $lock.Dispose() }
        ' </dev/null
    ) > "$output" 2>&1 || actual_exit=$?
    [ "$actual_exit" -ne 77 ] || exit 77
    [ "$actual_exit" -eq 3 ] || fail "Expected exit 3 under the file lock, got $actual_exit: $(cat "$output")"
}

make_link() {
    trap 'if [ -L "$link" ]; then rm -f -- "$link"; fi' 0
    MSYS=winsymlinks:nativestrict ln -s "$destination" "$link" 2>/dev/null || :
    if [ ! -L "$link" ] && command -v cygpath >/dev/null 2>&1; then
        # Git Bash can leave an empty copy where the link should be.
        if [ -d "$link" ]; then rmdir -- "$link" || exit 77; fi
        if link_windows=$(cygpath -w "$link") && destination_windows=$(cygpath -w "$destination"); then
            MSYS2_ARG_CONV_EXCL=/J cmd //c mklink /J "$link_windows" "$destination_windows" >/dev/null 2>&1 || :
        fi
    fi
    [ -L "$link" ] || exit 77
}

check_case() {
    case "$1" in
        C01)
            run 0 "$repo" "$project"
            expect_install "$project" "$repo" ;;
        C02)
            run 0 "$repo" "$project"
            cp -R "$project" "$before"
            run 0 "$repo" "$project"
            no_writes
            grep -q '^unchanged ' "$output" || fail 'Second install did not report unchanged'
            same_tree "$project" "$before" ;;
        C03)
            run 0 "$repo" "$project"
            run 0 "$repo" "$project" --uninstall
            same_tree "$project" "$empty" ;;
        C04)
            set -- CLAUDE.md AGENTS.md .claude/settings.json .claude/agents/my-agent.md .claude/rules/mine.md
            for rel do fixture "$project/$rel"; done
            cp -R "$project" "$before"
            run 0 "$repo" "$project"
            for rel do same_file "$project/$rel" "$before/$rel"; done
            run 0 "$repo" "$project" --uninstall
            same_tree "$project" "$before" ;;
        C05)
            fixture "$project/.claude/agents/team-opus-high.md"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -Fxq 'Rename or move your file, then run again.' "$output" || fail 'Foreign-path remedy missing'
            same_tree "$project" "$before"
            run 1 "$repo" "$project" --force
            same_tree "$project" "$before" ;;
        C06)
            run 0 "$repo" "$project"
            live="$project/.claude/$document"
            fixture "$live"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            remedy="Run with --force / -Force to overwrite or remove them, or restore them from $project/.claude/team/pristine/."
            grep -Fxq "$remedy" "$output" || fail 'Modified-file remedy missing'
            same_tree "$project" "$before"
            run 0 "$repo" "$project" --force --dry-run
            grep -Fxq "would update $live (modified)" "$output" || fail 'Dry-run update did not report a modification'
            no_writes
            same_tree "$project" "$before"
            run 0 "$repo" "$project" --force
            same_file "$live" "$repo/kit/.claude/$document"
            fixture "$live"
            run 1 "$repo" "$project" --uninstall
            same_tree "$project" "$before"
            run 0 "$repo" "$project" --uninstall --force
            grep -Fxq "remove $live (modified)" "$output" || fail 'Forced removal did not report a modification'
            same_tree "$project" "$empty" ;;
        C07)
            run 0 "$repo" "$project"
            keep_fable_off "$project"
            run 0 "$repo" "$project"
            same_file "$project/.claude/$settings" "$case_dir/settings"
            run 0 "$repo" "$project" --uninstall
            grep -Eq '^remove .*team-settings\.md \(Fable: off\)$' "$output" || fail 'Removed settings did not report Fable: off'
            absent "$project/.claude/$settings"
            run 0 "$repo" "$project"
            printf '\nFable: on\n' >> "$project/.claude/$settings"
            run 0 "$repo" "$project" --uninstall
            grep -Fxq "remove $project/.claude/$settings (Fable: unreadable)" "$output" || fail 'Duplicate Fable lines were not reported as unreadable'
            absent "$project/.claude/$settings" ;;
        C08)
            make_next
            run 0 "$repo" "$project"
            keep_fable_off "$project"
            run 0 "$next" "$project"
            same_file "$project/.claude/$document" "$next/kit/.claude/$document"
            absent "$project/.claude/team/RECORD.md"
            absent "$project/.claude/team/pristine/team/RECORD.md"
            same_file "$project/.claude/team/EXTRA.md" "$next/kit/.claude/team/EXTRA.md"
            expect_version "$project" "$next"
            same_file "$project/.claude/$settings" "$case_dir/settings"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            same_tree "$project" "$before"
            run 0 "$repo" "$project" --force
            grep -q '^downgraded ' "$output" || fail 'Forced downgrade summary missing'
            expect_version "$project" "$repo" ;;
        C09)
            make_next
            fixture "$project/.claude/$record"
            fixture "$before/.claude/$record"
            run 0 "$repo" "$project"
            same_file "$project/.claude/$record" "$before/.claude/$record"
            rm "$project/.claude/$agent"
            run 0 "$repo" "$project"
            same_file "$project/.claude/$record" "$before/.claude/$record"
            run 0 "$next" "$project"
            same_file "$project/.claude/$record" "$before/.claude/$record"
            run 0 "$next" "$project" --uninstall
            same_tree "$project" "$before" ;;
        C10)
            make_next
            run 0 "$repo" "$project" --dry-run
            expect_dry_actions install
            same_tree "$project" "$empty"
            run 0 "$repo" "$project"
            cp -R "$project" "$case_dir/before-upgrade"
            run 0 "$next" "$project" --dry-run
            expect_dry_actions upgrade
            same_tree "$project" "$case_dir/before-upgrade"
            rm "$project/.claude/$agent"
            cp -R "$project" "$case_dir/before-repair"
            run 0 "$repo" "$project" --dry-run
            expect_dry_actions repair
            same_tree "$project" "$case_dir/before-repair"
            run 0 "$repo" "$project"
            fixture "$project/.claude/$document"
            cp -R "$project" "$before"
            run 1 "$repo" "$project" --uninstall --dry-run
            same_tree "$project" "$before" ;;
        C11)
            test_home=$project
            run 0 "$repo" --user
            grep -Fxq "Records are written to each project's .claude/team-records/ and are yours to commit or ignore." "$output" || fail 'User-level records note missing'
            expect_install "$test_home" "$repo"
            cp -R "$test_home" "$before"
            run 0 "$repo" --user
            no_writes
            same_tree "$test_home" "$before"
            run 0 "$repo" --user --uninstall
            same_tree "$test_home" "$empty" ;;
        C12)
            snapshot_repo
            missing="$case_dir/missing [a] project"
            check_usage
            check_usage --user "$project"
            check_usage "$missing"
            check_usage "$project" --unknown
            check_usage "$repo" ;;
        C13)
            run 0 "$repo" "$project"
            rm -rf -- "$project/.claude/team/pristine"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -Eq '^Note your Fable: value in .*team-settings\.md, then delete ' "$output" || fail 'Damaged-installation remedy missing'
            same_tree "$project" "$before"
            run 1 "$repo" "$project" --uninstall
            same_tree "$project" "$before" ;;
        C14)
            run 0 "$repo" "$project"
            rm "$project/.claude/$agent"
            run 0 "$repo" "$project"
            same_file "$project/.claude/$agent" "$repo/kit/.claude/$agent" ;;
        C15)
            fixture "$project/.claude/agents/my-agent.md"
            fixture "$project/.claude/rules/mine.md"
            cp -R "$project" "$before"
            run 0 "$repo" "$project"
            run 0 "$repo" "$project" --uninstall
            same_tree "$project" "$before" ;;
        C16)
            other="$case_dir/other [a] project"
            mkdir "$other"
            interrupted_install "$project"
            run 0 "$repo" "$project"
            expect_install "$project" "$repo"
            interrupted_install "$other"
            run 0 "$repo" "$other" --uninstall
            same_tree "$other" "$empty" ;;
        C17)
            make_next
            printf '\nNext agent revision.\n' >> "$next/kit/.claude/$agent"
            other="$case_dir/other [a] project"
            clean="$case_dir/clean [a] project"
            mkdir "$other" "$clean"
            interrupted_upgrade "$project"
            run 0 "$next" "$project"
            run 0 "$next" "$clean"
            same_tree "$project" "$clean"
            interrupted_upgrade "$other"
            run 0 "$next" "$other" --uninstall
            same_tree "$other" "$empty" ;;
        C18)
            run 0 "$repo" "$project"
            run 0 "$repo" "$project" --uninstall
            if grep -q '^Records were kept ' "$output"; then fail 'Records note printed without records'; fi
            run 0 "$repo" "$project"
            mkdir "$project/.claude/team-records"
            run 0 "$repo" "$project" --uninstall
            grep -q '^Records were kept ' "$output" || fail 'Records note missing' ;;
        C19)
            run 0 "$repo" "$project"
            live="$project/.claude/$document"
            fixture "$live"
            if command -v cygpath >/dev/null 2>&1; then
                run_locked
            else
                [ "$(id -u)" -ne 0 ] || exit 77
                (
                    rules="${live%/*}"
                    trap 'chmod u+w "$rules"' 0
                    chmod a-w "$rules" || exit 77
                    [ ! -w "$rules" ] || exit 77
                    run 3 "$repo" "$project" --force
                )
            fi
            message="I/O error at $live. Fix the cause (for example a locked file or a directory you cannot write), then run the same command again."
            tr -d '\r' < "$output" | TEAM_KIT_TEST_IO_MESSAGE="$message" awk '
                $0 == ENVIRON["TEAM_KIT_TEST_IO_MESSAGE"] {
                    if ((getline) > 0 && /^Cause: ./) found = 1
                    exit
                }
                END { exit !found }
            ' || fail 'I/O error did not give retry instructions followed by a cause'
            run 0 "$repo" "$project" --force
            same_file "$live" "$repo/kit/.claude/$document" ;;
        C20)
            make_next
            fixture "$next/kit/.claude/agents/.DS_Store"
            fixture "$project/.claude/.DS_Store"
            cp -R "$project" "$before"
            run 0 "$next" "$project"
            same_file "$project/.claude/.DS_Store" "$before/.claude/.DS_Store"
            junk=$(find "$project/.claude/team/pristine" -name .DS_Store)
            [ -z "$junk" ] || fail '.DS_Store was copied to pristine'
            if grep -Fq '.DS_Store' "$output"; then fail '.DS_Store was reported as owned'; fi
            junk="$project/.claude/team/pristine/agents/Thumbs.db"
            fixture "$junk"
            run 0 "$next" "$project" --uninstall --dry-run
            grep -Fxq "would remove $junk" "$output" || fail 'Pristine junk missing from dry-run output'
            [ -f "$junk" ] || fail 'Dry run removed pristine junk'
            run 0 "$next" "$project" --uninstall
            grep -Fxq "remove $junk" "$output" || fail 'Pristine junk missing from uninstall output'
            if grep -Fq '.DS_Store' "$output"; then fail '.DS_Store was reported as owned'; fi
            same_tree "$project" "$before" ;;
        C21)
            linked_project="$case_dir/linked-target"
            destination="$linked_project/.claude"
            link="$project/.claude"
            mkdir -p "$destination"
            make_link
            run 0 "$repo" "$project"
            [ "$(grep -c '^Note: .* is a link to ' "$output")" -eq 1 ] || fail 'Expected exactly one link note'
            link_target=$(cd -P -- "$destination" && pwd -P) || fail 'Cannot resolve link destination'
            link_note=$(grep '^Note: .* is a link to ' "$output")
            case "$link_note" in
                *" is a link to $link_target.") ;;
                *) fail "Expected link note to end with ' is a link to $link_target.'" ;;
            esac
            expect_install "$linked_project" "$repo"
            run 0 "$repo" "$project" --uninstall
            [ -L "$link" ] && [ -d "$destination" ] || fail 'Target link or directory was removed'
            same_tree "$destination" "$empty" ;;
        C22)
            copy_kit 'read-only [a] repo'
            kit="$next/kit/.claude"
            sed '2s/^Version: [0-9.][0-9.]*/Version: 0.0.0/; 1s/$/ (read-only)/' \
                "$repo/kit/.claude/$document" > "$kit/$document"
            (
                trap 'find "$kit" -type f -exec chmod u+w {} +' 0
                make_read_only "$kit"
                run 0 "$next" "$project"
            )
            (cd -- "$kit" && find . -type f -name '*.md') > "$case_dir/payload"
            while IFS= read -r rel; do
                for installed in "$project/.claude/$rel" "$project/.claude/team/pristine/$rel"; do
                    same_file "$installed" "$kit/$rel"
                    [ -n "$(find "$installed" -perm -200 -print)" ] || fail "Kit file is not writable by its owner: $installed"
                done
            done < "$case_dir/payload"
            run 0 "$repo" "$project"
            grep -q '^upgraded ' "$output" || fail 'Writable kit did not upgrade'
            expect_version "$project" "$repo"
            same_file "$project/.claude/$document" "$repo/kit/.claude/$document"
            same_file "$project/.claude/team/pristine/$document" "$repo/kit/.claude/$document"
            make_next
            (
                target="$project/.claude"
                trap '[ ! -d "$target" ] || find "$target" -type f -exec chmod u+w {} +' 0
                make_read_only "$target"
                run 0 "$next" "$project"
                same_file "$target/$document" "$next/kit/.claude/$document"
                make_read_only "$target"
                run 0 "$next" "$project" --uninstall
                same_tree "$project" "$empty"
            ) ;;
        C23)
            run 0 "$repo" "$project"
            cp -R "$project" "$before"
            stage="$project/.claude/team/pristine/.install-tmp~"
            fixture "$stage"
            run 0 "$repo" "$project"
            absent "$stage"
            same_tree "$project" "$before" ;;
        C24)
            mkdir -p "$project/.claude/team"
            cp -R "$project" "$before"
            run 0 "$repo" "$project" --uninstall
            grep -Fxq "not installed $project/.claude" "$output" || fail 'Not-installed summary missing'
            same_tree "$project" "$before" ;;
        C25)
            run 0 "$repo" "$project"
            opus=agents/team-opus-high.md
            pristine="$project/.claude/team/pristine"
            rm "$pristine/$opus"
            run 0 "$repo" "$project"
            same_file "$pristine/$opus" "$repo/kit/.claude/$opus"
            keep_fable_off "$project"
            rm "$pristine/$settings"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -Fxq 'Rename or move your file, then run again.' "$output" || fail 'Foreign-path remedy missing'
            grep -Fxq "$project/.claude/$settings (note your Fable value first)" "$output" || fail 'Foreign settings path or Fable note missing'
            same_tree "$project" "$before"
            cp "$repo/kit/.claude/$settings" "$pristine/$settings"
            make_next
            new_agent=agents/team-new.md
            printf '# New kit agent\n' > "$next/kit/.claude/$new_agent"
            fixture "$project/.claude/$new_agent"
            cp -R "$project" "$case_dir/before-next"
            run 1 "$next" "$project"
            grep -Fxq 'Rename or move your file, then run again.' "$output" || fail 'Foreign-path remedy missing'
            grep -Fxq "$project/.claude/$new_agent" "$output" || fail 'Foreign agent path missing'
            same_tree "$project" "$case_dir/before-next" ;;
        C26)
            other_runtime=$(command -v powershell || command -v pwsh) || exit 77
            other_script="$repo/install.ps1"
            other_project="$project"
            other_home="$test_home"
            if command -v cygpath >/dev/null 2>&1; then
                other_script=$(cygpath -w "$other_script")
                other_project=$(cygpath -w "$other_project")
                other_home=$(cygpath -w "$other_home")
            fi
            (
                cd -- "$run_dir" &&
                    HOME="$test_home" USERPROFILE="$other_home" \
                    MSYS2_ENV_CONV_EXCL=USERPROFILE MSYS2_ARG_CONV_EXCL='*' \
                    "$other_runtime" -NoProfile -NonInteractive -ExecutionPolicy Bypass \
                    -File "$other_script" "$other_project" </dev/null
            ) > "$output" 2>&1 || fail "PowerShell installer failed: $(cat "$output")"
            expect_install "$project" "$repo"
            cp -R "$project" "$before"
            run 0 "$repo" "$project"
            no_writes
            grep -q '^unchanged ' "$output" || fail 'Mixed install did not report unchanged'
            same_tree "$project" "$before"
            run 0 "$repo" "$project" --uninstall
            same_tree "$project" "$empty" ;;
        C27)
            fixture "$project/.claude"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -q '^Unsafe path:' "$output" || fail 'Install did not report an unsafe .claude file'
            same_tree "$project" "$before"
            run 1 "$repo" "$project" --uninstall
            grep -q '^Unsafe path:' "$output" || fail 'Uninstall did not report an unsafe .claude file'
            same_tree "$project" "$before" ;;
        C28)
            run 0 "$repo" "$project"
            printf '0.3\n' > "$project/.claude/team/VERSION"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -q '^Invalid installed version:' "$output" || fail 'Invalid installed version diagnostic missing'
            same_tree "$project" "$before" ;;
        C29)
            copy_kit
            fixture "$next/kit/.claude/team-records/x.md"
            run 2 "$next" "$project"
            grep -q '^Reserved kit path:' "$output" || fail 'Reserved kit path diagnostic missing'
            same_tree "$project" "$empty"
            same_tree "$test_home" "$empty"
            same_tree "$run_dir" "$empty" ;;
        C30)
            link="$project/.claude/rules"
            destination="$case_dir/linked-target"
            fixture "$destination/notes.md"
            mkdir -p "$project/.claude"
            cp -R "$project" "$before"
            cp -R "$destination" "$case_dir/before-target"
            make_link
            link_target=$(cd -P -- "$link" && pwd -P)
            run 1 "$repo" "$project"
            grep -Fq 'link .claude itself instead' "$output" || fail 'Linked rules remedy missing'
            [ -L "$link" ] && [ "$(cd -P -- "$link" && pwd -P)" = "$link_target" ] || fail 'Rules link changed'
            same_tree "$destination" "$case_dir/before-target"
            rm -f -- "$link"
            same_tree "$project" "$before" ;;
        C31)
            snapshot_repo
            run 0 "$repo" --help
            grep -q '^Usage:' "$output" || fail 'Help usage missing'
            no_writes
            same_tree "$project" "$empty"
            same_tree "$test_home" "$empty"
            same_tree "$run_dir" "$empty"
            same_repo ;;
        C32)
            notes="$project/.claude/team/pristine/notes.md"
            fixture "$notes"
            cp -R "$project" "$before"
            run 1 "$repo" "$project"
            grep -Fxq "Path blocks installation: $notes" "$output" || fail 'Install did not report foreign pristine notes'
            same_tree "$project" "$before"
            run 1 "$repo" "$project" --uninstall
            grep -Fxq "Path blocks installation: $notes" "$output" || fail 'Uninstall did not report foreign pristine notes'
            same_tree "$project" "$before" ;;
        C33)
            make_next
            extra=extra/team-extra.md
            fixture "$next/kit/.claude/$extra"
            run 0 "$next" "$project"
            same_file "$project/.claude/$extra" "$next/kit/.claude/$extra"
            run 0 "$repo" "$project" --force
            absent "$project/.claude/extra"
            absent "$project/.claude/team/pristine/extra"
            run 0 "$next" "$project"
            same_file "$project/.claude/$extra" "$next/kit/.claude/$extra"
            run 0 "$next" "$project" --uninstall
            same_tree "$project" "$empty" ;;
        C34)
            run 0 "$repo" "$project"
            escape=$(printf '\033')
            pristine="$project/.claude/team/pristine"
            fixture "$pristine/junk${escape}name.txt" 2>/dev/null || exit 77
            cp -R "$project" "$before"
            run 0 "$repo" "$project" --uninstall --dry-run
            if grep -Fq "$escape" "$output"; then fail 'Dry-run output contains an escape byte'; fi
            grep -Fxq "would remove $pristine/junk?name.txt" "$output" || fail 'Pristine junk path was not sanitized'
            no_writes
            same_tree "$project" "$before" ;;
        C35)
            run 0 "$repo" --user
            run 0 "$repo" "$project"
            precedence_note='A project install takes precedence over a user-level install in that project.'
            grep -Fxq "$precedence_note" "$output" || fail 'Project precedence note missing'
            run 0 "$repo" "$project" --uninstall
            run 0 "$repo" --user --uninstall
            same_tree "$project" "$empty"
            same_tree "$test_home" "$empty" ;;
        C36)
            run 0 "$repo" "$project"
            rm "$project/.claude/team/pristine/$agent"
            run 0 "$repo" "$project" --uninstall
            same_tree "$project" "$empty" ;;
        *) fail "Unknown case $1" ;;
    esac
}

while IFS= read -r case_name; do
    case_id=${case_name%% *}
    (
        set -e
        case_dir=$(mktemp -d "$suite/$case_id.XXXXXX")
        case_dir=$(cd -P -- "$case_dir" && pwd -P)
        project="$case_dir/proj [a] b"
        test_home="$case_dir/home [a] b"
        run_dir="$case_dir/cwd [a] b"
        empty="$case_dir/empty"
        before="$case_dir/before"
        output="$case_dir/installer-output"
        mkdir "$project" "$test_home" "$run_dir" "$empty"
        check_case "$case_id"
    ) > "$suite/result" 2>&1
    result=$?
    if [ "$result" -eq 0 ]; then
        printf 'PASS %s\n' "$case_name"
        passed=$((passed + 1))
    elif [ "$result" -eq 77 ]; then
        printf 'SKIP %s\n' "$case_name"
        skipped=$((skipped + 1))
    else
        reason=$(tr '\n' ' ' < "$suite/result")
        printf 'FAIL %s: %s\n' "$case_name" "${reason:-A fixture or assertion failed}"
        failed=$((failed + 1))
    fi
done <<'CASES'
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
CASES
printf '%s passed, %s failed, %s skipped\n' "$passed" "$failed" "$skipped"
[ "$((passed + failed + skipped))" -eq 36 ] || fail 'Expected 36 case results'
[ "$failed" -eq 0 ]
