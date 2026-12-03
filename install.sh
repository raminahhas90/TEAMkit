#!/bin/sh
# Install, repair, upgrade or uninstall the Claude Code team governance kit.
# Target --user or an existing project; see --help for flags.
# Exit codes: 0 success, 1 refusal, 2 usage or kit error, 3 I/O error.
# Every file inside team/pristine belongs to the installer, including the byte-exact ownership copies.
# Pristine without VERSION is an interrupted install; VERSION alone is damage.
# Retrying install, repair or upgrade resumes from complete staged writes and kit/pristine matches.
# With VERSION present, a live file without a pristine copy is adopted if its bytes match the kit.
# Retrying uninstall resumes live-then-pristine removal.
# The installer never edits an unowned file or touches .claude/team-records/.
export LC_ALL=C; CDPATH=
nl='
'
settings=rules/team-settings.md version_path=team/VERSION pristine=team/pristine
stage="$pristine/.install-tmp~"
user=no uninstall=no force=no dry=no help=no project= precedence=no
plan=0 removed=0 dirs= changes=no old= owned= installed=no staged=no
usage() {
    printf '%s\n' 'Usage: sh install.sh (--user | <project-dir>) [--uninstall] [--force] [--dry-run]' \
        '       sh install.sh -h | --help'; }
precedence_note() { [ "$precedence" = no ] || printf '%s\n' 'A project install takes precedence over a user-level install in that project.'; }
usage_error() { printf '%s\n' "$1" >&2; usage >&2; exit 2; }
refuse() { [ "$#" -eq 0 ] || printf '%s\n' "$@" >&2; precedence_note; exit 1; }
foreign_path() { refuse "Path blocks installation: $1" 'Rename or move your file, then run again.'; }
unsafe_path() {
    case "$1" in "$target/rules"|"$target/agents") [ ! -L "$1" ] || refuse "Unsafe path: $1" 'link .claude itself instead, or replace the link with a directory';; esac
    refuse "Unsafe path: $1" "$1 $2"; }
io_error() {
    printf 'I/O error at %s. Fix the cause (for example a locked file or a directory you cannot write), then run the same command again.\n' "$1" >&2
    precedence_note; exit 3; }
contains() { case "$nl$1$nl" in *"$nl$2$nl"*) return 0;; *) return 1;; esac; }
was_removed() { index=$removed
    while [ "$index" -gt 0 ]; do
        eval "candidate=\$removed_$index"; [ "$candidate" != "$1" ] || return 0
        index=$((index - 1))
    done; return 1; }
each() {
    while IFS= read -r entry; do [ -z "$entry" ] || "$1" "$entry" "${3:-}" || return "$?"; done <<EOF
$2
EOF
}
reserved() {
    printf '%s\n' "$1" | grep -Eiq '^(team-records[.]*(/|$)|team[.]*$|team[.]*/(VERSION|pristine)[.]*(/|$))'
    result="$?"; [ "$result" -le 1 ] || io_error "$target/$1"; return "$result"; }
display_path() ( rest="$1"
    while [ "${rest#*"$nl"}" != "$rest" ]; do printf '%s\\n' "${rest%%"$nl"*}" || exit 1; rest="${rest#*"$nl"}"; done
    printf '%s' "$rest"; )
walk() (
    cd -- "$1" || exit 1
    mode=$2
    files=$(find . \( ! -type f -o -name '*.md' \) -exec sh -c '
        for path do
            case "$path" in *[!A-Za-z0-9._/-]*) bad=yes;; *) bad=no;; esac
            if [ "$bad" = yes ] || [ -L "$path" ] || { [ ! -d "$path" ] && [ ! -f "$path" ]; } ||
                { [ "$0" = kit ] && [ -f "$path" ] && [ ! -r "$path" ]; }; then
                printf "Unreadable or unsupported path: %s\n" "$path" >&2; exit 1
            fi
        done
    ' "$mode" {} + -type f -print) || exit 1
    paths=$(printf '%s\n' "$files" | sed 's|^\./||') || exit 1
    printf '%s\n' "$paths" | sort; )
inspect() {
    case "$1" in .) kind=dir;; */*) inspect "${1%/*}" "$2";; *) inspect . "$2";; esac
    case "$kind" in dir) ;; missing|blocked) return 0;; *) kind=blocked; return 0;; esac
    path="$target/$1"; path="${path%/.}"
    if [ "$2" = projected ] && was_removed "$1"; then kind=missing
    elif [ -L "$path" ] && { [ "$1" != . ] || [ ! -d "$path" ]; }; then kind=other
    elif [ -d "$path" ]; then kind=dir
    elif [ -f "$path" ]; then kind=file
    elif [ -e "$path" ]; then kind=other
    else kind=missing; fi; }
newer() {
    awk -v old="$old" -v kit="$version" 'BEGIN {
        split(old, a, "."); split(kit, b, ".")
        for (i = 1; i <= 3; i++) {
            sub(/^0+/, "", a[i]); sub(/^0+/, "", b[i])
            if (length(a[i]) != length(b[i])) exit !(length(a[i]) > length(b[i]))
            if ("x" a[i] != "x" b[i]) exit !("x" a[i] > "x" b[i])
        }
        exit 1 }'; }
compare() { cmp -s "$1" "$2"; result="$?"
    [ "$result" -le 1 ] || io_error "$1"; return "$result"; }
damaged() { kit_files=
    while IFS= read -r rel; do [ -z "$rel" ] || kit_files="${kit_files:+$kit_files, }$target/$rel"; done <<EOF
$payload
EOF
    refuse "Damaged installation: missing $1." \
        "Note your Fable: value in $target/$settings, then delete $target/$version_path and every kit file ($kit_files), then run again."; }
read_installation() {
    inspect . actual
    case "$kind" in dir|missing) inspect team actual;; *) unsafe_path "$target" 'must be a directory or a link to a directory.';; esac
    case "$kind" in dir) ;; missing) return 0;; file) [ "$uninstall" = yes ] && return 0
        foreign_path "$path";; *) unsafe_path "$path" 'must be a directory and cannot be a link.';; esac
    inspect "$pristine" actual; pristine_kind="$kind"
    inspect "$version_path" actual; case "$pristine_kind:$kind" in
        missing:missing) return 0;;
        missing:file) damaged "$target/$pristine";;
        dir:missing|dir:file) ;; *) refuse "Unsafe ownership markers: $target/$pristine and $path" \
            "$target/$pristine must be a directory and $path must be a regular file if present. Neither may be a link.";;
    esac
    if [ "$kind" = file ]; then
        old=$(awk 'NR == 1 { v = $0 } END { if (NR == 1 && v ~ /^[0-9]+\.[0-9]+\.[0-9]+\r?$/) print v }' "$path") || io_error "$path"
        if [ -n "$old" ]; then printf '%s\n' "$old" | cmp -s "$path" - || { [ "$?" -eq 1 ] || io_error "$path"; old=; }; fi
        old=${old%"$(printf '\r')"}
        [ -n "$old" ] || refuse "Invalid installed version: $path" "Restore a single version number (major.minor.patch) in $path, then run again."
    fi
    inspect "$stage" actual
    case "$kind" in missing) ;; file) staged=yes;; *) unsafe_path "$path" 'must be a regular file and cannot be a link.';; esac
    owned=$(walk "$target/$pristine" pristine) || unsafe_path "$target/$pristine" 'must contain only readable directories and supported paths, without links.'
    installed=yes
}
confirm_owned() {
    if reserved "$1"; then unsafe_path "$target/$pristine/$1" 'is in a reserved location for kit ownership.'; fi; inspect "$1" actual
    case "$kind" in missing) return 0;; file) ;; *) unsafe_path "$path" 'blocks access to an owned file or is not a regular file.';; esac
    if [ "$force" = no ] && [ "$1" != "$settings" ] && ! compare "$path" "$target/$pristine/$1" &&
        { ! contains "$payload" "$1" || ! compare "$path" "$kit/$1"; }; then
        [ "$modified" = yes ] || printf '%s\n' 'Modified owned files:' 'Run with --force / -Force to overwrite or remove them, or restore them.' >&2
        printf '%s\n' "$path" >&2; modified=yes
    fi; }
add() {
    plan=$((plan + 1)); eval "action_$plan=\$1 role_$plan=\$2 path_$plan=\$3"
    case "$1" in keep) ;; remove) changes=yes; removed=$((removed + 1)); eval "removed_$removed=\$3";; *) changes=yes;; esac; }
obsolete() {
    if [ "$uninstall" = no ] && contains "$payload" "$1"; then return 0; fi
    inspect "$1" actual
    if [ "$uninstall" = no ] && [ "$1" = "$settings" ]; then
        [ "$kind" != file ] || add keep live "$1"; return 0
    fi
    [ "$kind" != file ] || add remove live "$1"; add remove copy "$pristine/$1"; }
parents() {
    contains "$dirs" "$1" && return 0; inspect "$1" projected
    case "$kind" in dir) return 0;; missing) ;; file) foreign_path "$path";; *) unsafe_path "$path" 'blocks access to a directory or is a link.';; esac
    case "$1" in .) ;; */*) parents "${1%/*}";; *) parents .;; esac
    add create dir "$1"; dirs="$dirs$1$nl"; }
plan_copy() {
    dest="$1"; [ "$2" = live ] || dest="$pristine/$1"
    inspect "$dest" projected
    case "$phase:$kind" in create:missing|existing:dir|existing:file|existing:other|existing:blocked) ;; *) return 0;; esac
    if [ "$kind" = blocked ] && [ ! -L "$path" ] && [ -f "$path" ]; then foreign_path "$path"; fi
    case "$kind" in other|blocked) unsafe_path "$path" 'is a link or an unsupported file type.';; esac
    if [ "$kind" != missing ] && ! contains "$owned" "$1"; then
        if [ "$2:$kind" = live:file ] && [ -n "$old" ] &&
            (inspect "$pristine/$1" projected; [ "$kind" = missing ]) && compare "$path" "$kit/$1"; then
            add keep live "$1"; return 0
        fi
        note=; [ "$2:$1" != "live:$settings" ] || note=' (note your Fable value first)'
        foreign="${foreign:+$foreign$nl}$path$note"; return 0
    fi
    case "$kind" in
        missing) case "$dest" in */*) parents "${dest%/*}";; *) parents .;; esac; verb=create;;
        file)
            if { [ "$2" = live ] && [ "$1" = "$settings" ]; } || compare "$path" "$kit/$1"; then verb=keep
            else verb=update; fi;;
        *) unsafe_path "$path" 'must be a regular file and cannot be a link.';;
    esac
    add "$verb" "$2" "$dest"; }
plan_version() {
    if [ -z "$old" ]; then add create version "$version_path"
    elif printf '%s\n' "$version" | cmp -s "$target/$version_path" -; then add keep version "$version_path"
    else [ "$?" -eq 1 ] || io_error "$target/$version_path"; add update version "$version_path"; fi
}
empty_dir() {
    inspect "$1" actual; [ "$kind" = dir ] && [ ! -L "$path" ] && [ -r "$path" ] && [ -x "$path" ] || return 0
    ls -A "$path" >/dev/null 2>&1 || return 0
    for child in "$path"/* "$path"/.[!.]* "$path"/..?*; do case "$child" in "$target"/[Tt][Ee][Aa][Mm]-[Rr][Ee][Cc][Oo][Rr][Dd][Ss]) return 0;; esac
        [ -L "$child" ] || [ -e "$child" ] || continue
        was_removed "${child#"$target"/}" || return 0
    done
    add remove dir "$1"
}
pristine_junk() { eval "file=\$junk_$1"; add remove junk "${file#"$target"/}"; }
pristine_dir() {
    rel="$pristine${1#.}"; keys=
    for file in "$target/$rel"/* "$target/$rel"/.[!.]* "$target/$rel"/..?*; do
        case "$file" in *.md|"$target/$stage") continue;; esac
        [ -f "$file" ] && [ ! -L "$file" ] || continue
        key=$(printf '%s' "${file##*/}" | od -An -v -tx1 | tr -d ' \n') || io_error "$file"
        eval "junk_$key=\$file"; keys="$keys$key$nl"
    done
    keys=$(printf '%s' "$keys" | sort) || io_error "$target/$rel"
    each pristine_junk "$keys" || io_error "$target/$rel"; add remove dir "$rel"; }
read_fable() {
    fable=$(awk '/^Fable:/ { sub(/\r$/, ""); sub(/^Fable:[ \t]*/, ""); print; exit }' "$1" 2>/dev/null) || fable=
    printf '%s' "${fable:-unreadable}"; }
apply_action() {
    if [ "$action" = update ]; then chmod u+w "$path" || return 1; fi
    case "$action:$role" in
        keep:*) ;;
        create:dir) mkdir "$path";;
        remove:dir) rmdir "$path";;
        remove:*) chmod u+w "$path" && rm -f "$path";;
        *:version) printf '%s\n' "$version" > "$target/$stage" && mv -f "$target/$stage" "$path";;
        *) cp "$kit/${rel#"$pristine"/}" "$target/$stage" && chmod u+w "$target/$stage" && mv -f "$target/$stage" "$path";;
    esac; }
run_plan() { index=0
    while [ "$index" -lt "$plan" ]; do
        index=$((index + 1)); eval "action=\$action_$index role=\$role_$index rel=\$path_$index"
        path="$target/$rel"; path="${path%/.}"
        if [ "$1" = print ]; then
            prefix=; [ "$dry" = no ] || [ "$action" = keep ] || prefix='would '
            suffix=; if [ "$action:$rel" = "remove:$settings" ]; then suffix=" (Fable: $(read_fable "$path"))"; fi
            printf '%s%s %s%s\n' "$prefix" "$action" "$display$(display_path "${path#"$target"}")" "$suffix" || io_error "$path"; continue
        fi
        apply_action 2>/dev/null || io_error "$path"
    done; }
summarize() { if [ "$dry" = yes ]; then summary="would $2"; else summary="$1"; fi; }
for arg do case "$arg" in
        --uninstall) uninstall=yes;; --force) force=yes;; --dry-run) dry=yes;; -h|--help) help=yes;;
        --user) [ "$user" = no ] && [ -z "$project" ] || usage_error 'Specify exactly one target.'; user=yes;;
        -*) usage_error "Unknown option: $arg";;
        *) [ -n "$arg" ] && [ "$user" = no ] && [ -z "$project" ] || usage_error 'Specify exactly one target.'; project="$arg";;
esac; done
[ "$help" = no ] || { usage; exit 0; }
if [ "$user" = yes ]; then
    project="${HOME:-}"; [ -d "$project" ] || usage_error 'Home directory does not exist or is not a directory.'
else
    [ -n "$project" ] || usage_error 'Specify exactly one target.'
    [ -d "$project" ] || usage_error "Project directory does not exist or is not a directory: $project"; fi
physical() ( cd -P -- "$1" && pwd -P && printf '.'; )
script_parent=$(dirname -- "$0" && printf '.') || usage_error 'Cannot resolve the script directory.'
script_dir=$(physical "${script_parent%"$nl".}") || usage_error 'Cannot resolve the script directory.'
root=$(physical "$project") || usage_error "Cannot resolve target directory: $project"
script_dir="${script_dir%"$nl".}"; root="${root%"$nl".}"
if [ "$root" = "$script_dir" ] || { [ -f "$root/kit/.claude/rules/team-governance.md" ] &&
    { [ -f "$root/install.sh" ] || [ -f "$root/install.ps1" ]; }; }; then
    usage_error 'The kit repository cannot be the project directory.'; fi
target="${root%/}/.claude"; kit="$script_dir/kit/.claude"; display=$(display_path "$target") || io_error "$target"
[ ! -L "$script_dir/kit" ] && [ ! -L "$kit" ] || usage_error "Unreadable kit: $kit"
payload=$(walk "$kit" kit) || usage_error "Unreadable kit: $kit"
version=$(awk 'NR == 2 { sub(/\r$/, ""); if ($0 ~ /^Version: [0-9]+\.[0-9]+\.[0-9]+$/) print substr($0, 10) }' "$kit/rules/team-governance.md") || usage_error "Unreadable kit: $kit"
[ -n "$version" ] || usage_error 'Invalid kit version on line 2 of rules/team-governance.md.'
kit_path() { if reserved "$1"; then usage_error "Reserved kit path: $1"; fi; }; each kit_path "$payload" || io_error "$kit"
if [ "$user" = yes ] || { [ -n "${HOME:-}" ] && { [ -L "$HOME/.claude/team/VERSION" ] || [ -e "$HOME/.claude/team/VERSION" ]; }; }; then precedence=yes; fi
read_installation
if [ "$uninstall" = yes ] && [ "$installed" = no ]; then
    summarize 'not installed' 'do nothing (not installed)'
else
    if [ "$uninstall" = no ] && [ "$force" = no ] && [ -n "$old" ]; then
        if newer; then refuse "Installed version $old is newer than kit version $version." 'Use the newer kit or run with --force / -Force.'
        else [ "$?" -eq 1 ] || io_error "$target/$version_path"; fi; fi
    modified=no; each confirm_owned "$owned" || io_error "$target"; [ "$modified" = no ] || refuse; each obsolete "$owned" || io_error "$target"
    [ "$staged" = no ] || add remove temp "$stage"
    if [ "$uninstall" = yes ]; then
        tree=$(cd -- "$target/$pristine" && find . -type d) || io_error "$target/$pristine"
        tree=$(printf '%s\n' "$tree" | sort -r) || io_error "$target/$pristine"
        for rel in rules agents; do empty_dir "$rel"; done
        [ -z "$old" ] || add remove version "$version_path"
        each pristine_dir "$tree" || io_error "$target/$pristine"
        for rel in team .; do empty_dir "$rel"; done
        summarize "uninstalled${old:+ $old}" "uninstall${old:+ $old}"
    else
        foreign=
        phase=create each plan_copy "$payload" copy || io_error "$target/$pristine"
        phase=existing each plan_copy "$payload" live || io_error "$target"
        phase=existing each plan_copy "$payload" copy || io_error "$target/$pristine"
        plan_version
        phase=create each plan_copy "$payload" live || io_error "$target"
        [ -z "$foreign" ] || refuse 'Foreign kit paths:' 'Rename or move your file, then run again.' "$foreign"
        if [ -z "$old" ]; then summarize "installed $version" "install $version"
        elif [ "$old" != "$version" ]; then summarize "upgraded $version" "upgrade $version"
        elif [ "$changes" = yes ]; then summarize "repaired $version" "repair $version"
        else summarize "unchanged $version" "leave $version unchanged"; fi; fi
fi
run_plan print
[ "$dry" = yes ] || run_plan apply
printf '%s %s\n' "$summary" "$display"
if [ "$uninstall" = yes ]; then
    [ ! -e "$target/team-records" ] || printf 'Records were kept at %s/team-records/.\n' "$display"
elif [ "$user" = no ]; then printf 'Records are written to %s/team-records/ and are yours to commit or ignore.\n' "$display"; fi
precedence_note; exit 0
