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

![Earlier homelab hardware](.github/images/IMG_9856.jpg)
_Earlier homelab setup, including hardware since retired._

## Storage and backups

See the [illustrated storage and backup guide](docs/storage-and-backups.md) for the Ugreen NAS drive layout, Kubernetes storage, backup schedules, S.M.A.R.T. tests and Ansible configuration.

# Setting it up

## SOPS identities

The [SOPS rules](.sops.yaml) use three independent post-quantum age identities. Any one of a file's recipients can decrypt it.

| Identity | Access | Private key storage |
| --- | --- | --- |
| MacBook | All SOPS files | `secure-enclave.txt`, bound to this Mac and protected by Touch ID |
| Flux | Kubernetes manifests only | `flux-system/sops-age` in the cluster; `flux.agekey.age` encrypted to the Mac locally |
| Recovery | All SOPS files, including the admin credential | Passphrase-encrypted backup in Bitwarden |

Keep the local identity files in `~/Library/Application Support/sops/age/`. Back up the Flux identity separately in Bitwarden, encrypted with a passphrase independent of the Mac. Never install the MacBook or recovery identity in Kubernetes.

## Local access on macOS

Run these commands in Fish from the repository root. Add `direnv hook fish | source` to `~/.config/fish/config.fish` if the hook isn't already enabled. Review `.envrc` and `kubeconfig/config.yaml` before approving them: the kubeconfig's `exec` command runs on your Mac.

```fish
set -Ux SOPS_AGE_KEY_FILE "$HOME/Library/Application Support/sops/age/secure-enclave.txt"
direnv allow
```

Run `direnv allow` again when prompted for the kubeconfig. Review changes before renewing approval.

Inside the repository, direnv selects `kubeconfig/config.yaml`. Its `default` context runs `sops decrypt` to supply the client certificate and private key from `kubeconfig/admin.sops.json` to kubectl in memory. Check the absolute credential path if you move the checkout. Flux cannot decrypt this file. Verify `echo $KUBECONFIG` and `kubectl auth whoami` before replacing any existing admin config.

### Read-only access for agents

From the admin context, create or renew the `default:ai-agent` service account token. The target binds the built-in `view` role cluster-wide and requests a one-year token unless you override `DURATION`. The API server may shorten its lifetime.

```fish
make ai-agent-sa-token
set agent scripts/ai-agent.kubeconfig
chmod 600 $agent
kubectl --kubeconfig $agent auth can-i list pods -A
kubectl --kubeconfig $agent auth can-i get secrets/sops-age -n flux-system
```

Expect `yes`, then `no`. If `~/.kube/config` has no other contexts to preserve, use `mv -i $agent ~/.kube/config` to make it the default outside direnv. Keep this bearer token out of Git. For agents running inside the checkout, explicitly set `KUBECONFIG` to the read-only file. Reject unexpected Touch ID prompts.

## Bootstrap a new cluster

Use an admin kubeconfig for the **target cluster**. A rebuilt K3s cluster may have a new CA and client credentials. In that case, override direnv's `KUBECONFIG` for both Make targets with the new cluster's admin config. Confirm the API server before installing the Flux key.

```fish
kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'
make bootstrap0
```

`bootstrap0` unlocks `flux.agekey.age` with Touch ID and checks its public recipient against `&flux` in `.sops.yaml`. It creates `flux-system` if missing and pipes the verified key to `kubectl create secret` as `flux.agekey`. It neither writes a plaintext key file nor replaces an existing `sops-age` Secret. The cluster must protect this Secret with RBAC and storage encryption.

Install Flux with a GitHub token permitted to bootstrap this repository. The token stays out of shell history.

```fish
begin
    read -lsx -P 'GitHub token: ' GITHUB_TOKEN
    and make bootstrap
end
flux get kustomizations -A
```

## Recovery

### Lost cluster

Restore the cluster and its admin access, run both bootstrap steps, then verify Flux reconciliation. Restore application data from the [storage backups](docs/storage-and-backups.md). Replace the encrypted admin credential and public CA if they changed, then issue a fresh agent token.

### Lost Mac

`secure-enclave.txt` is bound to the original Mac. On the replacement Mac:

1. Restore the passphrase-encrypted recovery and Flux backups from Bitwarden. Keep their passphrases separate from the backups.
2. Generate a new identity with `age-plugin-se keygen --pq --access-control=current-biometry -o secure-enclave.txt` in the local age directory. Replace the `&macbook` recipient in `.sops.yaml` with its new PQ public key.
3. Use the recovery identity to run `sops updatekeys` on each SOPS file, including `kubeconfig/admin.sops.json`. Verify Touch ID access and keep the recovery recipient.
4. Decrypt the Flux backup and pipe it directly into `age` encryption for the new Mac, saving the ciphertext as `flux.agekey.age`. The Flux recipient stays the same.

### Exposed identity

Remove the old recipient and rotate the affected SOPS data keys. Git history still contains old ciphertext, so revoke or rotate any underlying credentials it could reveal. Keep the archived original identity only for pre-migration history.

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

# Requirements

- `sops` and `age` with post-quantum recipient support (tested with SOPS 3.13.3 and age 1.4.0)
- `age-plugin-se` with a Secure Enclave and Touch ID on macOS
- `direnv` 2.38.0 or newer for `require_allowed`
- `kubectl`, `flux`, `make` and [yq v4](https://github.com/mikefarah/yq)

---

# Resources

- Proxmox Cloud init Template - https://technotim.live/posts/cloud-init-cloud-image/
