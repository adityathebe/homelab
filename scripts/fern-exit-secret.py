#!/usr/bin/env python3
"""Run from the repo root: python3 scripts/fern-exit-secret.py /path/to/fern-exit.conf"""

import base64
import configparser
import ipaddress
import json
from pathlib import Path
import re
import subprocess
import sys

target = Path("kubernetes/apps/fern/fern-exit/secret.sops.yaml")
if len(sys.argv) != 2:
    sys.exit(__doc__)

# Rebuild only the Fly fields we need. Never copy DNS, hooks or default routes.
config = configparser.ConfigParser(interpolation=None, inline_comment_prefixes=("#", ";"))
try:
    with open(sys.argv[1]) as source:
        config.read_file(source)
    if config.sections() != ["Interface", "Peer"] or config.defaults():
        sys.exit("Expected one WireGuard interface and one Fly peer.")
    interface, peer = config["Interface"], config["Peer"]
    address = ipaddress.IPv6Interface(interface["Address"])
    allowed = ipaddress.IPv6Network(peer["AllowedIPs"])
    if (
        not allowed.subnet_of(ipaddress.IPv6Network("fdaa::/16"))
        or not address.network.subnet_of(allowed)
        or address.scope_id
    ):
        sys.exit("Expected a Fly-only AllowedIPs range containing the interface address.")
    if not re.fullmatch(r"[a-zA-Z0-9.-]+:51820", peer["Endpoint"]):
        sys.exit("Check the Fly endpoint against the UDP port in networkpolicy.yaml.")
    keys = [interface["PrivateKey"], peer["PublicKey"]]
    if "PresharedKey" in peer:
        keys.append(peer["PresharedKey"])
    if any(len(base64.b64decode(key, validate=True)) != 32 for key in keys):
        sys.exit("Invalid WireGuard key length.")
except (configparser.Error, KeyError, ValueError, OSError):
    sys.exit("Cannot read a valid Fly WireGuard configuration.")

lines = [
    "[Interface]",
    "PrivateKey = " + interface["PrivateKey"],
    f"Address = {address}",
    "",
    "[Peer]",
    "PublicKey = " + peer["PublicKey"],
]
if "PresharedKey" in peer:
    lines.append("PresharedKey = " + peer["PresharedKey"])
lines += [
    f"AllowedIPs = {allowed}",
    "Endpoint = " + peer["Endpoint"],
    "PersistentKeepalive = 25",
    "",
]
secret = {
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {"name": "fern-exit"},
    "type": "Opaque",
    "stringData": {"address": str(address.ip), "wg0.conf": "\n".join(lines)},
}

# Only ciphertext may reach the working tree. Use the repo's Kubernetes SOPS rule.
result = subprocess.run(
    ["sops", "encrypt", "--filename-override", str(target), "--input-type", "json", "--output-type", "yaml"],
    input=json.dumps(secret).encode(),
    capture_output=True,
)
if result.returncode or not all(
    f"{key}: ENC[AES256_GCM,".encode() in result.stdout for key in secret["stringData"]
):
    sys.exit("SOPS encryption failed. The existing secret was left unchanged.")
target.write_bytes(result.stdout)
print(f"Fern proxy: http://[{address.ip}]:4750")
