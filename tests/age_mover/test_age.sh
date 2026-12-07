#!/bin/bash
# The age filter of a cache:yes share that synchronizes decides moves only: its younger files stay on the pool and are
# synchronized, through the real share loop, planner and moves.
. "$(dirname "$0")/lib.sh"

yes='shareUseCache="yes"\nshareCachePool="cache"'
prefer='shareUseCache="prefer"\nshareCachePool="cache"'
# every file of the pool is due to move but for the age filter
MOVE=(movingThreshold 0 freeingThreshold 0 age yes daysold 5)

begin "a synchronizing share's file younger than the age filter stays on its pool and is synchronized; an older one moves" \
    synchronizeCache yes "${MOVE[@]}"
mk cache sh/new.txt sh/old.txt
touch -d '10 days ago' /mnt/cache/sh/old.txt
planned "$yes" "move from primary|/mnt/cache|/mnt/user0|sh/old.txt"$'\n'"sync from primary|/mnt/cache|/mnt/user0|sh/new.txt"
cache_is sh sh/new.txt
array_is sh sh/new.txt sh/old.txt
plan_log_has 'Age applied when planning: files younger than 5 days stay on cache and are synced when due'
plan_log_lacks 'Adding Age'

begin "a share that does not synchronize lists only the files older than the age filter" "${MOVE[@]}"
mk cache sh/new.txt sh/old.txt
touch -d '10 days ago' /mnt/cache/sh/old.txt
planned "$yes" "move from primary|/mnt/cache|/mnt/user0|sh/old.txt"
cache_is sh sh/new.txt
array_is sh sh/old.txt
plan_log_has 'Age (modification time) 5'
plan_log_lacks 'Age applied when planning'

begin "with CTIME, a file of an old modification time but a new change time, as after a rename, stays and is synchronized" \
    synchronizeCache yes ctime yes "${MOVE[@]}"
mk cache sh/renamed.txt
touch -d '10 days ago' /mnt/cache/sh/renamed.txt
planned "$yes" "sync from primary|/mnt/cache|/mnt/user0|sh/renamed.txt"
cache_is sh sh/renamed.txt
array_is sh sh/renamed.txt

begin "with ATIME, the file of a new access time stays and is synchronized; the one of an old access time moves" \
    synchronizeCache yes atime yes "${MOVE[@]}"
mk cache sh/read.txt sh/unread.txt
touch -m -d '10 days ago' /mnt/cache/sh/read.txt
touch -a -d '10 days ago' /mnt/cache/sh/unread.txt
planned "$yes" "move from primary|/mnt/cache|/mnt/user0|sh/unread.txt"$'\n'"sync from primary|/mnt/cache|/mnt/user0|sh/read.txt"
cache_is sh sh/read.txt
array_is sh sh/read.txt sh/unread.txt

begin "a hardlink pair younger than the age filter stays whole and is synchronized whole" synchronizeCache yes "${MOVE[@]}"
mk cache sh/a.txt
ln /mnt/cache/sh/a.txt /mnt/cache/sh/b.txt
planned "$yes" "sync from primary|/mnt/cache|/mnt/user0|sh/a.txt"$'\n'"sync from primary|/mnt/cache|/mnt/user0|sh/b.txt"
cache_is sh sh/a.txt sh/b.txt
links 2 sh/a.txt

begin "Rebalance leaves a synchronizing share's younger file on another pool, and moves the older one to the array" \
    rebalanceShares yes synchronizeCache yes "${MOVE[@]}"
mkdir -p /mnt/cache/sh
mk other sh/new.txt sh/old.txt
touch -d '10 days ago' /mnt/other/sh/old.txt
planned "$yes" "move unattended to secondary|/mnt/other|/mnt/user0|sh/old.txt"$'\n'"keep misplaced|/mnt/other|none|sh/new.txt"
holds other sh sh/new.txt
array_is sh sh/old.txt

begin "below the moving threshold, a synchronizing share syncs its files younger and older than the age filter" \
    synchronizeCache yes age yes daysold 5 movingThreshold 100
mk cache sh/new.txt sh/old.txt
touch -d '10 days ago' /mnt/cache/sh/old.txt
planned "$yes" "sync from primary|/mnt/cache|/mnt/user0|sh/old.txt"$'\n'"sync from primary|/mnt/cache|/mnt/user0|sh/new.txt"
cache_is sh sh/new.txt sh/old.txt
array_is sh sh/new.txt sh/old.txt

begin "a Move All run moves a synchronizing share's file younger than the age filter" \
    synchronizeCache yes age yes daysold 5 omovercfg yes omoverthresh 0
mk cache sh/new.txt
planned "$yes" "move from primary|/mnt/cache|/mnt/user0|sh/new.txt"
cache_is sh
array_is sh sh/new.txt
plan_log_lacks 'Age applied when planning'

begin "a cache:prefer share's file on the array younger than the age filter stays there; an older one comes to the pool" \
    synchronizeCache yes age yes daysold 5
mkdir -p /mnt/cache/sh
mk disk1 sh/new.txt sh/old.txt
touch -d '10 days ago' /mnt/disk1/sh/old.txt
planned "$prefer" "move from secondary|/mnt/disk1|/mnt/cache|sh/old.txt"
holds disk1 sh sh/new.txt
cache_is sh sh/old.txt

finish
