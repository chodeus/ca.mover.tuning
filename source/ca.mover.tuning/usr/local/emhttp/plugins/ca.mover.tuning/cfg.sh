#!/bin/bash
# Shared by age_mover, debug_mover, share_mover and the plg's install step: the plugin config's reader and writer, the
# pool list and the running-mover check. A key matches as the settings pages read it, its spaces and a first BOM aside.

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

# true while the run whose pid PIDFILE holds still runs
moverRunning() { isMoverPid "$(head -n 1 "$PIDFILE" 2>/dev/null | tr -cd '0-9')"; }

# with_scripts' pid, from before its first step to after its after script: between its steps PIDFILE is free, which
# Unraid's mover needs, as it refuses a PIDFILE naming any mover
SCRIPTS_PIDFILE=/var/run/mover.with_scripts.pid

# true while a with_scripts that is not this process's parent holds the moves
heldByScripts() {
    local pid
    pid=$(head -n 1 "$SCRIPTS_PIDFILE" 2>/dev/null | tr -cd '0-9')
    [ -n "$pid" ] && [ "$pid" != "$PPID" ] && grep -qszE '(^|/)with_scripts$' "/proc/$pid/cmdline"
}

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
takeScriptsHold() { takeFor "$SCRIPTS_PIDFILE"; }
dropScriptsHold() { [ "$(cat "$SCRIPTS_PIDFILE" 2>/dev/null)" != "$$" ] || rm -f "$SCRIPTS_PIDFILE"; }
