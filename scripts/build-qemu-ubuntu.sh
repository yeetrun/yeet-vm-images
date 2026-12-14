#!/usr/bin/env bash
# Build on a Linux host with curl, GnuPG, jq and qemu-img. The published
# artifact is the unmodified, compressed Ubuntu cloud disk.
set -euo pipefail
out=${1:?usage: build-qemu-ubuntu.sh OUTPUT_DIR RELEASE_ID}
id=${2:?specify qemu-ubuntu-26.04-amd64-vN}
[[ "$id" =~ ^qemu-ubuntu-26\.04-amd64-v[1-9][0-9]*$ ]]
base="https://cloud-images.ubuntu.com/resolute/${UBUNTU_SERIAL:-current}"
name=resolute-server-cloudimg-amd64.img
key=D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81
mkdir -p "$out"
cd "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export GNUPGHOME="$work"
curl --retry 3 -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$key" -o "$work/key.asc"
gpg --batch --import "$work/key.asc"
for file in SHA256SUMS SHA256SUMS.gpg; do
    curl --retry 3 -fsSL "$base/$file" -o "$work/$file"
done
gpg --batch --status-fd 1 --verify "$work/SHA256SUMS.gpg" "$work/SHA256SUMS" >"$work/verification"
grep -F "VALIDSIG $key " "$work/verification"
digest=$(awk -v name="$name" '$2=="*"name || $2==name {print $1}' "$work/SHA256SUMS")
[[ "$digest" =~ ^[0-9a-f]{64}$ ]]
if [[ -n "${UBUNTU_DISK:-}" ]]; then
    cp "$UBUNTU_DISK" "$work/image"
else
    curl --retry 3 -fL "$base/$name" -o "$work/image"
fi
printf '%s  %s\n' "$digest" "$work/image" | sha256sum -c -
virtual=$(qemu-img info --output=json -f qcow2 "$work/image" | jq -er 'select(."backing-filename" == null and .snapshots == null) | ."virtual-size"')
qemu-img check -f qcow2 "$work/image"
mv "$work/image" disk.qcow2
jq -n --arg id "$id" --arg sha256 "$digest" --arg url "$base/$name" \
    --argjson bytes "$(stat -c %s disk.qcow2)" --argjson virtual "$virtual" \
    '{schema:1,id:$id,engine:"qemu",architecture:"amd64",firmware:"uefi",metadata:"nocloud",format:"qcow2",sha256:$sha256,bytes:$bytes,virtual_bytes:$virtual,source:$url}' >disk-manifest.json
sha256sum disk.qcow2 disk-manifest.json >SHA256SUMS
