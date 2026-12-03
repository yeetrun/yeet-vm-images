#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
# Released Catch clients require exactly these channel keys, even for Ubuntu.
jq '
  {
  schema_version,
  guest_bases: [.guest_bases[] | select(.os == "ubuntu" or (.os == "nixos" and .os_version == "26.05"))],
  channels: {
    "nixos-26.05-amd64": {stable: null, candidate: null},
    "ubuntu-26.04-amd64": .channels["ubuntu-26.04-amd64"]
  }
}' "${1:-$repo_root/v2/guest-catalog.json}"
