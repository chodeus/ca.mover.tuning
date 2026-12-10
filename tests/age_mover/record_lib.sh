#!/bin/bash
# Sourced by test_sync_record.sh and test_stale_copies.sh after lib.sh: the record helpers, rm stand-in and pool configs both use.
# copy_of <share/path>...: a copy on /mnt/user0 as rsync --archive leaves one
copy_of() { local p; for p; do mkdir -p "/mnt/user0/${p%/*}" && cp -a "/mnt/cache/$p" "/mnt/user0/$p"; done; }
# line_of <share/path>: the record line of its copy on /mnt/user0 as stat sees it now
line_of() { printf '%s|user0/%s\n' "$(stat -c '%s|%.9Y|%.9Z' "/mnt/user0/$1")" "$1"; }
# recorded <key>...: exactly these keys in the record
recorded() {
    check "the record holds exactly${*:+ $*}" "$( (($#)) && printf '%s\n' "$@" | LC_ALL=C sort)" \
        "$(sed -E "s/$SYNC_RECORD_KEY//" "$SYNC_RECORD" 2>/dev/null | LC_ALL=C sort)"
}
# flash_holds <key>...: exactly these keys in the record's copy on the flash drive
flash_holds() {
    check "the copy on the flash drive holds exactly${*:+ $*}" "$( (($#)) && printf '%s\n' "$@" | LC_ALL=C sort)" \
        "$(gzip -dc "$SYNC_RECORD_FLASH" 2>/dev/null | sed -E "s/$SYNC_RECORD_KEY//" | LC_ALL=C sort)"
}
# on_flash: the copy's folder on the flash drive, which a run makes with its first copy
on_flash() { mkdir -p "${SYNC_RECORD_FLASH%/*}"; }
# a stand-in rm that cannot remove the copy, as on a flash drive gone read-only
mkdir -p "$T/keepflash"
printf '#!/bin/sh\ncase "$*" in *%s*) exit 1 ;; esac\nexec %q "$@"\n' "$SYNC_RECORD_FLASH" "$(command -v rm)" >"$T/keepflash/rm"
chmod 755 "$T/keepflash/rm"
# the pools as Unraid configures them: the shares' primary and two others
mkdir -p "$POOLCFG_DIR" && touch "$POOLCFG_DIR"/cache.cfg "$POOLCFG_DIR"/other.cfg "$POOLCFG_DIR"/other2.cfg
