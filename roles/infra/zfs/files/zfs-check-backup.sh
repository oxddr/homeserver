#!/bin/bash
#
# Check whether the backup pool has recent snapshot. Alert otherwise.
#
# Based on https://github.com/OliverHi/zfs-homeserver/blob/main/ansible/templates/backupCheck.sh

set -euo pipefail

source /usr/local/lib/zfs-common.sh

LOGFILE="/var/log/zfs-admin/zfs-check-backup.log"

day_start_epoch=$(date -d "today 00:00:00" +%s)
day_start_human=$(date -d "@$day_start_epoch" "+%Y-%m-%d %H:%M %Z")

has_recent_backups=false
latest_snapshot="none"
latest_snapshot_epoch=0

for backup_pool in "${BACKUP_POOLS[@]}"
do
    if [ "$(zpool_health "$backup_pool")" == "healthy" ]
    then
        echo "$(date) - Found online pool $backup_pool" >> "$LOGFILE"
        # find and compare latest snapshot creation timestamp to start of today
        pool_latest_epoch=$("$ZFS" list \
                                -H \
                                -p \
                                -t snapshot \
                                -o creation \
                                -s creation \
                                -r "$backup_pool" 2>/dev/null \
                                  | tail -n 1 || true)

        if [[ "$pool_latest_epoch" =~ ^[0-9]+$ ]]; then
            pool_latest_human=$(date -d "@$pool_latest_epoch" "+%Y-%m-%d %H:%M %Z")
            if (( pool_latest_epoch > latest_snapshot_epoch )); then
                latest_snapshot_epoch=$pool_latest_epoch
                latest_snapshot="$pool_latest_human ($backup_pool)"
            fi
            echo "$(date) - Latest snapshot from pool $backup_pool is from $pool_latest_human and today started at $day_start_human" >> "$LOGFILE"

            if (( pool_latest_epoch >= day_start_epoch )); then
                echo "$(date) - Backups for $backup_pool are up to date" >> "$LOGFILE"
                has_recent_backups=true
            else
                echo "$(date) - Backups for $backup_pool are not up to date. Last one is from $pool_latest_human" >> "$LOGFILE"
            fi
        else
            echo "$(date) - No snapshots found on pool $backup_pool" >> "$LOGFILE"
        fi
    fi
done

if [ "$has_recent_backups" = true ]; then
    echo "$(date) - Found recent backups. Run finished" >> "$LOGFILE"
else
    echo "$(date) - Alarm - no recent backups found!!" >> "$LOGFILE"
    notify_pushover \
        "No recent backups" \
        "Unable to find recent backups on the server. Last one is from $latest_snapshot" \
        "$LOGFILE"
fi
