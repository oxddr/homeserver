export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# ZFS
MAIN_POOL="{{ zfs.pool_name }}"
BACKUP_POOLS=({{ zfs.backup.pools | map("to_json") | join(" ") }})
BACKUP_FS=({{ zfs.backup.filesystems | map("to_json") | join(" ") }})

# Pushover
PUSHOVER_TOKEN="{{ vault_pushover.token }}"
PUSHOVER_USER="{{ vault_pushover.user }}"

SYNCOID="/usr/sbin/syncoid"
ZFS="/sbin/zfs"
ZFS_PRUNE="/usr/local/bin/zfs-prune-snapshots"
ZPOOL="/sbin/zpool"


zpool_health() {
    local pool="$1"
    local status
    status=$("$ZPOOL" status -x "$pool" 2>/dev/null || true)
    if [ "$status" != "pool '$pool' is healthy" ]; then
        echo "unhealthy"
    else
        echo "healthy"
    fi
}

notify_pushover() {
    local title="$1"
    local message="$2"
    local logfile="${3:-/dev/null}"
    local response
    if response=$(curl -fsS --max-time 30 \
        -F "token=$PUSHOVER_TOKEN" \
        -F "user=$PUSHOVER_USER" \
        -F "title=$title" \
        -F "message=$message" \
        https://api.pushover.net/1/messages.json 2>&1); then
        echo "$(date) - Pushover notification sent ($title): $response" >> "$logfile"
    else
        echo "$(date) - Failed to send Pushover notification ($title): $response" >> "$logfile"
        return 1
    fi
}
