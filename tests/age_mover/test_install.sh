#!/bin/bash
# shellcheck disable=SC1091,SC2034 # lib.sh is sourced from this folder and reads CASE
# The plg's post-install step on a saved config, taken from the real plg by xmllint, a real XML parser, on Unraid
# 7.2.1, with the plugin's files copied in place; php and update_cron are stand-ins. PLG=<file> runs another plg. The step's
# pgrep finds age_mover in this test's paths, so it takes its "run in progress" branch and keeps /var/run's files, but in the
# case with a pgrep (no run alive) stand-in first in PATH. The remove step runs last, with that pgrep and removepkg stand-ins.
. "$(dirname "$0")/lib.sh"
PLG=$(realpath "${PLG:-$HERE/../../plugins/ca.mover.tuning.plg}")
CFG=/boot/config/plugins/ca.mover.tuning/ca.mover.tuning.cfg
STANDINS=(/usr/bin/php /usr/local/sbin/update_cron)
# the step writes under /boot, /usr/local and /var/run, and the test writes /usr/bin/php and /etc/unraid-version: a mount at
# one (Unraid's flash drive) refuses, and so does a php or update_cron this test did not write
if ! awk '$5 ~ "^/(boot|usr/local)(/|$)" || $5 ~ "^/(usr(/bin(/php)?)?|var|etc(/unraid-version)?|(var/)?run)$" { exit 1 }' /proc/self/mountinfo; then
    echo "test_install.sh writes Unraid's paths and one is a mount here: start it with tests/age_mover/run.sh" >&2
    exit 2
fi
for f in "${STANDINS[@]}"; do
    [ ! -e "$f" ] || grep -qx '# test_install.sh stand-in' "$f" || { echo "test_install.sh: $f is not this test's stand-in" >&2; exit 2; }
done
# the sync record's paths, as age_mover names them
RECORD=$(sed -n 's/^SYNC_RECORD="\(.*\)"$/\1/p' "$AM")
FLASH=$(sed -n 's/^SYNC_RECORD_FLASH="\(.*\)"$/\1/p' "$AM")
UNTRUSTED=$(sed -n 's/^SYNC_RECORD_UNTRUSTED="\(.*\)"$/\1/p' "$AM")
[ -n "$RECORD" ] && [ -n "$FLASH" ] && [ -n "$UNTRUSTED" ] ||
    { echo "test_install.sh: no SYNC_RECORD, SYNC_RECORD_FLASH or SYNC_RECORD_UNTRUSTED read from $AM" >&2; exit 2; }
trap 'rm -rf /boot/config /usr/local/emhttp/plugins/ca.mover.tuning /usr/local/sbin/age_mover /etc/unraid-version "${STANDINS[@]}" "${RECORD%/*}" "${FLASH%/*}" "$UNTRUSTED" /var/run/mover.pid /var/run/mover.pid.lock' EXIT

xmllint --noent --xpath 'string(//comment()[contains(., "The '\''post-install'\'' script")]/following-sibling::FILE[1]/INLINE)' "$PLG" \
    >"$T/post_install.sh"
if ! grep -q 'Updating config file' "$T/post_install.sh"; then
    echo "test_install.sh: no post-install step read from $PLG" >&2
    exit 2
fi
xmllint --noent --xpath 'string(//FILE[@Method="remove"]/INLINE)' "$PLG" >"$T/remove.sh"
if ! grep -q 'aborting plugin removal' "$T/remove.sh"; then
    echo "test_install.sh: no remove step read from $PLG" >&2
    exit 2
fi
VERSION=$(xmllint --noent --xpath 'string(/PLUGIN/@version)' "$PLG")
for f in "${STANDINS[@]}"; do
    # shellcheck disable=SC2016 # the stand-in expands its own name and arguments
    printf '#!/bin/bash\n# test_install.sh stand-in\necho "${0##*/}${*:+ $*}" >>%q\n' "$T/install.calls" >"$f"
    chmod 755 "$f"
done
echo 'version="7.2.1"' >/etc/unraid-version
rm -rf /usr/local/emhttp/plugins/ca.mover.tuning
mkdir -p /usr/local/emhttp/plugins
cp -r "$PLUGIN" /usr/local/emhttp/plugins/

# run_step <case> <line end> <line>...: the step on a saved config of these lines, each ending in <line end> and \n; its output
# is the log
run_step() {
    CASE=$1
    local eol=$2 rc
    shift 2
    rm -rf /boot/config "$T/install.calls"
    mkdir -p "${CFG%/*}"
    printf "%s$eol\n" "$@" >"$CFG"
    [ -z "${SETUP:-}" ] || "$SETUP"
    (cd "$T/cwd" && bash "${STEP:-$T/post_install.sh}") >"$MOVER_LOG" 2>"$T/err"
    rc=$?
    check "the step exited 0" 0 "$rc"
    check "stderr held nothing" "" "$(cat "$T/err")"
    check "the step ran to its end: php and update_cron were called" \
        "$(printf '%s\n' 'php -q /usr/local/emhttp/plugins/ca.mover.tuning/updateCron.php sync' update_cron)" "$(cat "$T/install.calls" 2>/dev/null)"
}
# cfg_is <line end> <line>...: the config holds exactly these lines besides version=, which every install sets to the plg's
# version, and testmode=, which a major upgrade sets
cfg_is() {
    local eol=$1
    shift
    check "the config holds exactly $*" "$(printf "%s$eol\n" "$@" | cat -A)" "$(grep -vE '^(version|testmode)=' "$CFG" | cat -A)"
    check "version is the plg's" "version=\"$VERSION\"" "$(grep '^version=' "$CFG" | tr -d '\r')"
}
REMOVING="- Removing the old filename check's settings"

run_step "both keys among other keys" '' 'logging="yes"' 'validateFilenames="yes"' 'movenow="yes"' \
    'invalidFileChars="$ / < > : \" | ? *"' 'version="2026.01.01"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movenow="yes"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
log_has "$REMOVING"

run_step "a CRLF file" '\r' 'logging="yes"' 'invalidFileChars="*"' 'movenow="yes"' 'validateFilenames="no"' 'version="2026.01.01"' \
    'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '\r' 'logging="yes"' 'movenow="yes"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
log_has "$REMOVING"

run_step "validateFilenamesOld beside invalidFileChars" '' 'validateFilenamesOld="x"' 'invalidFileChars="*"' 'version="2026.01.01"' \
    'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'validateFilenamesOld="x"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
log_has "$REMOVING"

run_step "a backtick in invalidFileChars" '' 'logging="yes"' 'invalidFileChars="`"' 'movenow="yes"' 'version="2026.01.01"' \
    'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movenow="yes"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'

run_step "neither key, only validateFilenamesOld" '' 'logging="yes"' 'validateFilenamesOld="x"' 'version="2026.01.01"' \
    'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'validateFilenamesOld="x"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
log_lacks "$REMOVING"

# a freeing threshold age_mover reads as blank takes the moving one; age_mover's key rules: spaces around a key, last line
FREEING="- Updating freeingThreshold"
run_step "a blank freeingThreshold" '' 'logging="yes"' 'version="2026.01.01"' 'movingThreshold="80"' 'freeingThreshold=""' \
    'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movingThreshold="80"' 'migratedOverrideNo="yes"' 'freeingThreshold="80"'
log_has "$FREEING"

run_step "no freeingThreshold" '' 'logging="yes"' 'version="2026.01.01"' 'movingThreshold="80"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movingThreshold="80"' 'migratedOverrideNo="yes"' 'freeingThreshold="80"'
log_has "$FREEING"

run_step "spaced keys, freeingThreshold blank" '' 'logging="yes"' 'version="2026.01.01"' ' movingThreshold = "80"' \
    ' freeingThreshold = ""' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' ' movingThreshold = "80"' 'migratedOverrideNo="yes"' 'freeingThreshold="80"'
log_has "$FREEING"

run_step "a spaced freeingThreshold that is set" '' 'logging="yes"' 'version="2026.01.01"' 'movingThreshold="80"' \
    ' freeingThreshold = "70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movingThreshold="80"' ' freeingThreshold = "70"' 'migratedOverrideNo="yes"'
log_lacks "$FREEING"

run_step "no movingThreshold, freeingThreshold blank" '' 'logging="yes"' 'version="2026.01.01"' 'freeingThreshold=""' \
    'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'freeingThreshold=""' 'migratedOverrideNo="yes"'
log_lacks "$FREEING"

run_step "two freeingThreshold lines, the last blank" '' 'freeingThreshold="70"' 'version="2026.01.01"' 'movingThreshold="80"' \
    'freeingThreshold=""' 'migratedOverrideNo="yes"'
cfg_is '' 'movingThreshold="80"' 'migratedOverrideNo="yes"' 'freeingThreshold="80"'
log_has "$FREEING"

STEP=$T/major.sh
sed 's/^\( *if \[ \)minor\( = "major" \]; then\)$/\1major\2/' "$T/post_install.sh" >"$STEP"
run_step "a major upgrade, testmode on two lines, the last spaced" '' 'testmode="no"' 'logging="yes"' ' testmode = "no"' \
    'version="2026.01.01"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
check "the step was the major upgrade's" 1 "$(grep -c '^ *if \[ major = "major" \]; then$' "$STEP")"
check "one testmode line, set to yes" 'testmode="yes"' "$(grep -a 'testmode' "$CFG")"
log_has "- Major upgrade, forcing test mode"
unset STEP

# Unraid's own schedule, which the step takes into moverTuneCron while the config has no moverTuneCron line
old_schedule() {
    mkdir -p /boot/config/plugins/dynamix /var/local/emhttp
    echo '0 3 * * * /usr/local/sbin/mover &> /dev/null' >/boot/config/plugins/dynamix/mover.cron
    echo 'shareMoverSchedule="0 3 * * *"' >/var/local/emhttp/var.ini
}
SETUP=old_schedule
MIGRATED="Detected old Unraid mover schedule"
run_step "Unraid's schedule, no moverTuneCron" '' 'logging="yes"' 'version="2026.01.01"' 'movingThreshold="80"' \
    'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"' 'moverTuneCron="0 3 * * *"'
log_has "$MIGRATED"

run_step "Unraid's schedule, a spaced blank moverTuneCron" '' 'logging="yes"' ' moverTuneCron = ""' 'version="2026.01.01"' \
    'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
cfg_is '' 'logging="yes"' ' moverTuneCron = ""' 'movingThreshold="80"' 'freeingThreshold="70"' 'migratedOverrideNo="yes"'
log_lacks "$MIGRATED"
unset SETUP
rm -rf /var/local/emhttp

# Unraid runs an event script only when it is executable: a package from a checkout that kept no modes has it 644
lost_exec_bit() { chmod 644 /usr/local/emhttp/plugins/ca.mover.tuning/event/stopping; }
SETUP=lost_exec_bit
run_step "the array stop's event script, its exec bit lost" '' 'logging="yes"' 'version="2026.01.01"'
check "event/stopping is executable" yes "$([ -x /usr/local/emhttp/plugins/ca.mover.tuning/event/stopping ] && echo yes || echo no)"
unset SETUP

mkdir -p "$T/remove.bin"
printf '#!/bin/sh\nexit 1\n' >"$T/remove.bin/pgrep"
chmod 755 "$T/remove.bin/pgrep"
# with no run of the plugin, the step removes a soft stop an ended run left
left_soft_stop() { touch /var/run/moversoft.stop; }
SETUP=left_soft_stop
PATH=$T/remove.bin:$PATH run_step "a soft stop file an ended run left, no run alive" '' 'logging="yes"' 'version="2026.01.01"'
check "/var/run/moversoft.stop is gone" "" "$(ls /var/run/moversoft.stop 2>/dev/null)"
log_has 'Cleaning leftover lock/stop files...'
unset SETUP

# mover.pid, which Unraid's own mover writes too: with no run of the plugin alive, a step removes it only while it names
# no mover. ENDED is a pid no process has now
PID=/var/run/mover.pid
ENDED=$(bash -c 'echo $$')
ended_pid() { echo "$ENDED" >"$PID"; }
live_mover() {
    bg mover sleep 30
    MOVER=$!
    echo "$MOVER" >"$PID"
}
# an ended run's pid while a starting run's takeFor holds the pid lock: the holder lets go half a second after the step
# logs its cleanup, and notes in $T/seen whether mover.pid was still there then
CLEANING='Cleaning leftover lock/stop files...'
held_lock() {
    ended_pid
    rm -f "$T/held" "$T/seen"
    : >"$MOVER_LOG"
    # shellcheck disable=SC2016 # the holder expands its own arguments
    flock "$PID.lock" bash -c 'touch "$1/held"
        for _ in {1..600}; do grep -qF -- "$4" "$3" && break; sleep 0.05; done
        sleep 0.5
        [ -e "$2" ] && echo there >"$1/seen"' _ "$T" "$PID" "$MOVER_LOG" "$CLEANING" &
    HOLDER=$!
    for _ in {1..100}; do [ -e "$T/held" ] && return; sleep 0.05; done
    echo "test_install.sh: flock never took $PID.lock" >&2
    exit 2
}
# pid_cases <run> <step> [arg]...: <run> <case> [arg]... on each mover.pid above
pid_cases() {
    local run=$1 step=$2
    shift 2
    SETUP=ended_pid
    "$run" "$step, a mover.pid an ended run left, no run alive" "$@"
    gone "$PID"
    SETUP=live_mover
    "$run" "$step, a mover.pid naming a running mover, no run of the plugin alive" "$@"
    check "mover.pid still names the mover" "$MOVER" "$(cat "$PID" 2>&1)"
    kill "$MOVER"
    wait "$MOVER" 2>/dev/null
    SETUP=held_lock
    "$run" "$step, a mover.pid an ended run left while a starting run holds the pid lock" "$@"
    wait "$HOLDER"
    check "the step waited for the lock: mover.pid was there when the run let go" there "$(cat "$T/seen" 2>&1)"
    gone "$PID"
    unset SETUP
    rm -f "$PID"
}
PATH=$T/remove.bin:$PATH pid_cases run_step "the install step" '' 'logging="yes"' 'version="2026.01.01"'

CASE="the step without cfg.sh"
rm -rf /boot/config
mkdir -p "${CFG%/*}"
printf '%s\n' 'logging="yes"' 'version="2026.01.01"' >"$CFG"
mv /usr/local/emhttp/plugins/ca.mover.tuning/cfg.sh "$T/cfg.sh.away"
(cd "$T/cwd" && bash "$T/post_install.sh") >"$MOVER_LOG" 2>"$T/err"
rc=$?
mv "$T/cfg.sh.away" /usr/local/emhttp/plugins/ca.mover.tuning/cfg.sh
check "it stops, and says why" "1|1" "$rc|$(grep -c 'cfg\.sh' "$T/err")"
check "the config is as it was" "$(printf '%s\n' 'logging="yes"' 'version="2026.01.01"')" "$(cat "$CFG")"

printf '#!/bin/sh\necho "removepkg $*" >>%q\n' "$T/install.calls" >"$T/remove.bin/removepkg"
chmod 755 "$T/remove.bin/removepkg"
# run_remove <case>: the plg's remove step, the plugin's files in place; its output is the log
run_remove() {
    CASE=$1
    local rc
    rm -rf /usr/local/emhttp/plugins/ca.mover.tuning
    cp -r "$PLUGIN" /usr/local/emhttp/plugins/
    [ -z "${SETUP:-}" ] || "$SETUP"
    (cd "$T/cwd" && PATH=$T/remove.bin:$PATH bash "$T/remove.sh") >"$MOVER_LOG" 2>"$T/err"
    rc=$?
    check "the step exited 0" 0 "$rc"
    check "stderr held nothing" "" "$(cat "$T/err")"
}

rm -rf /boot/config "${RECORD%/*}" "${FLASH%/*}"
mkdir -p "${CFG%/*}" "${RECORD%/*}" "${FLASH%/*}"
printf 'logging="yes"\n' >"$CFG"
for f in "$RECORD" "$RECORD.changes" "$FLASH" "$FLASH.tmp" "$FLASH.bad" "${FLASH%/*}/old-copies.txt" "${FLASH%/*}/old-copies.txt.tmp" \
    "$UNTRUSTED"; do : >"$f"; done
run_remove "the remove step deletes the sync record, its copies and the list of old copies on the flash drive and both folders, and keeps the settings"
check "the settings are all that stays in the config folder" "${CFG##*/}" "$(ls -A "${CFG%/*}")"
check "the record's folder is gone" no "$([ -e "${RECORD%/*}" ] && echo yes || echo no)"
check "the folder's mark is gone" no "$([ -e "$UNTRUSTED" ] && echo yes || echo no)"
check "the copies' folder is gone" no "$([ -e "${FLASH%/*}" ] && echo yes || echo no)"

mkdir -p "${FLASH%/*}"
: >"${FLASH%/*}/other"
run_remove "the remove step keeps the copies' folder on the flash drive when it holds another file"
check "the other file stays" other "$(ls -A "${FLASH%/*}")"
rm -rf "${FLASH%/*}"

rm -rf "$T/elsewhere"
mkdir -p "$T/elsewhere"
: >"$T/elsewhere/x"
ln -s "$T/elsewhere" "${RECORD%/*}"
run_remove "the remove step keeps a record folder that is a link"
check "the link and what it points to stay" "x" "$(ls -A "${RECORD%/*}/")"
# T is shared with the other test files
rm -rf "${RECORD%/*}" "$T/elsewhere"
mkdir -m 700 "${RECORD%/*}"
: >"$RECORD"
chown 4242 "${RECORD%/*}"
: >"$UNTRUSTED"
run_remove "the remove step keeps a record folder someone else made, and removes its mark"
check "the folder and its file stay" "${RECORD##*/}" "$(ls -A "${RECORD%/*}")"
check "the folder's mark is gone" no "$([ -e "$UNTRUSTED" ] && echo yes || echo no)"

pid_cases run_remove "the remove step"

# remove_without_cfg <case>: the remove step with every file of the plugin in place but cfg.sh
remove_without_cfg() {
    CASE=$1
    local rc
    rm -rf /usr/local/emhttp/plugins/ca.mover.tuning "$T/install.calls"
    cp -r "$PLUGIN" /usr/local/emhttp/plugins/
    rm /usr/local/emhttp/plugins/ca.mover.tuning/cfg.sh
    (cd "$T/cwd" && PATH=$T/remove.bin:$PATH bash "$T/remove.sh") >"$MOVER_LOG" 2>"$T/err"
    rc=$?
    check "the step exited 0, and stderr names cfg.sh" "0|1" "$rc|$(grep -c 'cfg\.sh' "$T/err")"
    check "the step ran to its end: removepkg and update_cron were called" \
        "$(printf '%s\n' "removepkg ca.mover.tuning-$VERSION-x86_64-1" update_cron)" "$(cat "$T/install.calls" 2>/dev/null)"
}
NOT_CHECKED="cfg.sh could not be loaded, so /var/run/mover.pid was not checked and stays as it is."
ended_pid
remove_without_cfg "the remove step without cfg.sh, a mover.pid an ended run left"
check "mover.pid still names that pid" "$ENDED" "$(cat "$PID" 2>&1)"
log_has "$NOT_CHECKED"
rm -f "$PID"
remove_without_cfg "the remove step without cfg.sh, no mover.pid"
log_lacks "$NOT_CHECKED"

finish
