#!/usr/bin/env bash
set -euo pipefail

script_source="${BASH_SOURCE[0]}"
script_dir="${script_source%/*}"
if [ "$script_dir" = "$script_source" ]; then
	script_dir="."
fi
repo_root="$(cd "$script_dir/.." && pwd)"
catalog="$repo_root/v2/catalog.json"
manifest_version_pattern='(v[0-9]+|kernel-[0-9]+[.][0-9]+([.][0-9]+)?-v[0-9]+)'

require() {
	if ! command -v "$1" >/dev/null 2>&1; then
		echo "missing required command: $1" >&2
		exit 1
	fi
}

for cmd in curl jq; do
	require "$cmd"
done

"$repo_root/scripts/verify-runtime-catalog.sh" "$repo_root/runtime-catalog.json"

jq -e '
  def supported_capabilities: ["guest_agent", "guest_init", "rsync"];
  def payload_version_prefix:
    (.payload | sub("^vm://"; "") | gsub("/"; "-")) + "-" + .architecture + "-";
  .schema_version == 2 and
  (.images | type == "array") and
  (.images | length > 0) and
  all(.images[]; (
    (.payload | type == "string" and startswith("vm://")) and
    (.name | type == "string" and length > 0) and
    (.architecture == "amd64") and
    (if .payload == "vm://nixos/26.11" then (has("manifest_url") | not) else
      (.manifest_url | type == "string" and startswith("https://github.com/yeetrun/yeet-vm-images/releases/download/")) end) and
    (.version_prefix | type == "string" and test("^[a-z0-9]+-[0-9]+[.][0-9]+-amd64-$")) and
    (.version_prefix == payload_version_prefix) and
    (.default_user | type == "string" and test("^[A-Za-z_][A-Za-z0-9_-]*$")) and
    (.metadata_driver == "ubuntu" or .metadata_driver == "nixos") and
    (.capabilities | type == "array" and sort == supported_capabilities)
  ))
' "$catalog" >/dev/null

duplicates="$(
	jq -r '.images[].payload' "$catalog" | sort | uniq -d
)"
if [ -n "$duplicates" ]; then
	echo "duplicate catalog payload(s): $duplicates" >&2
	exit 1
fi

jq -e '[.images[].payload] | sort == ["vm://nixos/26.11", "vm://ubuntu/26.04"]' "$catalog" >/dev/null || {
	echo "unexpected supported image families" >&2
	exit 1
}

default_count="$(jq '[.images[] | select(.default == true)] | length' "$catalog")"
if [ "$default_count" -gt 1 ]; then
	echo "at most one catalog image may be marked default" >&2
	exit 1
fi

tmp_dir="$(mktemp -d)"
cleanup() {
	rm -rf "$tmp_dir"
}
trap cleanup EXIT

jq -c '.images[] | select(has("manifest_url"))' "$catalog" | while IFS= read -r image; do
	payload="$(jq -r '.payload' <<<"$image")"
	manifest_url="$(jq -r '.manifest_url' <<<"$image")"
	version_prefix="$(jq -r '.version_prefix' <<<"$image")"
	manifest="$tmp_dir/$(tr '/:' '__' <<<"$payload").json"
	curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 60 "$manifest_url" -o "$manifest"
	version="$(jq -r '.version // empty' "$manifest")"
	version_prefix_regex="${version_prefix//./\\.}"
	if ! jq -e --arg version_re "^${version_prefix_regex}${manifest_version_pattern}$" '
	  (.version | type == "string") and
	  (.version | test($version_re))
	' "$manifest" >/dev/null; then
		echo "$payload manifest version $version does not match prefix $version_prefix" >&2
		exit 1
	fi
	jq -e '
	  def hybrid_kernel_from_version:
	    ((.version | capture("-kernel-(?<kernel>[0-9]+[.][0-9]+([.][0-9]+)?)-v[0-9]+$").kernel) // "");
	  def expected_kernel_source_url:
	    (hybrid_kernel_from_version) as $kernel |
	    ($kernel | split(".")[0]) as $major |
	    "https://cdn.kernel.org/pub/linux/kernel/v\($major).x/linux-\($kernel).tar.xz";
	  (.guest_init == "/usr/local/lib/yeet-vm/yeet-init") and
	  (.guest_agent == "/usr/local/lib/yeet-vm/yeet-agent") and
	  (.guest_agent_sha256 | test("^[0-9a-f]{64}$")) and
	  ((has("upstream_kernel_version") | not) or (
	    (.upstream_kernel_version | type == "string" and test("^[0-9]+[.][0-9]+([.][0-9]+)?$")) and
	    ((hybrid_kernel_from_version == "") or (.upstream_kernel_version == hybrid_kernel_from_version))
	  )) and
	  ((has("kernel_source_url") | not) or (
	    (.kernel_source_url | type == "string" and test("^https://cdn[.]kernel[.]org/pub/linux/kernel/v[0-9]+[.]x/linux-[0-9]+[.][0-9]+([.][0-9]+)?[.]tar[.]xz$")) and
	    ((hybrid_kernel_from_version == "") or (.kernel_source_url == expected_kernel_source_url))
	  )) and
	  ((has("kernel_source_sha256") | not) or (.kernel_source_sha256 | type == "string" and test("^[0-9a-f]{64}$"))) and
	  (.checksums | type == "object")
	' "$manifest" >/dev/null
done
