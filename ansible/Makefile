# Install or upgrade k3s
k3s:
	cd main && ansible-playbook playbooks/k3s.yaml

# Setup k8s workers
workers:
	cd main && ansible-playbook playbooks/workers.yaml

ubuntu:
	cd main && ansible-playbook playbooks/ubuntu.yaml

vms:
	cd main && echo "$$ANSIBLE_VAULT_PASS" | ansible-playbook --vault-password-file='/bin/cat' playbooks/vms.yaml

# Example: make cloud-init-template EXTRA_VARS="-e target_host=ramsey"
cloud-init-template:
	cd main && ansible-playbook playbooks/proxmox-cloud-init-template.yaml $(EXTRA_VARS)

backrest:
	cd ugreen && ansible-playbook -i inventory backrest.yaml $(ANSIBLE_ARGS)

versitygw:
	cd ugreen && ansible-playbook -i inventory versitygw.yaml $(ANSIBLE_ARGS)
