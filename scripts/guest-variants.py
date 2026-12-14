#!/usr/bin/env python3
"""Resolve the reviewed disk and current guest selectors into release metadata."""

import hashlib
import json
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1]
channel = sys.argv[1]
if channel not in ("candidate", "stable"):
    raise ValueError("expected candidate or stable")
disk = Path(sys.argv[2]).read_bytes()
manifest = json.loads(disk)
required = dict(schema=1, engine="qemu", architecture="amd64", firmware="uefi",
                metadata="nocloud", format="qcow2")
if any(manifest.get(k) != v for k, v in required.items()):
    raise ValueError("incompatible disk profile")
if not re.fullmatch(r"qemu-ubuntu-26\.04-amd64-v[1-9][0-9]*", manifest["id"]):
    raise ValueError("invalid disk identity")
if not re.fullmatch("[0-9a-f]{64}", manifest["sha256"]):
    raise ValueError("invalid disk digest")
for field in ("bytes", "virtual_bytes"):
    if not 0 < manifest[field] <= 256 << 30:
        raise ValueError("invalid disk size")
guests = json.loads((root / "v2/guest-catalog.json").read_text())
families = {}
for entry in json.loads((root / "v2/catalog.json").read_text())["images"]:
    name = entry["payload"].removeprefix("vm://")
    key = name.replace("/", "-") + "-amd64"
    lock = guests["channels"][key][channel]
    variants = {"amd64/firecracker": {"id": lock["guest_base_id"], "manifest_sha256": lock["manifest_sha256"]}}
    if name == "ubuntu/26.04":
        variants["amd64/qemu"] = {"id": manifest["id"], "manifest_sha256": hashlib.sha256(disk).hexdigest()}
    families[name] = {"default": "firecracker", "variants": variants}
print(json.dumps({"schema": 3, "families": families}, indent=2))
