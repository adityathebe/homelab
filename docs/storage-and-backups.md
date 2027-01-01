# Storage and backups

The Ugreen NAS stores personal files and media on hard drives and receives Kubernetes backups on its SSD. Backrest copies selected files and the backup buckets to Google Drive.

[Storage topology](#storage-topology) · [Kubernetes storage](#kubernetes-storage) · [Backup flow](#kubernetes-backups) · [Schedule](#nas-backup-schedule) · [Drive tests](#smart-drive-tests) · [Ansible](#ansible-configuration)

To edit a diagram, open its [SVG](images/) in [Excalidraw](https://excalidraw.com/). Keep **Embed scene** enabled when exporting it again.

## Storage topology

Immich mounts photos over SMB. Jellyfin, Navidrome and the download clients mount media over NFS. Their application data stays on Longhorn in the cluster. Backup jobs write to the NAS over S3.

![The four-node K3s cluster connects to personal_folder on Volume 1 over SMB, /volume2/media over NFS and VersityGW on Volume 3 over S3.](images/storage-topology.svg)

The Ugreen DH4300 Plus (`10.99.99.151`) has four SATA drives across three storage pools. Use the **physical drive number** for S.M.A.R.T. tests and the **volume number** for file paths.

| Storage pool / volume | Physical drives | Data and workloads |
| --------------------- | --------------- | ------------------ |
| 1 | Drives 1 and 2: two 8 TB WD Red Plus 3.5-inch HDDs in RAID 1 | Personal files, personal backups and photos. Immich accesses its library, external libraries and GoPro photos over SMB through `personal_folder`. |
| 2 | Drive 4: one 1 TB 2.5-inch HDD | Backups and media. Jellyfin, music apps and download clients access `/volume2/media` over NFS. |
| 3 | Drive 3: one 1 TB SATA SSD | Docker applications and their data, including the VersityGW buckets for [Kubernetes backups](#kubernetes-backups) and GitHub repositories. |

## Kubernetes storage

| Data                         | Storage               | Details                                                      |
| ---------------------------- | --------------------- | ------------------------------------------------------------ |
| Application data and config  | Longhorn              | Default distributed block storage for application PVCs.      |
| Local or single-replica PVCs | Longhorn variants     | `longhorn-local` and `longhorn-single` for selected workloads. |
| Immich photos                | SMB CSI               | Shared read-write (RWX) volume on the Ugreen NAS.            |
| Movies, TV shows, and music  | Direct NFS pod volumes | NAS paths under `/volume2/media`, including `movies`, `shows`, and `music`. |

The cluster has no NFS `StorageClass`. Media and music apps declare NFS mounts directly in their HelmReleases.

## Kubernetes backups

CloudNativePG, Longhorn and Gickup write backups to **VersityGW on NAS Volume 3** (`10.99.99.151:7070`) through its S3-compatible API. [Backrest](#nas-backup-schedule) copies the buckets to Google Drive as part of the Docker app data backup.

![Kubernetes and GitHub backups reach Google Drive through VersityGW on the SSD. Backrest reads personal files, photos and music directly from the HDDs.](images/backup-flow.svg)

Database and Longhorn backups exclude files mounted directly over SMB or NFS. **Immich needs two backups:** restore the records from PostgreSQL and the original photos from Backrest.

| Backup | Start (Nepal time) |
| ------ | ------------------ |
| GitHub repositories (Gickup) | Daily at 02:00 |
| Longhorn system | Daily at 03:00 |
| Longhorn volumes | Daily at 04:00, Saturday at 05:00 and the 1st of each month at 06:45 |
| PostgreSQL base backups | Daily at 05:47 (Immich), 07:45 (Lake) and 08:45 (Reitti) |

### PostgreSQL

CloudNativePG (CNPG) schedules daily base backups and continuously archives write-ahead logs (WAL) for point-in-time recovery. Each PostgreSQL cluster uses its own S3 bucket and a 30-day retention policy.

### Longhorn volumes

Longhorn sends backups to the `longhorn` bucket on VersityGW for volumes in the [recurring backup group](../kubernetes/apps/storage/longhorn/recurring-jobs.yaml). The group name `r2` is a legacy label, not the backup destination. Longhorn also takes local snapshots at 00:00, 06:00, 12:00 and 18:00 and runs filesystem trim at 11:00 and 23:00 on cluster storage.

## NAS backup schedule

All times are Nepal time (`Asia/Kathmandu`). The preferred window for backups that wake the HDDs is **03:00–08:00**. The Immich photo backup still starts at **00:30**. SSD-only jobs can run outside this window.

![Scheduled start times by drive over 24 hours. The 00:30 photo backup falls before the preferred 03:00–08:00 HDD window.](images/backup-timeline.svg)

[Backrest](../ansible/ugreen/files/backrest/config-ext/config.json) runs on Volume 3 and copies the following data to Google Drive:

| Start | Frequency | Data | Source drives |
| ----- | --------- | ---- | ------------- |
| 00:30 | 1st, 4th, 7th, … of each month | Immich photos and external libraries | HDDs 1 and 2 |
| 03:15 | Odd days of the month | Personal files | HDDs 1 and 2 |
| 04:30 | Friday | Music | HDD 4 |
| 06:00 | Monday | Action camera photos and videos | HDDs 1 and 2 |
| 06:00 | Wednesday | Family photos | HDDs 1 and 2 |
| 09:30 | Daily | Docker app data, including VersityGW buckets | SSD 3 |

## S.M.A.R.T. drive tests

Ugreen manages these plans under **Storage → Hard Drive → Status test plan**. Each drive has its own monthly full test so the RAID 1 drives no longer start their scans together.

| Plan | Drives | Test | Schedule | First run |
| ---- | ------ | ---- | -------- | --------- |
| `Rapid All` | All four | Rapid | Wednesday at 05:30 | 2027-01-06 |
| `Full HDD 1` | HDD 1 | Full | 2nd of each month at 01:30 | 2027-02-02 |
| `FULL HDD 2` | HDD 2 | Full | 14th of each month at 01:30 | 2027-02-14 |
| `Full HDD 4` | HDD 4 | Full | 20th of each month at 01:30 | 2027-02-20 |
| `Full SSD 3` | SSD 3 | Full | 26th of each month at 10:00 | 2027-02-26 |

Full HDD tests start before the backup window and can continue past 08:00. The drives scan internally, so they can stay busy even when the NAS reports little filesystem I/O. On January 1, 2027, both 8 TB drives reported 40% progress after 4 hours and 8 minutes. To check when a test started, open **Logs → Current Log → Event Log** and search for the drive name.

## Ansible configuration

Run the commands below from the repository root on a machine with the age key and SSH access to `ugreen`. Ansible installs files. Ugreen Docker manages the containers.

### Backrest

Use `sops edit ansible/ugreen/files/backrest/secret.sops.yaml` to update the six repository passwords, the Backrest login bcrypt hash and the Discord webhook URL. Enter the literal values without Compose quoting or doubling dollar signs.

All six repositories use the `google-drive-personal` rclone remote. Its config lives outside the Docker app data backup. After reauthorizing Google Drive, run `sops edit ansible/ugreen/files/backrest/rclone.sops.yaml` and update `RCLONE_CONFIG: |` with the entire contents of `/etc/backrest-rclone/rclone.conf`, indenting every line by two spaces. Include the `[google-drive-personal]` header and the token.

Run `make -C ansible backrest ANSIBLE_ARGS='-K'`. Enter the NAS sudo password at the `BECOME password` prompt. Use `ANSIBLE_ARGS='-K --check'` to preview changes. The [playbook](../ansible/ugreen/backrest.yaml) decrypts the credentials locally, installs `/etc/backrest.env` (`root:root`, `0600`) and copies `docker-compose.yaml` and `config-ext/config.json` to `/volume3/docker-appdata/backrest`.

Ansible creates `/etc/backrest-rclone` (`root:root`, `0700`) and restores `rclone.conf` (`root:root`, `0600`) from `RCLONE_CONFIG` **only when the file is missing**. Rclone refreshes OAuth tokens in that file. Ansible never overwrites it or puts `RCLONE_CONFIG` in the container environment.

Apply Compose changes in Ugreen Docker. Ansible leaves Backrest's writable `config/config.json` untouched.

### VersityGW

The [VersityGW playbook](../ansible/ugreen/versitygw.yaml) decrypts the credentials locally with SOPS. Use `sops edit ansible/ugreen/files/versitygw/secret.sops.yaml` to update `ROOT_ACCESS_KEY` and `ROOT_SECRET_KEY`, separate from the AWS client settings in `env/versitygw`.

Run `make -C ansible versitygw ANSIBLE_ARGS='-K'` to install `/etc/versitygw.env` (`root:root`, `0600`) and `/volume3/docker-appdata/versitygw/docker-compose.yaml`. Apply the Compose changes in Ugreen Docker. Ansible does not restart the container or modify the bucket data in `./versitygw`.
