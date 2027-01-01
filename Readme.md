<h1 align="center">
  Homelab
</h1>

<p align="center">
  <a href="https://github.com/k8s-at-home" alt="Image used with permission from k8s-at-home"><img alt="Image used with permission from k8s-at-home" src="https://avatars.githubusercontent.com/u/61287648" /></a>
</p>

<p align="center">
  <a href="https://k3s.io/">
    <img alt="k3s" src="https://img.shields.io/badge/k3s-v1.34.1-orange?logo=kubernetes&logoColor=white&style=flat-square">
  </a>
  <a href="https://github.com/adityathebe/homelab/commits/master">
    <img alt="GitHub Last Commit" src="https://img.shields.io/github/last-commit/adityathebe/homelab?logo=git&logoColor=white&color=purple&style=flat-square">
  </a>
</p>

<p align="center">
Using GitOps principles and workflow to manage a lightweight <a href="https://k3s.io">k3s</a> cluster.
</p>

# Infrastructure

I've used Techno Tim's [k3s-ansible](https://github.com/techno-tim/k3s-ansible) playbook to deploy a 4 node cluster: one control-plane node and three workers across one Proxmox host plus two bare-metal Kubernetes nodes.

![Dashboard](.github/images/homepage.png)

## Servers

### 1. Mini PCs

| Hostname | Model                | CPU        | RAM  | Storage        | Role              |
| -------- | -------------------- | ---------- | ---- | -------------- | ----------------- |
| wilshere | Beelink EQ14         | Intel N150 | 16GB | 500GB NVMe     | Proxmox 9.2.3     |
| jhapa    | Beelink MINI S13     | Intel N150 | 16GB | 512GB NVMe     | Bare-metal worker |
| lalitpur | Beelink MINI S12 Pro | Intel N100 | 16GB | 512GB SATA SSD | Bare-metal worker |

### 2. Kubernetes Nodes

| Node     | Role          | Host type  | RAM  | IP          |
| -------- | ------------- | ---------- | ---- | ----------- |
| arteta   | control-plane | Proxmox VM | 6GB  | 10.99.99.11 |
| saliba   | worker        | Proxmox VM | 6GB  | 10.99.99.10 |
| jhapa    | worker        | bare metal | 16GB | 10.99.99.13 |
| lalitpur | worker        | bare metal | 16GB | 10.99.99.14 |

### 3. Ugreen NAS DH4300 Plus

| Description | Spec         |
| ----------- | ------------ |
| Server      | Ugreen NAS   |
| IP          | 10.99.99.151 |

The NAS has four drives across three volumes:

| Volume | Physical drives | Data and workloads |
| ------ | --------------- | ------------------ |
| 1 | Drives 1 and 2: two 8 TB WD Red Plus 3.5-inch HDDs in RAID 1 | Personal files, personal backups and photos. Immich accesses its library, external libraries and GoPro photos over SMB through `personal_folder`. |
| 2 | Drive 3: one 1 TB 2.5-inch HDD | Backups and media. Jellyfin, music apps and download clients access `/volume2/media` over NFS. |
| 3 | Drive 4: one 1 TB SATA SSD | Docker applications and their data, including the VersityGW buckets for [Kubernetes backups](#kubernetes-backups) and GitHub repositories. |

[Backrest](ansible/ugreen/files/backrest/config-ext/config.json) runs on Volume 3 but reads personal files and photos from Volume 1 and music from Volume 2. Immich stores photos on Volume 1, while CloudNativePG writes its database backups to Volume 3.

#### Backrest configuration

Encrypt the placeholders in `ansible/ugreen/files/backrest/secret.sops.yaml` with `sops encrypt --in-place` before entering any credentials. Use `sops edit` to transfer the six existing repository passwords, the Backrest login bcrypt hash and the Discord webhook URL from the NAS. Enter the literal values without Compose quoting or doubling dollar signs.

From a machine where `ssh ugreen` works, run `make -C ansible backrest`. The [playbook](ansible/ugreen/backrest.yaml) decrypts the credentials locally, installs `/etc/backrest.env` (`root:root`, `0600`) and copies `docker-compose.yaml` and `config-ext/config.json` to `/volume3/docker-appdata/backrest`. Add `ANSIBLE_ARGS='--check'` to preview changes or `ANSIBLE_ARGS='-K'` if sudo requires a password.

Apply changes in Ugreen Docker. Ansible leaves `/etc/backrest-rclone` and Backrest's writable `config/config.json` untouched.

#### VersityGW configuration

The [VersityGW playbook](ansible/ugreen/versitygw.yaml) decrypts `ansible/ugreen/files/versitygw/secret.sops.yaml` locally with SOPS. Keep the age key on the Ansible controller. If starting with the plaintext placeholders, encrypt the file with `sops encrypt --in-place` before entering any credentials. Use `sops edit` to set `ROOT_ACCESS_KEY` and `ROOT_SECRET_KEY` to the gateway's existing credentials, separate from the AWS client settings in `env/versitygw`.

Run `make -C ansible versitygw` to install `/etc/versitygw.env` (`root:root`, `0600`) and `/volume3/docker-appdata/versitygw/docker-compose.yaml`. Apply the Compose changes in Ugreen Docker. Ansible does not restart the container or modify the bucket data in `./versitygw`.

#### S.M.A.R.T. drive tests

The NAS runs a **rapid test every Wednesday at 15:00** and a **full test on the 1st of each month at 18:00** (NAS local time). Both RAID 1 drives run the full test at the same time.

The drives scan their surfaces internally, so they can stay busy overnight even when the NAS reports little filesystem I/O. On January 1, 2027, both drives reported 40% progress at 22:08, just over four hours into the full test. To check when a test started, open **Logs → Current Log → Event Log** and search for the drive name.

## Kubernetes Storage

| Data                         | Storage               | Details                                                      |
| ---------------------------- | --------------------- | ------------------------------------------------------------ |
| Application data and config  | Longhorn              | Default distributed block storage for application PVCs.      |
| Local or single-replica PVCs | Longhorn variants     | `longhorn-local` and `longhorn-single` for selected workloads. |
| Immich photos                | SMB CSI               | Shared read-write (RWX) volume on the Ugreen NAS.            |
| Movies, TV shows, and music  | Direct NFS pod volumes | NAS paths under `/volume2/media`, including `movies`, `shows`, and `music`. |

The cluster has no NFS `StorageClass`. Media and music apps declare NFS mounts directly in their HelmReleases.

![Earlier homelab hardware](.github/images/IMG_9856.jpg)
_Earlier homelab setup, including hardware since retired._

# Setting it up

1. Put the age private key at sops's default path, then create the flux namespace and the sops secret

```bash
mkdir -p ~/Library/Application\ Support/sops/age
cp <path-to-key.txt> ~/Library/Application\ Support/sops/age/keys.txt

make bootstrap0
```

2. Flux installation

```bash
export GITHUB_TOKEN='ghp_XXXXXXXXXXXXXXXXXXXXXXXXXXXXXX'

make bootstrap
```

# Kubernetes Networking

## Load Balancing and Service Traffic

| Role                            | Provider                | Notes                                                                                                                                                          |
| ------------------------------- | ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Service `LoadBalancer` provider | MetalLB                 | Allocates service external IPs from `first-pool` (`10.99.99.20-10.99.99.30`) for services such as Envoy Gateway.                                               |
| Control plane LB provider       | kube-vip                | Provides the Kubernetes API/control-plane VIP at `10.99.99.222`. kube-vip service load balancing is disabled (`svc_enable=false`).                             |
| Service traffic                 | K3s embedded kube-proxy | K3s runs kube-proxy inside the `k3s server`/`k3s agent` process, not as a Kubernetes DaemonSet. It handles ClusterIP/NodePort/service NAT using iptables mode. |
| Pod networking                  | Flannel VXLAN           | K3s built-in flannel provides pod networking via `flannel.1` and `cni0`.                                                                                       |

K3s `servicelb` (klipper-lb) is disabled, so it is not providing service LoadBalancer functionality.

# DNS Management

This homelab uses a dual ExternalDNS setup to manage both internal (homelab) and external (public) DNS records automatically from Kubernetes resources.

## Architecture

**Two ExternalDNS Instances:**

1. **external-dns (AdGuard Home)** - Internal DNS
   - **Provider**: AdGuard Home via webhook
   - **Sources**: Gateway API HTTPRoute resources
   - **Purpose**: Automatically creates A records for internal service hostnames pointing to Envoy Gateway
   - **Usage**: Internal homelab DNS resolution

2. **external-dns-cloudflare** - External DNS
   - **Provider**: Cloudflare
   - **Sources**: DNSEndpoint CRDs only
   - **Purpose**: Creates CNAME records pointing to Cloudflare Tunnel for external access
   - **Usage**: Public DNS records for services accessible outside the homelab

## How It Works

For a service to be accessible both internally and externally:

1. **Create an HTTPRoute** attached to Envoy Gateway (automatically managed by AdGuard ExternalDNS)

   ```yaml
   apiVersion: gateway.networking.k8s.io/v1
   kind: HTTPRoute
   metadata:
     name: notes
   spec:
     parentRefs:
       - name: envoy-internal
         namespace: network
     hostnames:
       - notes.${HOMELAB_DOMAIN}
     rules:
       - backendRefs:
           - name: notes
             port: 80
   ```

   → AdGuard creates an internal A record for `notes.example.com` pointing to Envoy Gateway.

2. **Create a DNSEndpoint** in `kubernetes/apps/network/external-dns-cloudflare/dnsendpoints.yaml` (managed by Cloudflare ExternalDNS)
   ```yaml
   apiVersion: externaldns.k8s.io/v1alpha1
   kind: DNSEndpoint
   metadata:
     name: homelab-notes
   spec:
     endpoints:
       - dnsName: notes.${HOMELAB_DOMAIN}
         recordType: CNAME
         targets:
           - ${CF_TUNNEL_ID}.cfargotunnel.com
   ```
   → Cloudflare creates: `notes.example.com → CNAME → tunnel`

**Result**: Same DNS name exists in both providers with different targets - internal clients use AdGuard (direct to Envoy Gateway), external clients use Cloudflare (via tunnel).

There are no Kubernetes `Ingress` resources in this cluster; routing is handled with Gateway API resources (`Gateway`, `HTTPRoute`, and `TCPRoute`) through Envoy Gateway.

# Kubernetes Backups

CloudNativePG and Longhorn write local backups to **VersityGW on NAS Volume 3** (`10.99.99.151:7070`) through its S3-compatible API. Backrest schedules a separate daily copy of Docker app data to Google Drive at 09:30 NAS local time.

## PostgreSQL

CloudNativePG (CNPG) schedules daily base backups and continuously archives write-ahead logs (WAL) for point-in-time recovery. Each PostgreSQL cluster uses its own S3 bucket and a 30-day retention policy.

## Longhorn volumes

Longhorn takes snapshots every six hours and sends daily, weekly, and monthly backups to the `longhorn` bucket on VersityGW for volumes in the [recurring backup group](kubernetes/apps/storage/longhorn/recurring-jobs.yaml). The group name `r2` is a legacy label, not the backup destination.

Neither the database nor the volume backups include files mounted directly from the NAS. For example, restoring the Immich database restores its records, not the original photos on the SMB share.

## Requirements

- sops (secrets management)
- age (encryption)
- flux

---

## Resources

- Proxmox Cloud init Template - https://technotim.live/posts/cloud-init-cloud-image/
