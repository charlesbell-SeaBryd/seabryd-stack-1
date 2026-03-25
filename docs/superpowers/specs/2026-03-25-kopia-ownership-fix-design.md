# Kopia Backup Ownership Fix — Design Spec

**Date:** 2026-03-25
**Status:** Approved

---

## Problem

`kopia-server.service` is stuck in a restart loop (165+ restarts) because its `ExecStartPre` step (`kopia repository status`) fails with `permission denied` on a file in `/mnt/backups/kopia-repo/x/n0_/`.

**Root cause:** `kopia-backup.service` has no `User=` directive and therefore runs as root. When it executed on 2026-03-24 at ~12:35, it wrote at least one index blob owned by `root:root` with `600` permissions. The kopia server service runs as `User=charles` and cannot read root-owned `600` files.

**Cascade:**
1. Root-owned blob in kopia repo → `kopia repository status` exits 1
2. `kopia-server.service` ExecStartPre fails → service never reaches running state → restart loop
3. `kopia-backup.service` has `After=kopia-server.service` → backup job blocked
4. Web UI "Backup Now" button calls `POST /api/kopia/backup-now` → triggers `systemctl start kopia-backup.service` → also blocked

---

## Solution

**Option A selected:** fix ownership + add `User=charles` to backup service.

### Changes

1. **One-time repair** — restore uniform ownership on the kopia repository:
   ```
   sudo chown -R charles:charles /mnt/backups/kopia-repo/
   ```

2. **`/etc/systemd/system/kopia-backup.service`** — add `User=charles` to the `[Service]` section, ensuring all future backup runs write blobs as charles and preventing recurrence.

3. **Reload & restart:**
   ```
   sudo systemctl daemon-reload
   sudo systemctl restart kopia-server.service
   ```

4. **Verify** — confirm `kopia-server.service` reaches `active (running)` and the web UI Backup Now button returns `{"status": "started"}`.

### What is not changing

- No portal code changes — `/api/kopia/backup-now` is correct.
- No changes to `kopia-backup.timer` or the backup script.
- No changes to `kopia-server.service` — already correctly configured with `User=charles`.

---

## Alternatives Considered

**Option B — Run everything as root:** Change `kopia-server.service` to `User=root`. No ownership conflicts, but a security regression for a process with broad filesystem access.

**Option C — Self-healing chown in backup service:** Add `ExecStartPre=chown -R charles:charles /mnt/backups/kopia-repo` to the backup service. Masks the root cause; root still writes blobs as root each run.
