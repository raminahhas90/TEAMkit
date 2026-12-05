#!/bin/sh
# ---- contract header ----
# Install, repair, upgrade, downgrade or uninstall TEAMkit, the team governance kit for Claude Code.
# Target --user or an existing project. Flags: --uninstall, --force, --dry-run, -h or --help.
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
# POSIX sh has no local variables. Each function documents the globals it reads and sets.
export LC_ALL=C
CDPATH=
nl='
'
settings=rules/team-settings.md
version_path=team/VERSION
pristine=team/pristine
stage="$pristine/.install-tmp~"
user=no
uninstall=no
force=no
dry=no
help=no
project=
precedence=no
plan=0
removed=0
dirs=
changes=no
old=
owned=
installed=no
staged=no
modified=
reported_modified=no
empty_parents=
foreign=
downgrade=no

# ---- output and exits ----

# Print usage. Arguments: none. Reads and sets no globals.
usage() {
    printf '%s\n' 'Usage: sh install.sh (--user | <project-dir>) [--uninstall] [--force] [--dry-run]' \
        '       sh install.sh -h | --help'
}

# Print the precedence note when relevant. Arguments: none. Reads precedence. Sets no globals.
precedence_note() {
    if [ "$precedence" = yes ]; then
        printf '%s\n' 'A project install takes precedence over a user-level install in that project.'
    fi
}

# Print the target link and its destination. Arguments: none.
# Reads target, display, nl, precedence and resolver inputs.
# Sets link_destination.
link_note() {
    if [ -L "$target" ] && [ -d "$target" ]; then
        link_destination=$(physical "$target" 2>/dev/null) || io_error "$target"
        printf 'Note: %s is a link to %s.\n' "$display" "$(display_path "${link_destination%"$nl".}")"
    fi
}

# Print a message and usage to stderr, then exit 2. Arguments: message. Reads and sets no globals.
usage_error() {
    printf '%s\n' "$1" >&2
    usage >&2
    exit 2
}

# Print any refusal lines and exit 1. Arguments: message lines. Reads precedence. Sets no globals.
refuse() {
    if [ "$#" -gt 0 ]; then
        printf '%s\n' "$@" >&2
    fi
    precedence_note
    exit 1
}

# Refuse a foreign path. Arguments: absolute path. Reads precedence. Sets no globals.
foreign_path() {
    refuse "Path blocks installation: $(display_path "$1")" 'Rename or move your file, then run again.'
}

# Refuse an unsafe path. Arguments: absolute path, reason. Reads target and precedence. Sets no globals.
unsafe_path() {
    case "$1" in
        "$target/rules"|"$target/agents")
            if [ -L "$1" ]; then
                refuse "Unsafe path: $(display_path "$1")" \
                    'link .claude itself instead, or replace the link with a directory'
            fi
            ;;
    esac
    refuse "Unsafe path: $(display_path "$1")" "$(display_path "$1") $2"
}

# Report an I/O failure and exit 3. Arguments: absolute path, optional stderr.
# Reads precedence. Sets no globals.
io_error() {
    printf 'I/O error at %s. %s %s\n' "$(display_path "$1")" \
        'Fix the cause (for example a locked file or a directory you cannot write),' \
        'then run the same command again.' >&2
    if [ -n "${2:-}" ]; then
        printf 'Cause: %s\n' "$(display_path "$(printf '%s' "$2" | tr '\n' ' ')")" >&2
    fi
    precedence_note
    exit 3
}

# Choose the applied or dry-run summary. Arguments: past-tense and infinitive summaries.
# Reads dry. Sets summary.
summarize() {
    if [ "$dry" = yes ]; then
        summary="would $2"
    else
        summary="$1"
    fi
}

# Print the applicable records note. Arguments: none. Reads uninstall, user, target and display. Sets no globals.
records_note() {
    if [ "$uninstall" = yes ]; then
        if [ -e "$target/team-records" ]; then
            printf 'Records were kept at %s/team-records/.\n' "$display"
        fi
    elif [ "$user" = yes ]; then
        printf '%s\n' "Records are written to each project's .claude/team-records/ and are yours to commit or ignore."
    else
        printf 'Records are written to %s/team-records/ and are yours to commit or ignore.\n' "$display"
    fi
}

# ---- path display ----

# Print a path with control characters replaced by question marks. Arguments: path. Reads and sets no globals.
display_path() {
    printf '%s' "$1" | tr '\001-\037\177' '[?*]' | sed "s/$(printf '\302[\200-\237]')/?/g"
}

# Resolve a directory physically. Arguments: directory path. Reads CDPATH. Sets no globals in the caller.
physical() (
    cd -P -- "$1" &&
        pwd -P &&
        printf '.'
)

# ---- filesystem probes ----

# Sort supported Markdown paths in a tree. Arguments: directory and kit/pristine mode.
# Reads CDPATH and LC_ALL through utilities. Sets no globals in the caller.
walk() (
    cd -- "$1" || exit 1
    # find batches names as arguments, so even unsupported names are checked before entering the line list.
    # sh -c receives the mode as $0 and the paths as $1 onward. A failed batch makes find fail.
    walk_files=$(find . \( ! -type f -o -name '*.md' \) -exec sh -c '
        for walk_path do
            case "$walk_path" in
                *[!A-Za-z0-9._/-]*)
                    walk_bad=yes
                    ;;
                *)
                    walk_bad=no
                    ;;
            esac
            if [ "$walk_bad" = yes ] || [ -L "$walk_path" ] ||
                {
                    [ ! -d "$walk_path" ] && [ ! -f "$walk_path" ]
                } || {
                    [ "$0" = kit ] && [ -f "$walk_path" ] && [ ! -r "$walk_path" ]
                }; then
                printf "Unreadable or unsupported path: %s\n" "$walk_path" >&2
                exit 1
            fi
        done
    ' "$2" {} + -type f -print) || exit 1
    walk_paths=$(printf '%s\n' "$walk_files" | sed 's|^\./||') || exit 1
    printf '%s\n' "$walk_paths" | sort
)

# Run walk with sanitized diagnostics. Arguments: directory and kit/pristine mode.
# Reads nl and walk inputs. Sets no globals in the caller.
walk_with_diagnostics() (
    # Keep stdout on descriptor 3 and preserve the last diagnostic newline while capturing stderr.
    walk_errors=$(
        walk "$@" 2>&1 >&3
        set -- "$?"
        printf '.'
        exit "$1"
    )
    walk_status=$?
    walk_errors=${walk_errors%.}
    if [ -n "$walk_errors" ]; then
        printf '%s\n' "$(display_path "${walk_errors%"$nl"}")" >&2
    fi
    exit "$walk_status"
) 3>&1

# Classify a filesystem entry without following its final link. Arguments: absolute path.
# Reads no globals. Sets kind.
file_kind() {
    if [ -L "$1" ]; then
        kind=other
    elif [ ! -e "$1" ]; then
        kind=missing
    elif [ -f "$1" ]; then
        kind=file
    elif [ -d "$1" ]; then
        kind=dir
    else
        kind=other
    fi
}

# Inspect a path after planned removals. Arguments: relative path.
# Reads target, removed, removed_N slots and precedence.
# Sets kind and probe_path plus was_removed scratch. If a parent is missing or blocks, probe_path names that ancestor.
inspect() {
    case "$1" in
        .)
            kind=dir
            ;;
        */*)
            inspect "${1%/*}"
            ;;
        *)
            inspect .
            ;;
    esac
    case "$kind" in
        dir)
            if [ "$1" != . ] && [ ! -x "$probe_path" ]; then
                io_error "$probe_path" 'Permission denied (the directory cannot be searched)'
            fi
            ;;
        missing|blocked)
            return 0
            ;;
        *)
            kind=blocked
            return 0
            ;;
    esac
    probe_path="$target/$1"
    # ${probe_path%/.} keeps the leaf itself visible when inspecting the target directory.
    probe_path="${probe_path%/.}"
    if was_removed "$1"; then
        kind=missing
    elif [ "$1" = . ] && [ -d "$probe_path" ]; then
        # The user may link .claude itself to a directory.
        kind=dir
    else
        file_kind "$probe_path"
    fi
}

# Compare two files byte for byte. Arguments: two paths.
# Reads precedence. Sets compare_status.
compare() {
    cmp -s "$1" "$2"
    compare_status=$?
    if [ "$compare_status" -gt 1 ]; then
        # cmp -s writes no diagnostics, so retry with stdout discarded.
        io_error "$1" "$(cmp -- "$1" "$2" 2>&1 >/dev/null)"
    fi
    return "$compare_status"
}

# ---- ownership policy ----

# Test membership in a newline-delimited list. Arguments: list and entry. Reads nl. Sets no globals.
contains() {
    case "$nl$1$nl" in
        *"$nl$2$nl"*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# Test whether a path is a reserved location. Arguments: relative path.
# Reads target and precedence. Sets reserved_status.
reserved() {
    printf '%s\n' "$1" | grep -Eiq '^(team-records[.]*(/|$)|team[.]*$|team[.]*/(VERSION|pristine)[.]*(/|$))'
    reserved_status=$?
    [ "$reserved_status" -le 1 ] || io_error "$target/$1"
    return "$reserved_status"
}

# Test whether a live path is the settings file. Arguments: relative path. Reads settings. Sets no globals.
is_settings() {
    [ "$1" = "$settings" ]
}

# Test adoption of a regular live payload file. Arguments: relative path and absolute live path.
# Reads old, pristine, kit, kind, probe_path and probe inputs.
# Sets adopt_live_kind, adopt_live_path, adopt_copy_kind, compare_status and was_removed scratch.
# Restores kind and probe_path before returning.
can_adopt() {
    [ -n "$old" ] || return 1
    adopt_live_kind="$kind"
    adopt_live_path="$probe_path"
    inspect "$pristine/$1"
    adopt_copy_kind="$kind"
    kind="$adopt_live_kind"
    probe_path="$adopt_live_path"
    [ "$adopt_copy_kind" = missing ] && compare "$2" "$kit/$1"
}

# Determine whether the installed version exceeds the kit version. Arguments: none.
# Reads old and version. Sets no globals.
newer() {
    # Compare decimal lengths and then digits to avoid numeric overflow or rounding.
    awk -v old="$old" -v kit="$version" 'BEGIN {
        split(old, a, ".")
        split(kit, b, ".")
        component = 1
        while (component <= 3) {
            sub(/^0+/, "", a[component])
            sub(/^0+/, "", b[component])
            left = a[component]
            right = b[component]
            if (length(left) != length(right)) exit !(length(left) > length(right))
            if ("x" left != "x" right) exit !("x" left > "x" right)
            component++
        }
        exit 1
    }'
}

# Explain recovery from missing pristine copies. Arguments: missing absolute path.
# Reads target, payload, settings, version_path and precedence. Sets damaged_rel and kit_files.
damaged() {
    kit_files=
    while IFS= read -r damaged_rel; do
        if [ -n "$damaged_rel" ]; then
            kit_files="${kit_files:+$kit_files, }$(display_path "$target/$damaged_rel")"
        fi
    done <<EOF
$payload
EOF
    refuse "Damaged installation: missing $(display_path "$1")." \
        "Note your Fable: value in $(display_path "$target/$settings"), then delete \
$(display_path "$target/$version_path") and every kit file ($kit_files), then run again."
}

# Print the bytes of a VERSION line. Arguments: version, optionally with the on-disk carriage return.
# Reads and sets no globals.
version_bytes() {
    printf '%s\n' "$1"
}

# Read and validate an installed VERSION file. Arguments: absolute path. Reads precedence. Sets old.
read_version() {
    set -- "$1" '
        NR == 1 { v = $0 }
        END {
            if (NR == 1 && v ~ /^[0-9]+\.[0-9]+\.[0-9]+\r?$/) print v
        }
    '
    old=$(awk "$2" "$1" 2>/dev/null) || {
        # The first awk run suppresses diagnostics, so retry with stdout discarded.
        io_error "$1" "$(awk "$2" "$1" 2>&1 >/dev/null)"
    }
    if [ -n "$old" ]; then
        # A byte comparison also rejects a version line without its final newline.
        if version_bytes "$old" | cmp -s "$1" -; then
            old=${old%"$(printf '\r')"}
        else
            # cmp -s writes no diagnostics, so retry with stdout discarded.
            [ "$?" -eq 1 ] || io_error "$1" \
                "$(version_bytes "$old" | cmp -- "$1" - 2>&1 >/dev/null)"
            old=
        fi
    fi
    if [ -z "$old" ]; then
        refuse "Invalid installed version: $(display_path "$1")" \
            "Restore a single version number (major.minor.patch) in $(display_path "$1"), then run again."
    fi
}

# Discover ownership markers, the stage and the owned files. Arguments: none.
# Reads target, pristine, version_path, stage, uninstall and refusal state.
# Sets installed, staged, owned, old, pristine_kind and inspect scratch.
read_installation() {
    inspect .
    case "$kind" in
        dir|missing)
            inspect team
            ;;
        *)
            unsafe_path "$target" 'must be a directory or a link to a directory.'
            ;;
    esac
    case "$kind" in
        dir)
            ;;
        missing)
            return 0
            ;;
        file)
            [ "$uninstall" = yes ] && return 0
            foreign_path "$probe_path"
            ;;
        *)
            unsafe_path "$probe_path" 'must be a directory and cannot be a link.'
            ;;
    esac
    inspect "$pristine"
    pristine_kind="$kind"
    inspect "$version_path"
    case "$pristine_kind:$kind" in
        missing:missing)
            return 0
            ;;
        missing:file)
            damaged "$target/$pristine"
            ;;
        dir:missing|dir:file)
            ;;
        *)
            refuse "Unsafe ownership markers: $(display_path "$target/$pristine") and $(display_path "$probe_path")" \
                "$(display_path "$target/$pristine") must be a directory and $(display_path "$probe_path") must be \
a regular file if present. Neither may be a link."
            ;;
    esac
    if [ "$kind" = file ]; then
        read_version "$probe_path"
    fi
    inspect "$stage"
    case "$kind" in
        missing)
            ;;
        file)
            staged=yes
            ;;
        *)
            unsafe_path "$probe_path" 'must be a regular file and cannot be a link.'
            ;;
    esac
    owned=$(walk_with_diagnostics "$target/$pristine" pristine) ||
        unsafe_path "$target/$pristine" 'must contain only readable directories and supported paths, without links.'
    installed=yes
}

# Confirm a live file's ownership and record modifications. Arguments: owned relative path.
# Reads old, target, pristine, kit, payload, force, settings, nl, display and reported_modified.
# Sets modified, reported_modified and probe scratch.
confirm_owned() {
    if [ -z "$old" ] && ! contains "$payload" "$1"; then
        # A legitimate uninstall has removed every copy by the time it removes VERSION.
        foreign_path "$target/$pristine/$1"
    fi
    if reserved "$1"; then
        unsafe_path "$target/$pristine/$1" 'is in a reserved location for kit ownership.'
    fi
    inspect "$1"
    case "$kind" in
        missing)
            return 0
            ;;
        file)
            ;;
        *)
            unsafe_path "$probe_path" 'blocks access to an owned file or is not a regular file.'
            ;;
    esac
    is_settings "$1" && return 0
    # Matching either snapshot is normal after a partially applied upgrade.
    compare "$probe_path" "$target/$pristine/$1"
    [ "$?" -eq 1 ] || return 0
    if contains "$payload" "$1"; then
        compare "$probe_path" "$kit/$1"
        [ "$?" -eq 1 ] || return 0
    fi
    modified="$modified$1$nl"
    if [ "$force" = no ]; then
        if [ "$reported_modified" = no ]; then
            printf '%s\n' 'Modified owned files:' \
                "Run with --force / -Force to overwrite or remove them, or restore them from $display/$pristine/." >&2
            reported_modified=yes
        fi
        printf '%s\n' "$(display_path "$probe_path")" >&2
    fi
}

# Print the one valid Fable value or unreadable. Arguments: settings path. Reads and sets no globals in the caller.
read_fable() (
    fable_value=$(awk '
        /^Fable:/ {
            count++
            sub(/\r$/, "")
            sub(/^Fable:[ \t]*/, "")
            value = $0
        }
        END {
            if (count == 1 && (value == "auto" || value == "on" || value == "off")) print value
        }
    ' "$1" 2>/dev/null) || fable_value=
    printf '%s' "${fable_value:-unreadable}"
)

# ---- planning ----

# Call a command for each nonempty line. Arguments: line list, command, and any leading command arguments.
# Reads and sets only each_entry, plus the called command's globals.
# A callback returns 0 or exits the installer itself. A nonzero return makes the caller report an I/O error.
each() {
    # The here-document expands before shift. Function arguments are restored after each callback.
    {
        shift
        while IFS= read -r each_entry; do
            if [ -n "$each_entry" ]; then
                "$@" "$each_entry" || return "$?"
            fi
        done
    } <<EOF
$1
EOF
}

# Append an action. Arguments: action, role, relative path, expected kind.
# Reads plan and removed. Sets plan, changes, removed and indexed action/role/path/expected/removed slots.
add() {
    plan=$((plan + 1))
    # Only the decimal counter is interpolated into the variable names. Argument values expand as assignments.
    eval "action_$plan=\$1 role_$plan=\$2 path_$plan=\$3 expected_$plan=\$4"
    if [ "$1" != keep ]; then
        changes=yes
    fi
    if [ "$1" = remove ]; then
        removed=$((removed + 1))
        eval "removed_$removed=\$3"
    fi
}

# Test for a planned removal. Arguments: relative path. Reads removed and removed_N slots.
# Sets removal_slot and removed_path.
was_removed() {
    removal_slot=$removed
    while [ "$removal_slot" -gt 0 ]; do
        # The only interpolated part of the slot name is the decimal counter.
        eval "removed_path=\$removed_$removal_slot"
        if [ "$removed_path" = "$1" ]; then
            return 0
        fi
        removal_slot=$((removal_slot - 1))
    done
    return 1
}

# Collect ancestors below the live or pristine root. Arguments: payload relative path and path prefix.
# Reads nl and appends to empty_parents.
remember_parents() {
    while [ "${1%/*}" != "$1" ]; do
        set -- "${1%/*}" "$2"
        empty_parents="$empty_parents$2$1$nl"
    done
}

# Plan removal of obsolete owned files, or all owned files on uninstall. Arguments: owned relative path.
# Reads uninstall, payload, pristine, settings and probe inputs. Sets plan/probe scratch and empty_parents.
obsolete() {
    if [ "$uninstall" = no ] && contains "$payload" "$1"; then
        return 0
    fi
    inspect "$1"
    if [ "$uninstall" = no ] && is_settings "$1"; then
        if [ "$kind" = file ]; then
            add keep live "$1" file
        fi
        return 0
    fi
    if [ "$kind" = file ]; then
        add remove live "$1" file
        remember_parents "$1" ''
    elif [ "$uninstall" = yes ]; then
        # A previous run may already have removed the live file. Its copy still identifies its directories.
        remember_parents "$1" ''
    fi
    add remove copy "$pristine/$1" file
    if [ "$uninstall" = no ]; then
        remember_parents "$1" "$pristine/"
    fi
}

# Plan removal of an adopted live file on uninstall. Arguments: payload relative path.
# Reads owned and adoption inputs. Sets plan/probe scratch and empty_parents.
adopt_on_uninstall() {
    contains "$owned" "$1" && return 0
    inspect "$1"
    if [ "$kind" = file ] && can_adopt "$1" "$probe_path"; then
        add remove live "$1" file
        remember_parents "$1" ''
    fi
}

# Plan missing parent directories from the target down. Arguments: relative directory path.
# Reads dirs, nl and probe inputs. Sets dirs and plan/probe scratch.
parents() {
    contains "$dirs" "$1" && return 0
    inspect "$1"
    case "$kind" in
        dir)
            return 0
            ;;
        missing)
            ;;
        file)
            foreign_path "$probe_path"
            ;;
        *)
            unsafe_path "$probe_path" 'blocks access to a directory or is a link.'
            ;;
    esac
    case "$1" in
        .)
            ;;
        */*)
            parents "${1%/*}"
            ;;
        *)
            parents .
            ;;
    esac
    add create dir "$1" missing
    dirs="$dirs$1$nl"
}

# Plan one payload placement. Arguments: phase (create or existing), role (live or copy), payload relative path.
# Reads pristine, owned, old, kit, settings, nl and probe inputs.
# Sets foreign, copy_dest, copy_note and plan/probe scratch.
plan_copy() {
    copy_dest="$3"
    if [ "$2" = copy ]; then
        copy_dest="$pristine/$3"
    fi
    inspect "$copy_dest"
    case "$1:$kind" in
        create:missing|existing:dir|existing:file|existing:other|existing:blocked)
            ;;
        *)
            return 0
            ;;
    esac
    if [ "$kind" = blocked ] && [ ! -L "$probe_path" ] && [ -f "$probe_path" ]; then
        foreign_path "$probe_path"
    fi
    case "$kind" in
        other|blocked)
            unsafe_path "$probe_path" 'is a link or an unsupported file type.'
            ;;
    esac
    if [ "$kind" != missing ] && ! contains "$owned" "$3"; then
        if [ "$2:$kind" = live:file ] && can_adopt "$3" "$probe_path"; then
            add keep live "$3" file
            return 0
        fi
        copy_note=
        if [ "$2" = live ] && is_settings "$3"; then
            copy_note=' (note your Fable value first)'
        fi
        foreign="${foreign:+$foreign$nl}$(display_path "$probe_path")$copy_note"
        return 0
    fi
    case "$kind" in
        missing)
            case "$copy_dest" in
                */*)
                    parents "${copy_dest%/*}"
                    ;;
                *)
                    parents .
                    ;;
            esac
            add create "$2" "$copy_dest" missing
            ;;
        file)
            if [ "$2" = live ] && is_settings "$3"; then
                add keep "$2" "$copy_dest" file
            elif compare "$probe_path" "$kit/$3"; then
                add keep "$2" "$copy_dest" file
            else
                add update "$2" "$copy_dest" file
            fi
            ;;
        *)
            unsafe_path "$probe_path" 'must be a regular file and cannot be a link.'
            ;;
    esac
}

# Plan writing or keeping VERSION. Arguments: none. Reads old, version, version_path and target.
# Sets plan scratch.
plan_version() {
    if [ -z "$old" ]; then
        add create version "$version_path" missing
    elif version_bytes "$version" | cmp -s "$target/$version_path" -; then
        add keep version "$version_path" file
    else
        # cmp -s writes no diagnostics, so retry with stdout discarded.
        [ "$?" -eq 1 ] || io_error "$target/$version_path" \
            "$(version_bytes "$version" | cmp -- "$target/$version_path" - 2>&1 >/dev/null)"
        add update version "$version_path" file
    fi
}

# Plan removal of a directory empty after the plan so far. Arguments: relative directory path.
# Reads target, uninstall, payload, pristine, nl and probe inputs. Sets empty_child and plan/probe scratch.
empty_dir() {
    if [ "$uninstall" = no ]; then
        case "$nl$payload$nl" in
            *"$nl${1#"$pristine"/}/"*)
                return 0
                ;;
        esac
    fi
    inspect "$1"
    [ "$kind" = dir ] && [ ! -L "$probe_path" ] && [ -r "$probe_path" ] && [ -x "$probe_path" ] || return 0
    ls -A "$probe_path" >/dev/null 2>&1 || return 0
    # The three globs include ordinary names and dotfiles while excluding . and ..
    for empty_child in "$probe_path"/* "$probe_path"/.[!.]* "$probe_path"/..?*; do
        [ -L "$empty_child" ] || [ -e "$empty_child" ] || continue
        was_removed "${empty_child#"$target"/}" || return 0
    done
    add remove dir "$1" dir
}

# Plan removal of a pristine junk file. Arguments: validated hex key. Reads target and junk_KEY.
# Sets junk_path and plan scratch.
pristine_junk() {
    # The key is generated and validated in pristine_dir before sorting and lookup.
    eval "junk_path=\$junk_$1"
    add remove junk "${junk_path#"$target"/}" file
}

# Plan an uninstall's pristine directory and junk removals. Arguments: directory relative to pristine, starting at .
# Reads target, pristine, stage and nl. Sets pristine_rel, junk_file, junk_key, junk_keys, junk_KEY and plan scratch.
pristine_dir() {
    pristine_rel="$pristine${1#.}"
    junk_keys=
    for junk_file in "$target/$pristine_rel"/* "$target/$pristine_rel"/.[!.]* "$target/$pristine_rel"/..?*; do
        case "$junk_file" in
            *.md|"$target/$stage")
                continue
                ;;
        esac
        [ -f "$junk_file" ] && [ ! -L "$junk_file" ] || continue
        # Hex preserves byte order and gives junk filenames with any bytes safe keys for sorting and eval.
        junk_key=$(printf '%s' "${junk_file##*/}" | od -A n -v -t x1 | tr -d ' \n') || io_error "$junk_file"
        case "$junk_key" in
            ''|*[!0-9a-f]*)
                io_error "$junk_file"
                ;;
        esac
        eval "junk_$junk_key=\$junk_file"
        junk_keys="$junk_keys$junk_key$nl"
    done
    junk_keys=$(printf '%s' "$junk_keys" | sort) || io_error "$target/$pristine_rel"
    each "$junk_keys" pristine_junk || io_error "$target/$pristine_rel"
    add remove dir "$pristine_rel" dir
}

# Finish an uninstall plan. Arguments: none. Reads target, pristine, version_path and old.
# Sets pristine_tree, summary and plan/cleanup scratch.
plan_uninstall() {
    pristine_tree=$(
        {
            cd -- "$target/$pristine" && find . -type d
        } 2>/dev/null
    ) || io_error "$target/$pristine"
    pristine_tree=$(printf '%s\n' "$pristine_tree" | sort -r) || io_error "$target/$pristine"
    if [ -n "$old" ]; then
        add remove version "$version_path" file
    fi
    each "$pristine_tree" pristine_dir || io_error "$target/$pristine"
    empty_dir team
    empty_dir .
    summarize "uninstalled${old:+ $old}" "uninstall${old:+ $old}"
}

# Finish an install, repair, upgrade or downgrade plan. Arguments: none.
# Reads payload, target, pristine, version, old, downgrade and changes. Sets foreign, summary and plan/probe scratch.
plan_install() {
    each "$payload" plan_copy create copy || io_error "$target/$pristine"
    each "$payload" plan_copy existing live || io_error "$target"
    each "$payload" plan_copy existing copy || io_error "$target/$pristine"
    plan_version
    each "$payload" plan_copy create live || io_error "$target"
    if [ -n "$foreign" ]; then
        refuse 'Foreign kit paths:' 'Rename or move your file, then run again.' "$foreign"
    fi
    if [ -z "$old" ]; then
        summarize "installed $version" "install $version"
    elif [ "$downgrade" = yes ]; then
        summarize "downgraded $version" "downgrade $version"
    elif [ "$old" != "$version" ]; then
        summarize "upgraded $version" "upgrade $version"
    elif [ "$changes" = yes ]; then
        summarize "repaired $version" "repair $version"
    else
        summarize "unchanged $version" "leave $version unchanged"
    fi
}

# Verify ownership and build the full plan. Arguments: none. Reads installation, flags and kit state.
# Sets downgrade, sorted_empty_parents and ownership/planning state including summary.
prepare_plan() {
    if [ "$uninstall" = yes ] && [ "$installed" = no ]; then
        summarize 'not installed' 'do nothing (not installed)'
        return 0
    fi
    if [ "$uninstall" = no ] && [ -n "$old" ]; then
        if newer; then
            downgrade=yes
            if [ "$force" = no ]; then
                refuse "Installed version $old is newer than kit version $version." \
                    'Use the newer kit or run with --force / -Force.'
            fi
        else
            [ "$?" -eq 1 ] || io_error "$target/$version_path"
        fi
    fi
    each "$owned" confirm_owned || io_error "$target"
    [ "$reported_modified" = no ] || refuse
    each "$owned" obsolete || io_error "$target"
    if [ "$uninstall" = yes ] && [ -n "$old" ]; then
        each "$payload" adopt_on_uninstall || io_error "$target"
    fi
    if [ "$staged" = yes ]; then
        add remove temp "$stage" file
    fi
    # Reverse byte order places descendants before their parents, as in the pristine tree.
    sorted_empty_parents=$(printf '%s' "$empty_parents" | sort -r -u) || io_error "$target"
    each "$sorted_empty_parents" empty_dir || io_error "$target"
    if [ "$uninstall" = yes ]; then
        plan_uninstall
    else
        plan_install
    fi
}

# ---- applying ----

# Send a changed path back from the apply subshell. Arguments: absolute path. Reads and sets no globals.
apply_changed() {
    printf 'Changed during the run: %s. Run the same command again.\n' "$(display_path "$1")" >&2
    # Status 4 is private to the apply subshell. The caller reports the change and exits 3.
    exit 4
}

# Check ancestors from the target down. Arguments: absolute path. Reads target. Sets kind.
apply_parents() {
    if [ "$1" = "$target" ]; then
        return 0
    fi
    apply_parents "${1%/*}"
    if [ "${1%/*}" = "$target" ]; then
        # As in planning, .claude itself may be a directory link.
        [ -d "$target" ] || apply_changed "$target"
    else
        file_kind "${1%/*}"
        [ "$kind" = dir ] || apply_changed "${1%/*}"
    fi
}

# Check a path before mutation. Arguments: absolute path, expected kind. Reads target. Sets kind.
require_kind() {
    apply_parents "$1"
    file_kind "$1"
    [ "$kind" = "$2" ] || apply_changed "$1"
}

# Execute a checked action. Arguments: action, role, relative path, absolute path, expected kind.
# Reads target, stage, kit, pristine and version. Sets kind in the apply subshell.
apply_action() {
    case "$1:$2" in
        keep:*)
            return 0
            ;;
        create:dir)
            mkdir "$4" || return 1
            return 0
            ;;
        remove:dir)
            rmdir "$4" || return 1
            return 0
            ;;
        remove:*)
            chmod u+w "$4" || return 1
            rm -f "$4" || return 1
            return 0
            ;;
    esac

    require_kind "$target/$stage" missing
    if [ "$2" = version ]; then
        version_bytes "$version" > "$target/$stage" || return 1
    else
        cp "$kit/${3#"$pristine"/}" "$target/$stage" || return 1
    fi
    chmod u+w "$target/$stage" || return 1

    # A residual window remains between each check and the operation. POSIX.1-2008 has no no-clobber rename.
    require_kind "$4" "$5"
    mv -f "$target/$stage" "$4" || return 1
}

# Print one action. Arguments: action, relative path, absolute path. Reads dry, force, modified and settings.
# Sets no globals in the caller.
print_action() (
    action_prefix=
    if [ "$dry" = yes ] && [ "$1" != keep ]; then
        action_prefix='would '
    fi
    action_suffix=
    if [ "$1" = remove ] && is_settings "$2"; then
        action_suffix=" (Fable: $(read_fable "$3"))"
    fi
    case "$1" in
        update|remove)
            if [ "$force" = yes ] && contains "$modified" "$2"; then
                action_suffix="$action_suffix (modified)"
            fi
            ;;
    esac
    printf '%s%s %s%s\n' "$action_prefix" "$1" "$(display_path "$3")" "$action_suffix"
)

# Print each action before applying it, unless dry. Arguments: none.
# Reads dry, plan slots, target and called functions' inputs. Sets plan_slot and run_* scratch.
run_plan() {
    plan_slot=0
    while [ "$plan_slot" -lt "$plan" ]; do
        plan_slot=$((plan_slot + 1))
        # Only the decimal counter is interpolated. Slot contents expand as assignments.
        eval "run_action=\$action_$plan_slot run_role=\$role_$plan_slot run_rel=\$path_$plan_slot"
        eval "run_expected=\$expected_$plan_slot"
        run_path="$target/$run_rel"
        run_path="${run_path%/.}"
        print_action "$run_action" "$run_rel" "$run_path" || io_error "$run_path"
        if [ "$dry" = no ]; then
            # Capture stderr before redirecting stdout. The assignment keeps the subshell's exit status.
            if run_cause=$(
                {
                    require_kind "$run_path" "$run_expected"
                    apply_action "$run_action" "$run_role" "$run_rel" "$run_path" "$run_expected"
                } 2>&1 >/dev/null
            ); then
                continue
            else
                if [ "$?" -eq 4 ]; then
                    printf '%s\n' "$run_cause" >&2
                    precedence_note
                    exit 3
                fi
                io_error "$run_path" "$run_cause"
            fi
        fi
    done
}

# ---- main ----

# Read flags and the target argument. Arguments: command-line tokens.
# Reads user and project. Sets arg, user, uninstall, force, dry, help and project.
read_arguments() {
    for arg do
        case "$arg" in
            --uninstall)
                uninstall=yes
                ;;
            --force)
                force=yes
                ;;
            --dry-run)
                dry=yes
                ;;
            -h|--help)
                help=yes
                ;;
            --user)
                [ "$user" = no ] && [ -z "$project" ] || usage_error 'Specify exactly one target.'
                user=yes
                ;;
            -*)
                usage_error "Unknown option: $(display_path "$arg")"
                ;;
            *)
                [ -n "$arg" ] && [ "$user" = no ] && [ -z "$project" ] || usage_error 'Specify exactly one target.'
                project="$arg"
                ;;
        esac
    done
}

# Resolve and validate the target and kit roots. Arguments: none. Reads user, project, HOME, nl and $0.
# Sets project, script_parent, script_dir, root, target, kit and display.
resolve_paths() {
    if [ "$user" = yes ]; then
        project="${HOME:-}"
        [ -d "$project" ] || usage_error 'Home directory does not exist or is not a directory.'
    else
        [ -n "$project" ] || usage_error 'Specify exactly one target.'
        if [ ! -d "$project" ]; then
            usage_error "Project directory does not exist or is not a directory: $(display_path "$project")"
        fi
    fi

    # The trailing printf '.' sentinel keeps command substitution from trimming a newline in a path.
    # Remove the utility's own newline together with the sentinel, leaving the path bytes intact.
    script_parent=$(dirname -- "$0" && printf '.') ||
        usage_error 'Cannot resolve the script directory.'
    script_parent="${script_parent%"$nl".}"
    script_dir=$(physical "$script_parent") ||
        usage_error 'Cannot resolve the script directory.'
    root=$(physical "$project") ||
        usage_error "Cannot resolve target directory: $(display_path "$project")"
    script_dir="${script_dir%"$nl".}"
    root="${root%"$nl".}"
    if [ "$root" = "$script_dir" ]; then
        usage_error 'The kit repository cannot be the project directory.'
    fi
    if [ -f "$root/kit/.claude/rules/team-governance.md" ] && {
        [ -f "$root/install.sh" ] || [ -f "$root/install.ps1" ]
    }; then
        usage_error 'The kit repository cannot be the project directory.'
    fi
    target="${root%/}/.claude"
    kit="$script_dir/kit/.claude"
    display=$(display_path "$target") || io_error "$target"
}

# Reject a reserved payload path. Arguments: payload relative path.
# Reads target and precedence. Sets reserved_status.
kit_path() {
    if reserved "$1"; then
        usage_error "Reserved kit path: $(display_path "$1")"
    fi
}

# Read and validate the kit. Arguments: none. Reads script_dir and kit. Sets payload, version and loop/probe scratch.
read_kit() {
    [ ! -L "$script_dir/kit" ] && [ ! -L "$kit" ] || usage_error "Unreadable kit: $(display_path "$kit")"
    payload=$(walk_with_diagnostics "$kit" kit) || usage_error "Unreadable kit: $(display_path "$kit")"
    version=$(awk '
        NR == 2 {
            sub(/\r$/, "")
            if ($0 ~ /^Version: [0-9]+\.[0-9]+\.[0-9]+$/) print substr($0, 10)
        }
    ' "$kit/rules/team-governance.md") || usage_error "Unreadable kit: $(display_path "$kit")"
    [ -n "$version" ] || usage_error 'Invalid kit version on line 2 of rules/team-governance.md.'
    each "$payload" kit_path || io_error "$kit"
}

# Run the installer. Arguments: command-line tokens. Reads flags, $0, HOME, version_path and called functions' inputs.
# Sets precedence and the argument, target, kit, installation and plan state through the documented functions.
main() {
    if [ ! -f "$0" ]; then
        usage_error 'Cannot resolve the script directory. Run the installer from its file: sh install.sh <project-dir>'
    fi
    read_arguments "$@"
    if [ "$help" = yes ]; then
        usage
        exit 0
    fi
    resolve_paths
    read_kit
    if [ "$user" = yes ]; then
        precedence=yes
    elif [ -n "${HOME:-}" ] && {
        [ -L "$HOME/.claude/$version_path" ] || [ -e "$HOME/.claude/$version_path" ]
    }; then
        precedence=yes
    fi
    read_installation
    prepare_plan
    link_note
    run_plan
    printf '%s %s\n' "$summary" "$display"
    records_note
    precedence_note
    exit 0
}

main "$@"
