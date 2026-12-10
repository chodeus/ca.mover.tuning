#!/bin/bash
# Used by age_mover, debug_mover, share_mover, with_scripts and the plg: config reads and writes, the pools,
# the walks past a ZFS .zfs, the running-mover check and the stops. A key matches as the settings pages read it, spaces and a BOM aside.

# trim VAR: VAR loses its outer whitespace, the \r a CRLF line ends in too. In the C locale, so a byte that is not
# UTF-8 cannot stop the match
trim() {
    local LC_ALL=C
    [[ ${!1} =~ ^[[:space:]]*(.*[^[:space:]])?[[:space:]]*$ ]] && printf -v "$1" '%s' "${BASH_REMATCH[1]}"
}

# cfg_read FILE KEY: KEY's value in FILE, without its outer quotes. The last KEY line counts, as on the settings pages.
# Prints nothing for a key not set, a value of only spaces, or a file it cannot read
cfg_read() {
    local key val value="" bare
    [ -r "$1" ] || return 0
    # || [ -n "$key" ]: a last line without its newline counts too
    while IFS='=' read -r key val || [ -n "$key" ]; do
        if [ "$key" != "$2" ] && [[ $key == $'\xef\xbb\xbf'* || $key == *[[:space:]]* ]]; then
            key=${key#$'\xef\xbb\xbf'}
            trim key
        fi
        [ "$key" = "$2" ] && value=$val
    done <"$1"
    # spaces and a CRLF line's \r around the quotes go; inside them the value stays as written, as the pages read it
    trim value
    value=${value%\"}
    value=${value#\"}
    # a value of only spaces reads as unset, as the unquoted reads took it
    bare=$value
    trim bare
    [ -n "$bare" ] || value=""
    echo "$value"
}

# overrideActive FILE: whether the share override FILE is turned on
overrideActive() {
    [ "$(cfg_read "$1" moverOverride)" = yes ]
}

# cfg_line KEY: the pattern, for grep and sed, of a line cfg_read takes as KEY
cfg_line() {
    printf '^\\(\xef\xbb\xbf\\)\\?[[:space:]]*%s[[:space:]]*=' "$1"
}

# cfg_has FILE KEY: whether FILE has a KEY line, blank or not
cfg_has() {
    grep -qa "$(cfg_line "$2")" "$1"
}

# cfg_set FILE KEY VALUE: one KEY="VALUE" line at the end replaces every line cfg_read takes as KEY (no piled defaults),
# put in place by one rename: no reader sees FILE without KEY, and a failed write leaves FILE as it was
cfg_set() {
    local tmp
    tmp=$(mktemp "$1.XXXXXX") || return 1
    if sed "/$(cfg_line "$2")/d" "$1" >"$tmp" && { [ -z "$(tail -c 1 "$tmp")" ] || echo; } >>"$tmp" &&
        echo "$2=\"$3\"" >>"$tmp" && chmod --reference="$1" "$tmp" && mv -f "$tmp" "$1"; then
        return 0
    fi
    rm -f "$tmp"
    return 1
}

# the pools Unraid configures, one <name>.cfg each
POOLCFG_DIR=/boot/config/pools

# poolNames: prints the name of each pool Unraid configures, one a line; nothing when there is none
poolNames() {
    local f
    for f in "$POOLCFG_DIR"/*.cfg; do
        [ -e "$f" ] || continue
        f=${f##*/}
        printf '%s\n' "${f%.cfg}"
    done
}

# storageGone STORE: true when STORE is a pool removed from the server: no folder under /mnt and no pool settings, which a
# pool that failed to mount keeps
storageGone() { [ "$1" != user0 ] && [ ! -d "/mnt/$1" ] && ! poolNames | grep -qxF -- "$1"; }

# notMounted STORE...: prints the first STORE, a pool or user0 for the array, that is not mounted; none is no storage.
# Unraid leaves no folder under /mnt for it, or one in RAM: a file moved there is lost at the next reboot
notMounted() {
    local s
    for s; do
        [ "$s" = none ] || mountpoint -q "/mnt/$s" || { printf '%s\n' "$s"; return 0; }
    done
    return 1
}

# zfsSnapdirPrunes ARRAY ROOT...: ARRAY gets find's words that skip the .zfs of each ZFS dataset mounted at or under a ROOT,
# where snapdir=visible shows the snapshots a walk would mount. They go after find's options; the walk needs an action
zfsSnapdirPrunes() {
    local -n words=$1
    local mounts fstype mp c root pat
    local -a seen
    shift
    words=()
    if ! mounts=$(findmnt -rn -o FSTYPE,TARGET 2>/dev/null); then
        [ -n "${SNAPDIR_WARNED:-}" ] || mvlogger "Warning: findmnt cannot list the mounts, so a walk may go into a ZFS dataset's .zfs and mount each snapshot snapdir=visible shows there"
        SNAPDIR_WARNED=1
        return 0
    fi
    while read -r fstype mp; do
        # -r writes a space as \x20 and a \ as \x5c. A snapshot mounted inside a .zfs is skipped with it
        printf -v mp '%b' "$mp"
        [ "$fstype" = zfs ] && [[ "$mp" != */.zfs/* ]] || continue
        # /mnt/user0 shows the array disks' folders
        seen=("$mp")
        [[ "$mp" =~ ^/mnt/disk[0-9]+(/.*)?$ ]] && seen+=("/mnt/user0${BASH_REMATCH[1]}")
        for c in "${seen[@]}"; do
            for root in "$@"; do
                [ "$c" = "$root" ] || [[ "$c" == "$root"/* ]] || continue
                # -path takes a glob: the mountpoint's own \ * ? [ are escaped
                pat=${c//\\/\\\\}
                pat=${pat//\*/\\*}
                pat=${pat//\?/\\?}
                words+=(-path "${pat//\[/\\[}/.zfs" -prune -o)
                break
            done
        done
    done <<<"$mounts"
}

# duExcludes ARRAY PRUNES: ARRAY gets du's --exclude for each .zfs the zfsSnapdirPrunes words in array PRUNES skip
duExcludes() {
    local -n out=$1 from=$2
    local i
    out=()
    for ((i = 0; i + 1 < ${#from[@]}; i++)); do [ "${from[i]}" != -path ] || out+=("--exclude=${from[i + 1]}"); done
}

# walkDeepFirst ARRAY [-d] ROOT...: find -depth under the ROOTs (-d: the folders alone). With zfsSnapdirPrunes words in
# ARRAY, which -depth ignores: the other entries, then the folders deepest first. Status: the last failure's
walkDeepFirst() {
    local -n skip=$1
    local - rc=0 dirs=()
    set -o pipefail
    shift
    [ "$1" != -d ] || { dirs=(-type d); shift; }
    if [ ${#skip[@]} -eq 0 ]; then
        find "$@" -depth "${dirs[@]}"
        return
    fi
    [ ${#dirs[@]} -gt 0 ] || find "$@" "${skip[@]}" ! -type d -print || rc=$?
    # a folder's name starts each of its entries' names: the reverse sort puts it after them
    find "$@" "${skip[@]}" -type d -print | LC_ALL=C sort -r || rc=$?
    return "$rc"
}

# true while pid $1 is a mover: one of its arguments names one ("mover" alone is also inside every ca.mover.tuning path)
isMoverPid() { grep -qszE '^(.*/)?(age_|share_)?mover(\.old)?$' "/proc/$1/cmdline"; }

# a run's pid, also Unraid's own mover's
PIDFILE=/var/run/mover.pid

# the pid PIDFILE names: its first line's digits
moverPid() { head -n 1 "$PIDFILE" 2>/dev/null | tr -cd '0-9'; }

# true while the run whose pid PIDFILE holds still runs
moverRunning() { isMoverPid "$(moverPid)"; }

# with_scripts' pid, from before its first step to after its after script: between its steps PIDFILE is free, which
# Unraid's mover needs, as it refuses a PIDFILE naming any mover
SCRIPTS_PIDFILE=/var/run/mover.with_scripts.pid

# the soft stop: a Mover Tuning run reads it between its steps, with_scripts before each move
# shellcheck disable=SC2034 # read by age_mover, debug_mover and with_scripts
SOFTSTOPFILE="/var/run/moversoft.stop"

# prints the pid of the with_scripts that holds the moves, unless that is this process's parent; false otherwise
scriptsHolder() {
    local pid
    pid=$(head -n 1 "$SCRIPTS_PIDFILE" 2>/dev/null | tr -cd '0-9')
    [ -n "$pid" ] && [ "$pid" != "$PPID" ] && grep -qszE '(^|/)with_scripts$' "/proc/$pid/cmdline" && echo "$pid"
}

# true while a with_scripts that is not this process's parent holds the moves
heldByScripts() { scriptsHolder >/dev/null; }

# takeFor FILE: FILE names this process, unless a mover's pid is in PIDFILE or another with_scripts holds the moves:
# false then. The lock makes the check and the write one step: of two starting at once, the second waits, then sees
# the first
takeFor() {
    local fd="" rc=1
    # a lock or a write /var/run refuses says so on stderr, and the run goes on as it did before the lock
    exec {fd}>>"$PIDFILE.lock" && flock "$fd"
    ! moverRunning && ! heldByScripts && rc=0 && echo $$ >"$1"
    [ -z "$fd" ] || exec {fd}>&-
    return "$rc"
}

takePidFile() { takeFor "$PIDFILE"; }
# dropStalePid PID: removes PIDFILE while it still names PID, no live mover, as Unraid's own stop does; under takeFor's
# lock, nothing without it. Unraid's mover writes without that lock: so the compare, and an empty file waits out a write
dropStalePid() {
    local fd=""
    [ -n "$1" ] || [ ! -e "$PIDFILE" ] || sleep 1
    exec {fd}>>"$PIDFILE.lock" && flock "$fd" && [ "$(moverPid)" = "$1" ] && ! isMoverPid "$1" && rm -f "$PIDFILE"
    [ -z "$fd" ] || exec {fd}>&-
}
takeScriptsHold() { takeFor "$SCRIPTS_PIDFILE"; }
dropScriptsHold() { [ "$(cat "$SCRIPTS_PIDFILE" 2>/dev/null)" != "$$" ] || rm -f "$SCRIPTS_PIDFILE"; }

# killtree PID: TERM to PID and every process below it, the lowest first
killtree() {
    local pid=$1 child

    for child in $(pgrep --ns $$ -P "$pid"); do
        killtree "$child"
    done
    # a paused copy acts on the TERM only once it runs again; a process can end before either signal reaches it
    [ "$pid" -ne $$ ] && kill -TERM "$pid" 2>/dev/null && kill -CONT "$pid" 2>/dev/null
}

# putTrapsBack TRAPS: the HUP, INT and TERM traps `trap -p` printed, each set straight over the one in place, so no stop
# finds none
putTrapsBack() {
    local s
    eval "$1"
    for s in HUP INT TERM; do [[ $'\n'$1$'\n' == *" SIG$s"$'\n'* ]] || trap - "$s"; done
}

# runStoppable CMD [ARG...]: CMD in its own session, ended with what it started (killtree) by a HUP, INT or TERM, which
# STOPPED then names; one already there starts no CMD. STEP_RC is CMD's result, STEP_LEFT set if they outlived a minute
# shellcheck disable=SC2034 # STOPPED, STEP_RC and STEP_LEFT are the caller's
runStoppable() {
    local pid="" own sid left traps
    traps=$(trap -p HUP INT TERM)
    trap 'STOPPED=HUP; [ -z "$pid" ] || killtree "$pid"' HUP
    trap 'STOPPED=INT; [ -z "$pid" ] || killtree "$pid"' INT
    trap 'STOPPED=TERM; [ -z "$pid" ] || killtree "$pid"' TERM
    STEP_LEFT=""
    # a stop the caller's own trap noted: STEP_RC as if it had ended CMD
    if [ -n "${STOPPED-}" ]; then
        STEP_RC=$((128 + $(kill -l "$STOPPED")))
        putTrapsBack "$traps"
        return
    fi
    setsid -- "$@" &
    pid=$!
    # a stop as CMD started found no pid yet
    [ -z "$STOPPED" ] || killtree "$pid"
    wait "$pid"
    STEP_RC=$?
    if [ -n "$STOPPED" ]; then
        # a stop's trap cuts a wait short: wait out CMD, then ask bash for its own result
        while kill -0 "$pid" 2>/dev/null; do wait "$pid"; done
        wait "$pid"
        own=$?
        # -1: bash lost the result of a CMD that ended as the signal came; the first wait's stays
        [ "$own" -lt 0 ] || STEP_RC=$own
        # what it started can outlive it (a TERM trap cleaning up); its pid, free again, is no longer the traps' to kill
        sid=$pid pid="" left=60
        # shellcheck disable=SC2009 # pgrep counts zombies, which a PID 1 that reaps no orphan keeps
        while ps -o stat= -s "$sid" | grep -qv '^Z'; do
            [ $((left -= 1)) -ge 0 ] || { STEP_LEFT=1; break; }
            sleep 1
        done
    fi
    # CMD's pid is free again: a stop from here is only noted
    pid=""
    putTrapsBack "$traps"
}
