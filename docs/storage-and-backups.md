# Storage and backups

My homelab keeps data in three places:

1. **The cluster nodes** store the apps and databases that run on Kubernetes.
2. **The NAS** stores my photos, personal files and media. It also receives the cluster's backups.
3. **Google Drive** stores an off-site copy of everything I can't replace.

![Cluster nodes back up to the NAS, and the NAS backs up to Google Drive.](images/storage-overview.svg)

Movies, TV shows, metrics, logs and build caches have no off-site copy. I can download or rebuild them.

## What lives where

| Data | Lives on | Backed up to |
| ---- | -------- | ------------ |
| App data and settings | Cluster nodes | NAS, then Google Drive |
| Databases (Immich, Lake, Reitti) | Cluster nodes | NAS, then Google Drive |
| Photos and personal files | NAS, Volume 1 | Google Drive |
| Music | NAS, Volume 2 | Google Drive |
| Movies and TV shows | NAS, Volume 2 | Nowhere |
| Docker apps on the NAS | NAS, Volume 3 | Google Drive |
| GitHub repositories | GitHub | NAS, then Google Drive |
| Metrics, logs and build caches | Cluster nodes | Nowhere |

**Immich is split across two places.** Its database is on the cluster and its photos are on the NAS. A full restore needs both.

## 1. The cluster nodes

[Longhorn](https://longhorn.io) turns the disks inside the Kubernetes nodes into shared storage. Each app asks for a volume and picks how many copies it needs:

| Storage class | Copies | Used for | Backed up by |
| ------------- | ------ | -------- | ------------ |
| `longhorn` | 3, on different nodes | App data and settings | Longhorn, except VictoriaLogs |
| `longhorn-local` | 1, on the same node as the app | Databases, which run two instances each | CloudNativePG |
| `longhorn-single` | 1 | Metrics and caches | Nothing |

Apps reach the big files on the NAS over the network. Immich mounts its photos over SMB. Jellyfin, Navidrome and the download apps mount media over NFS.

## 2. The NAS

The NAS is a Ugreen DH4300 Plus at `10.99.99.151`. Its four drives form three volumes.

![Volume 1 holds photos and personal files, Volume 2 holds movies, shows and music, and Volume 3 holds Docker apps and cluster backups. Volume 2 only has its music copied to Google Drive.](images/nas-volumes.svg)

| Volume | Drives | Used by |
| ------ | ------ | ------- |
| 1 | Drives 1 and 2: 8 TB WD Red Plus 3.5-inch HDDs in RAID 1 | Me, and Immich through the `personal_folder` share |
| 2 | Drive 4: 1 TB 2.5-inch HDD | Jellyfin, Navidrome and the download apps, through `/volume2/media` |
| 3 | Drive 3: 1 TB SATA SSD | Docker apps, in `/volume3/docker-appdata` |

**Volume 2 is drive 4, and Volume 3 is drive 3.** File paths use the volume number. Drive tests use the drive number.

Two of the Docker apps run the backups:

- **VersityGW** gives the cluster an S3 address to send backups to (`10.99.99.151:7070`).
- **Backrest** copies data from the NAS to Google Drive.

## 3. Google Drive

Backrest stores its backups in the `restic-backup` folder, with one encrypted repository per type of data. Opening one takes its password from [`secret.sops.yaml`](../ansible/ugreen/files/backrest/secret.sops.yaml), and decrypting that file takes the age key. **Keep a copy of the age key outside the homelab.**

## When backups run

Cluster backups reach the NAS first. At 09:30, Backrest sends them to Google Drive with the rest of the Docker data.

![Photo, file and music backups start between 00:30 and 06:00. Cluster backups start between 02:00 and 08:45. Docker data and cluster backups go to Google Drive at 09:30.](images/backup-schedule.svg)

All times are Nepal time. Backups that wake the hard drives should start between 03:00 and 08:00. The Immich photo backup is the exception, at 00:30.

### NAS to Google Drive

| Time | Days | What | Drives |
| ---- | ---- | ---- | ------ |
| 00:30 | Every third day of the month (1st, 4th, 7th, …) | Immich photos and external libraries | 1 and 2 |
| 03:15 | Odd days of the month | Personal files | 1 and 2 |
| 04:30 | Friday | Music | 4 |
| 06:00 | Monday | Action camera photos and videos | 1 and 2 |
| 06:00 | Wednesday | Family photos | 1 and 2 |
| 09:30 | Daily | Docker apps and cluster backups | 3 |

Backrest keeps 30 daily, 7 weekly, 12 monthly and 2 yearly copies. It also cleans up and checks each repository once a month, at 03:15 on even days. The schedule is in [`config.json`](../ansible/ugreen/files/backrest/config-ext/config.json).

### Cluster to NAS

| Time | Days | What | Kept |
| ---- | ---- | ---- | ---- |
| 02:00 | Daily | GitHub repositories, by Gickup | |
| 03:00 | Daily | Longhorn's own settings | 30 |
| 04:00 | Daily | App volumes | 6 |
| 05:00 | Saturday | App volumes | 4 |
| 05:47 | Daily | Immich database | 30 days |
| 06:45 | 1st of the month | App volumes | 3 |
| 07:45 | Daily | Lake database | 30 days |
| 08:45 | Daily | Reitti database | 30 days |

Databases also send every change to the NAS as it happens, so they can be restored to any point in the last 30 days.

Longhorn takes snapshots at 00:00, 06:00, 12:00 and 18:00, and frees unused space at 11:00 and 23:00. Both stay on the nodes. Its [schedule](../kubernetes/apps/storage/longhorn/recurring-jobs.yaml) calls the backup group `r2`, an old name. Those backups go to the NAS.

## If something breaks

| What fails | What happens | Restore from |
| ---------- | ------------ | ------------ |
| One cluster node | Apps with three copies and databases with a second instance can run on another node. Metrics or caches on that node are lost. | Usually nothing to restore |
| The whole cluster | Apps and databases stop. Photos and media are safe. | NAS |
| Drive 1 or 2 | Nothing is lost. The other drive has the same data. | Replace the drive |
| Drive 3 (SSD) | Docker apps and cluster backups stop. | Google Drive |
| Drive 4 | Movies and shows are gone. | Google Drive, for music only |
| The whole NAS | Photos, files, media and cluster backups go offline. | Google Drive, except movies and shows |

## Looking after the NAS

### Drive health tests

Ugreen runs these S.M.A.R.T. tests from **Storage → Hard Drive → Status test plan**. Each drive gets its full test on a different day.

| Plan | Drives | Time | First run |
| ---- | ------ | ---- | --------- |
| `Rapid All` | All four | Wednesday at 05:30 | 2027-01-06 |
| `Full HDD 1` | 1 | 2nd of the month at 01:30 | 2027-02-02 |
| `FULL HDD 2` | 2 | 14th of the month at 01:30 | 2027-02-14 |
| `Full HDD 4` | 4 | 20th of the month at 01:30 | 2027-02-20 |
| `Full SSD 3` | 3 | 26th of the month at 10:00 | 2027-02-26 |

**If the hard drives are noisy and nothing seems to be running, check for a full test.** One takes about 10 hours on an 8 TB drive, and the NAS shows little disk activity while it runs. To see when it started, open **Logs → Current Log → Event Log** and search for the drive name.

### Changing Backrest or VersityGW

Ansible copies the config files to the NAS. It doesn't restart anything. You need the age key and SSH access to `ugreen`.

1. Edit the files in [`ansible/ugreen`](../ansible/ugreen). For passwords, use `sops edit`:

   ```bash
   sops edit ansible/ugreen/files/backrest/secret.sops.yaml
   sops edit ansible/ugreen/files/versitygw/secret.sops.yaml
   ```

2. Copy them to the NAS. Enter the NAS sudo password when it asks for `BECOME password`:

   ```bash
   make -C ansible backrest ANSIBLE_ARGS='-K'
   make -C ansible versitygw ANSIBLE_ARGS='-K'
   ```

   To preview the changes first, use `ANSIBLE_ARGS='-K --check'`.

3. Redeploy the project in Ugreen's Docker app.

Type passwords exactly as they are, without extra quotes or doubled dollar signs. The VersityGW keys here are separate from the AWS client settings in `env/versitygw`.

| Installed on the NAS | Contents |
| -------------------- | -------- |
| `/etc/backrest.env`, `/etc/versitygw.env` | Passwords, readable only by root |
| `/etc/backrest-rclone/rclone.conf` | Google Drive login, readable only by root |
| `/volume3/docker-appdata/backrest` | `docker-compose.yaml` and `config-ext/config.json` |
| `/volume3/docker-appdata/versitygw` | `docker-compose.yaml` |

Ansible leaves Backrest's own `config/config.json` and the VersityGW backup data alone.

### After signing in to Google Drive again

Rclone keeps its Google login up to date in `rclone.conf` on the NAS. Ansible only restores that file when it's missing, so the encrypted copy in this repository needs a manual update:

1. Run `sops edit ansible/ugreen/files/backrest/rclone.sops.yaml`.
2. Under `RCLONE_CONFIG: |`, paste all of `/etc/backrest-rclone/rclone.conf`, including the `[google-drive-personal]` line. Indent every line by two spaces.

### Editing the diagrams

Open any [SVG](images/) in [Excalidraw](https://excalidraw.com/). Keep **Embed scene** on when you export it.
