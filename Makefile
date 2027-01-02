terraform-cloudflare:
	cd terraform/cloudflare && terraform apply

terraform-sops-encrypt:
	sops --encrypt --in-place terraform/cloudflare/secret.sops.yaml

terraform-sops-decrypt:
	sops --decrypt --in-place terraform/cloudflare/secret.sops.yaml

# Verify the Flux identity before creating the Secret. Never pipe a failed unlock into kubectl.
bootstrap0:
	@set -eu; \
	age_dir="$$HOME/Library/Application Support/sops/age"; \
	expected=$$(yq -er '.public_keys[] | select(anchor == "flux")' .sops.yaml); \
	unset identity; \
	identity=$$(age -d -i "$$age_dir/secure-enclave.txt" "$$age_dir/flux.agekey.age"); \
	actual=$$(printf '%s\n' "$$identity" | age-keygen -y); \
	if [ -z "$$actual" ] || [ "$$actual" != "$$expected" ]; then \
		echo 'Flux identity does not match &flux in .sops.yaml' >&2; exit 1; \
	fi; \
	namespace=$$(kubectl get namespace flux-system --ignore-not-found -o name); \
	if [ -z "$$namespace" ]; then kubectl create namespace flux-system; fi; \
	printf '%s\n' "$$identity" | kubectl create secret generic sops-age \
		--namespace=flux-system --from-file=flux.agekey=/dev/stdin 2>/dev/null || \
		{ echo 'Could not create flux-system/sops-age. Check permissions and whether it already exists.' >&2; exit 1; }

# Installs flux
bootstrap:
	flux bootstrap github \
    --private=false \
    --repository=homelab \
    --personal \
    --owner=adityathebe \
    --token-auth \
    --path kubernetes/bootstrap


# Create a kubeconfig for the read-only ai-agent service account (scripts/ai-agent.kubeconfig).
# The ServiceAccount has the built-in "view" ClusterRole attached.
# Override DURATION env var to set token expiry (default: 8760h = 365d).
# Usage:
#   make ai-agent-sa-token
#   env DURATION=24h make ai-agent-sa-token
ai-agent-sa-token:
	bash scripts/ai-agent-sa-token.sh
