#!/bin/bash
#
# Check if the status of zpool is healthy and sent the notification otherwise.
#
# Based on: https://github.com/OliverHi/zfs-homeserver/blob/main/ansible/templates/zpoolStatusCheck.sh

set -euo pipefail

source /usr/local/lib/zfs-common.sh

LOGFILE="/var/log/zfs-admin/zfs-status.log"

if [ "$(zpool_health "${MAIN_POOL}")" != "healthy" ]; then
    echo "$(date) - Alarm - zpool ${MAIN_POOL} is not healthy" >> "$LOGFILE"
    notify_pushover \
        "zpool status unhealthy" \
        "The status of pool ${MAIN_POOL} does not seem to be healthy" \
        "$LOGFILE"
else
    echo "$(date) - zpool ${MAIN_POOL} status is healthy" >> "$LOGFILE"
fi
