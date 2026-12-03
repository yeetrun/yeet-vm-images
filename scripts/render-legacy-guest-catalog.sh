#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
# Released Catch clients require exactly these channel keys, even for Ubuntu.
jq '
  (.guest_bases[] | select(.guest_base_id == "guest-nixos-26.05-amd64-v3") |
    {guest_base_id,manifest_sha256}) as $previous |
  (if .channels["nixos-26.11-amd64"].stable == null then $previous else null end) as $legacy |
  {
  schema_version,
  guest_bases: [.guest_bases[] | select(.os == "ubuntu" or (.os == "nixos" and .os_version == "26.05"))],
  channels: {
    "nixos-26.05-amd64": {stable: $legacy, candidate: $legacy},
    "ubuntu-26.04-amd64": .channels["ubuntu-26.04-amd64"]
  }
}' "${1:-$repo_root/v2/guest-catalog.json}"
