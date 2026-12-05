# ZFS Scripts — Remaining Improvements & Design Decisions

Follow-up items from the ZFS role audit that require deliberate policy or design choices before implementation.

---

## 1. Monthly Snapshot Retention on Backup Pools

- **Where:** `roles/zfs/files/zfs-backup.sh` (lines 40–41)
- **Current state:**
  ```bash
  "$ZFS_PRUNE" -p 'zfs-auto-monthly' 16w "$backup_pool" >> "$LOGFILE" 2>&1
  # yearly kept forever
  ```
- **Issue:**
  - Prefix typo: `zfs-auto-snapshot` names monthly snapshots `zfs-auto-snap_monthly-…`, not `zfs-auto-monthly`, so line 40 matches nothing and monthly snapshots are never pruned.
  - Fixing the typo while keeping `16w` (~3.7 months) will **immediately delete all existing monthly backups older than 16 weeks** on the next run (which is barely longer than `weekly` at `3M` and shorter than the source pool's 12-month monthly retention).
  - `zfs-auto-snapshot` does not create `yearly` snapshots, so the `# yearly kept forever` comment is misleading.
- **Check on server first:**
  ```bash
  zfs list -t snapshot -r backup-toshiba-4t | grep monthly
  zpool list backup-toshiba-4t
  ```
- **Decision needed:**
  - [ ] Choose desired monthly retention on backup pools (e.g., `1y`, `2y`, `16M`, or keep forever / remove the monthly prune line).
  - [ ] Fix prefix to `zfs-auto-snap_monthly` (or remove line if keeping monthly snapshots indefinitely) and update the comment.

---

## 2. Snapshot Tooling & Protecting Backup Pools from `zfs-auto-snapshot`

- **Where:** `roles/zfs/tasks/main.yaml` (lines 2–64)
- **Issue:**
  - Debian's `zfs-auto-snapshot` runs in opt-out mode by default (`//` without `--default-exclude`), meaning it snapshots **every** imported pool unless `com.sun:auto-snapshot=false` is explicitly set. This applies to all 5 Debian cron entries: `/etc/cron.d/zfs-auto-snapshot` (`frequent`) plus `/etc/cron.{hourly,daily,weekly,monthly}/zfs-auto-snapshot`.
  - If `com.sun:auto-snapshot=false` was not set manually on `backup-toshiba-4t` / `backup-wd-4t`, `zfs-auto-snapshot` will take independent snapshots on the backup pools. Consequences (verified against `syncoid` v2.2.0 and the current scripts):
    - `syncoid` does **not** fail. It passes `-F` to `zfs receive` by default (unless `--no-rollback`), so stray snapshots on `backup/backups/<fs>` are **silently rolled back and destroyed** on the next run.
    - Stray snapshots on the pool root (`backup-*-4t`) and the `backup-*-4t/backups` parent are never touched by `syncoid`, so they accumulate (bounded only by `zfs-auto-snapshot`'s own `--keep`).
    - Because `zfs-check-backup.sh` lists `-r "$backup_pool"`, a single 15-minute `frequent` snapshot on the pool root keeps the freshness check **permanently green even if replication is completely broken**.
  - `sanoid` is installed (Debian's package ships both `sanoid` and `syncoid`) and its `sanoid.timer` is likely enabled. Debian's `sanoid.service` has `ConditionFileNotEmpty=/etc/sanoid/sanoid.conf`, so without a config the unit is **skipped** (condition check), not failed — harmless noise in the journal, not an active problem, but worth disabling if staying on Option A.
- **Check on server first:**
  ```bash
  zfs get com.sun:auto-snapshot backup-toshiba-4t backup-wd-4t
  zfs list -t snapshot -o name,creation backup-toshiba-4t backup-toshiba-4t/backups   # stray root-level snapshots?
  systemctl status sanoid.timer sanoid.service
  ```
- **Options:**
  - **Option A (keep `zfs-auto-snapshot`):** Explicitly enforce `com.sun:auto-snapshot=false` on both backup pool roots via Ansible (single point of control; children inherit). Switching to `--default-exclude` is also possible but requires editing all 5 cron files, so property-based exclusion is preferred. Disable/mask `sanoid.timer`.
  - **Option B (consolidate on `sanoid`):** Replace `zfs-auto-snapshot` + `zfs-prune-snapshots` with `/etc/sanoid/sanoid.conf`, which natively manages both source snapshotting and backup-target pruning (`autosnap = no`, `autoprune = yes`) in one place.
- **Decision needed:**
  - [ ] Choose Option A (`zfs-auto-snapshot` + enforce `com.sun:auto-snapshot=false` on backup pools + disable `sanoid.timer`) or Option B (migrate to `sanoid`).
  - [ ] Regardless of option: make `zfs-check-backup.sh` look at the replicated datasets (`$backup_pool/backups/$fs`) rather than `-r "$backup_pool"` so pool-root snapshots can't mask a dead replication (overlaps with item 5).

---

## 3. Backup Error Isolation & Failure Handling

- **Where:** `roles/zfs/files/zfs-backup.sh` (lines 27–41)
- **Issue:**
  - With `set -euo pipefail`, a single `$SYNCOID` failure on `docker` (first in `BACKUP_FS`) aborts the entire script: `personal` is never synced, pruning never runs (so disk-full cannot self-recover), and any second connected backup pool is skipped.
  - Same if any `$ZFS_PRUNE` invocation exits non-zero.
- **Decisions needed:**
  - [ ] Isolate per-dataset and per-pool errors so one failure logs clearly and continues processing remaining datasets/pools.
  - [ ] Decide whether pruning should still run on a pool if `syncoid` failed for that pool (helps recover from disk-full, but skip if the pool became unhealthy/disconnected).
  - [ ] Decide whether `zfs-backup.sh` should send an immediate Pushover alert on `syncoid` failure (likely rate-limited) or continue relying on the daily `zfs-check-backup.sh`.

---

## 4. Pool State Model & Backup Pool Health Monitoring

- **Where:**
  - `roles/zfs/templates/zfs-common.sh` (lines 18–27, `zpool_health`)
  - `roles/zfs/files/zfs-status.sh` (lines 13–21)
  - `roles/zfs/files/zfs-backup.sh` (lines 22, 42–45)
- **Issue:**
  - `zpool_health` returns only `healthy` or `unhealthy`, conflating "pool not imported (unplugged drive)" with "pool imported but DEGRADED/FAULTED/checksum errors".
  - `zfs-status.sh` only checks `MAIN_POOL` (`tank`), never imported `BACKUP_POOLS`. If a connected backup drive develops errors, `zfs-backup.sh` logs `is not online. Trying to import it` and silently skips it with no alert.
  - When `zpool import` succeeds for a newly connected drive, `zfs-backup.sh` does not run the backup until the next 30-minute tick.
  - `zpool import` without `-N` auto-mounts backup datasets unless `canmount=off` / `mountpoint=none` was configured on the backup pool.
- **Decisions needed:**
  - [ ] Split pool inspection into 3 states: `absent` (not imported), `healthy`, and `unhealthy` (imported with errors).
  - [ ] Monitor any imported pools in `BACKUP_POOLS` inside `zfs-status.sh`.
  - [ ] Decide whether `zfs-backup.sh` should import with `-N` (`zpool import -N`) and immediately proceed to back up on the same run if import succeeds.

---

## 5. Per-Dataset & Multi-Pool Backup Freshness Rules

- **Where:** `roles/zfs/files/zfs-check-backup.sh` (lines 20–53)
- **Issue:**
  - Currently checks the single newest snapshot across `-r "$backup_pool"`.
  - `tank/personal` takes snapshots every 15m while `tank/docker` only takes weekly/monthly snapshots (`roles/zfs/tasks/main.yaml`, lines 44–50). A pool-wide check cannot detect if one dataset silently stopped replicating while the other succeeded.
  - If two backup drives are connected at once, a stale drive is ignored as long as the other drive is fresh.
- **Options:**
  - **Per-dataset parity check:** For each `fs` in `BACKUP_FS`, verify the latest snapshot on `$backup_pool/backups/$fs` matches `$MAIN_POOL/$fs`'s latest snapshot (or is within an allowed lag). Works cleanly for both 15-minute `personal` and weekly `docker`.
  - **Per-dataset max-age:** Configure separate max-age thresholds (e.g., `personal` ≤ 24h, `docker` ≤ 8d).
- **Decisions needed:**
  - [ ] Choose per-dataset check strategy (source-vs-backup parity vs. per-dataset age thresholds).
  - [ ] Decide multi-pool semantics when >1 backup pool is online (pass if *any* pool is up to date, or alert if *any online* pool is stale).

---

## 6. Alert Throttling, Details & Recovery Notifications in `zfs-status.sh`

- **Where:** `roles/zfs/files/zfs-status.sh` (lines 13–21), `roles/zfs/tasks/main.yaml` (lines 93–97)
- **Issue:**
  - Runs every 15 minutes (`*/15`) with no deduplication — a degraded/resilvering pool sends **96 Pushover alerts/day**.
  - Alert message doesn't include actual `zpool status -x` details, so you can't tell *what* failed without SSHing in.
  - No notification when the pool returns to `healthy`.
- **Decisions needed:**
  - [ ] Add state tracking (e.g., `/var/lib/zfs-admin/status-<pool>.state`) to alert immediately on `healthy → unhealthy`, repeat at a chosen cooldown (e.g., every 6h or 24h), and send a recovery alert on `unhealthy → healthy`.
  - [ ] Include truncated `zpool status -x "$pool"` output in the Pushover message body (Pushover limit: 1024 chars).
