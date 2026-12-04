#!/usr/bin/env bash
set -euo pipefail

# Give the release driver its native systemd, KVM and ZFS environment on the Ubuntu runner.
matrix_out="${1:?expected output path for the passed matrix}"
shift
repo=$(git rev-parse --show-toplevel)
revision=$(git -C "$YEET_KVM_YEET_SOURCE_DIR" rev-parse HEAD)
scratch=$(mktemp -d "${RUNNER_TEMP:?}/yeet-os-matrix.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
export MATRIX_EXCHANGE="$scratch/exchange" MATRIX_GO
MATRIX_GO=$(go env GOROOT)
mkdir -p "$MATRIX_EXCHANGE/harness"
git archive HEAD | tar -x -C "$MATRIX_EXCHANGE/harness"
# Keep Git metadata for the release driver's independent commit check.
git -C "$MATRIX_EXCHANGE" init -q yeet-os
git -C "$MATRIX_EXCHANGE/yeet-os" fetch -q --depth=1 "$YEET_KVM_YEET_SOURCE_DIR" "$revision"
git -C "$MATRIX_EXCHANGE/yeet-os" checkout -q --detach FETCH_HEAD
[[ "${GITHUB_ACTIONS:-}" = true && "${GITHUB_REPOSITORY:-}" = yeetrun/yeet-vm-images ]] || exit 1
printf '%s\n' "$GITHUB_ACTIONS" "$GITHUB_REPOSITORY" >"$MATRIX_EXCHANGE/context"
(umask 077; printf '%s' "${GH_TOKEN:?}" >"$MATRIX_EXCHANGE/token")
printf '%s\0' "$@" >"$MATRIX_EXCHANGE/args"

nix --extra-experimental-features 'nix-command flakes' build --impure \
  --file "$repo/nix/ci/kvm-host.nix" --argstr osSource "$YEET_KVM_YEET_SOURCE_DIR" \
  --argstr revision "$revision" --out-link "$scratch/vm"
export NIX_DISK_IMAGE="$scratch/host.qcow2" TMPDIR="$scratch/qemu" USE_TMPDIR=1
mkdir "$TMPDIR"
# Keep QEMU and its disk local to the job. The guest powers off after the matrix.
(cd "$scratch" && timeout 95m ./vm/bin/run-kvm-matrix-vm </dev/null)
install -m 0644 "$MATRIX_EXCHANGE/runtime-matrix.json" "$matrix_out"
