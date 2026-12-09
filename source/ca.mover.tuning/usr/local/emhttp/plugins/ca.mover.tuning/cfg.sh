#!/bin/bash
# Used by age_mover, debug_mover, share_mover, with_scripts and the plg's install step: the config's reader and writer,
# the pools, the running-mover check and the stops. A key matches as the settings pages read it, spaces and a BOM aside.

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

# true while pid $1 is a mover: one of its arguments names one, as in the plg's remove_stale_mover_pid ("mover" alone is
# also inside every ca.mover.tuning path)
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
