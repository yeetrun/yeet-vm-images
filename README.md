# Yeet VM Images

This repository builds and publishes the official VM image bundles for Yeet.
The Yeet runtime is maintained in
[yeetrun/yeet-os](https://github.com/yeetrun/yeet-os/tree/main/yeet), and the public site is
[yeetrun.com](https://yeetrun.com).

The runtime repository owns the CLI, catch, service lifecycle, and the guest
binaries `yeet-init` and `yeet-agent`. This repository owns the bootable VM
payloads that catch resolves, downloads, verifies, and starts with
Firecracker or QEMU/KVM.

## Check a KVM builder

Run the manual **KVM runner smoke test** on main before and after a host
migration. It starts a small Linux guest using hardware acceleration and
checks the serial boot marker. The test requires a writable KVM device,
Nix and the existing integration runner label. It has no publication step.
On an x86-64 Linux builder, run the same check with
`nix build .#runner-smoke && ./result/bin/runner-smoke`.

## Managed guest releases

[The v3 catalog](v3/catalog.json) maps a guest family to immutable artifacts
by architecture and engine. The default for both families is Firecracker.
Ubuntu also ships as a QEMU whole disk. Only the OS supplies host executables.
Existing v2 guest and kernel records remain available independently.

For an Ubuntu disk release, run these commands in a clean Linux build
environment with curl, GnuPG, jq, qemu-img and Python 3. Choose a fresh
release ID and set UBUNTU_SERIAL to the upstream image serial for a rebuild.

```sh
scripts/build-qemu-ubuntu.sh /tmp/ubuntu "$release_id"
scripts/guest-variants.py candidate /tmp/ubuntu/disk-manifest.json > v3/candidate.json
```

Review the guest selections and disk digest. Verify a provision, SSH,
root growth and a second boot in the Yeet OS managed VM test. Publish
disk.qcow2, disk-manifest.json and SHA256SUMS under that immutable release ID.
Compare all three published digests with the tested files before promotion.
Keep instance-specific identity and NoCloud media off the release.

```sh
scripts/guest-variants.py stable /tmp/ubuntu/disk-manifest.json > v3/catalog.json
```

Review and commit the result. Changing a Firecracker guest channel also
requires regenerating the corresponding v3 catalog. Guest kernel updates
remain independent of both guest variants.

## Official payload families

- `vm://ubuntu/26.04`
- `vm://nixos/26.11`

Existing immutable monolithic bundles include:

- `manifest.json`
- `vmlinux`
- `rootfs.ext4.zst`
- `firecracker`
- `jailer`
- `kernel.config`
- `checksums.txt`

[The current image catalog](v2/catalog.json) lists the supported families.
Catch in Yeet OS v0.12.15 and later provisions `vm://nixos/26.11` from the
stable guest base in [the guest catalog](v2/guest-catalog.json).

NixOS 26.05 is retired from new provisioning. Its immutable releases and
historical guest records remain available for existing VMs. The unversioned
catalogs continue to serve Ubuntu 26.04 to older Catch releases.

## How Yeet Uses These Images

A Catch release with support for the v2 catalog resolves the guest root
filesystem through its guest channel and selects a boot kernel and matching
Firecracker and jailer from the kernel and runtime catalogs. It verifies the
downloaded artifacts before launching the guest. Ubuntu also has a legacy
bundle manifest at
`https://github.com/yeetrun/yeet-vm-images/releases/download/ubuntu-26.04-amd64-latest/manifest.json`.

Inside the guest:

- `yeet-init` runs before systemd and handles yeet-specific readiness.
- `yeet-agent` exposes live network state and handles graceful shutdown over Firecracker vsock.
- `/etc/yeet-vm` carries yeet-owned metadata such as hostname, SSH keys,
  and network snippets.
- Ubuntu and NixOS keep their normal package manager and rebuild behavior.

The image build uses guest binaries from `yeetrun/yeet`; workflows pin that
source with `yeet_ref`.

## Image Policy

These images are tuned for fast microVM startup while keeping Ubuntu and NixOS
distribution behavior intact.

For performance and size:

- yeet kernels boot directly under Firecracker without an initrd;
- Ubuntu images remove distro kernel, module, bootloader, initramfs, snap, and
  unused server-image packages;
- boot-time services that do not help a yeet VM reach readiness are removed or
  masked;
- rootfs images are compressed as `rootfs.ext4.zst`.

For compatibility:

- Ubuntu package-owned paths stay intact, including `/usr/sbin`;
- Ubuntu package upgrades should not reinstall a distro kernel path that the VM
  will not boot;
- NixOS images ship a normal flake-first `/etc/nixos` that users can inspect
  and rebuild with `nixos-rebuild`;
- yeet-owned metadata stays data-only under `/etc/yeet-vm`.

For guest functionality:

- `yeet-agent` is enabled so catch can query guest network state and request graceful shutdown;
- `/dev/net/tun`, forwarding, nftables, iptables, and rsync support are present
  for common router, tunnel, and file-copy workflows.

## Terminal Terminfo

Some terminals publish TERM values that base distribution images may not know
yet. Ghostty uses `xterm-ghostty`; official images embed the matching terminfo
entry for convenience from `assets/xterm-ghostty.terminfo`.

## Yeet Kernel

The images boot a yeet-managed Linux kernel instead of the distribution kernel.
It is built for Firecracker direct kernel boot, so the VM does not need an
initrd. The config starts from Firecracker's microVM kernel baseline and adds
the features yeet images need for guest networking, router-style workloads,
file sync, and in-guest Nix builds. Legacy i8042 and AT keyboard drivers are
disabled because Firecracker guests do not expose that hardware and probing it
only delays boot.

Each upstream kernel version is published once as a canonical kernel release,
for example `kernel-linux-<version>-yeet-v<N>`. A canonical kernel release
contains:

- `vmlinux`
- `kernel.config`
- `kernel-manifest.json`
- `kernel-checksums.txt`

New component guest bases do not copy these assets. They carry a data-only
kernel selector in the root filesystem; Catch treats that request as untrusted
and resolves the exact kernel ID and manifest digest through its verified
kernel catalog. Existing monolithic bundles remain self-contained.

The `Sync latest stable Linux kernel component` workflow runs daily and can be
manually dispatched. It checks kernel.org stable metadata, publishes only the
canonical kernel and matching Debian/Nix selector packages, verifies the
published bytes, and opens a reviewed `kernel-catalog.json` stable-promotion
PR. A kernel release never rebuilds or moves a guest-base release.

Image versions use hybrid tags such as
`ubuntu-26.04-amd64-kernel-<kernel>-v<N>`. The kernel segment records the
kernel line; the final `v<N>` is the per-family image revision.

The package workflow publishes the same canonical kernel release through
distro-native package metadata:

- Ubuntu apt repository:
  `https://yeetrun.github.io/yeet-vm-images/apt`
- NixOS flake metadata under `kernel-packages/metadata.nix`

Ubuntu guest bases include the yeet apt source and install `yeet-vm-kernel` by
default. NixOS images include and enable the yeet kernel package flake by
default. Selector schema 2 binds the immutable kernel release ID and manifest
digest while retaining the guest paths and payload hashes.

## Image Families

### Ubuntu 26.04

The Ubuntu guest base starts from the official Ubuntu 26.04 cloud image and
applies the yeet fast profile. It uses `yeet-init` before systemd, enables
`yeet-agent`, installs a data-only kernel selector, and contains no host
Firecracker, jailer, `vmlinux`, kernel config, or initrd artifact.

The fast profile keeps Ubuntu package behavior intact while removing packages
and services that do not contribute to yeet VM startup. It also installs the
yeet kernel apt source by default, keeps networking and firewall userspace
available, preserves common host-tool-compatible ext4 features, and masks snapd
because the fast image intentionally does not support snaps.

### NixOS 26.11

The NixOS guest base is built from a flake-pinned `nixpkgs` input using NixOS
modules. It uses the same `yeet-init` and `yeet-agent` guest integration as
Ubuntu and ships a data-only selector for an exact catalog kernel. The guest
release itself contains only the root filesystem, guest manifest, provenance,
and checksums; host Firecracker, jailer, and boot-kernel assets are published
and selected independently.

The shipped `/etc/nixos` remains a normal NixOS configuration:
`flake.nix`, `flake.lock`, `system.nix`, and `yeet/vm.nix` are present in the
guest, and users can rebuild with `nixos-rebuild switch --flake .#yeet-vm`.
The yeet module handles VM metadata, SSH key lookup, network snippet import,
rootfs growth, guest readiness, and the default yeet kernel package source.

## Publishing

Publishing is workflow-driven:

- `build-kernel.yml` builds and publishes canonical kernel assets.
- `publish-kernel-packages.yml` publishes the apt and Nix package sources.
- `build-ubuntu-26.04.yml` manually publishes immutable Ubuntu guest bases and
  opens candidate-only catalog PRs.
- `build-nixos-26.11.yml` manually publishes immutable NixOS guest bases and
  opens candidate-only catalog PRs.
- `sync-latest-stable-kernel.yml` checks for newer stable kernels and opens
  reviewed kernel catalog promotions without rebuilding guest bases.

The component compatibility and promotion sequence is defined in the
[component release runbook](docs/component-release-runbook.md). Component
candidates are not promoted until a Catch revision with dual-read provisioning
and measured monolithic adoption has passed the live compatibility gate.

The Ubuntu and NixOS guest-base workflows check out `yeetrun/yeet` at
`yeet_ref`, verify an exact stable kernel selector package, build and
re-download a rootfs-only release, then open a candidate catalog PR. NixOS also
requires a full `yeet_vm_images_ref` so the shipped flake lock names the exact
kernel-package metadata commit. Component tags use
`guest-<os>-<version>-amd64-v<N>`. Stable movement is a separate reviewed
change after Catch provisioning validation; neither workflow edits legacy
image aliases.

### Firecracker Runtime Candidates

The `build-firecracker-runtime.yml` workflow runs daily and can be started
manually. It discovers the newest official stable Firecracker release and enters
its protected publishing job only when that upstream version has no verified
immutable candidate release. Discovery and publication intentionally live in
the same workflow so the write-bearing job receives its environment-scoped App
credential directly. All remote runtime tag refs allocate packaging revisions,
so a preserved tag or draft consumes its `vN` and the next attempt uses `vN+1`.
The serialized job independently re-resolves the discovered exact ID before
building.

Both scheduled discovery and manual version selection require a reviewed record
in `security/firecracker-runtime-policy.json` before requesting publication.

The v1.18.0 record was reviewed on 2026-11-21 against the official
[release](https://github.com/firecracker-microvm/firecracker/releases/tag/v1.18.0),
[support policy](https://github.com/firecracker-microvm/firecracker/blob/2b0f61369c7df57e4654dd092b373edb8ca66984/docs/RELEASE_POLICY.md#release-status),
and the tagged commit's
[release build](https://github.com/firecracker-microvm/firecracker/blob/eaf83bb718a559d324613d566eaf776b31a62340/tools/release.sh),
[seccomp build](https://github.com/firecracker-microvm/firecracker/blob/eaf83bb718a559d324613d566eaf776b31a62340/src/firecracker/build.rs),
and [default filter selection](https://github.com/firecracker-microvm/firecracker/blob/eaf83bb718a559d324613d566eaf776b31a62340/src/firecracker/src/seccomp.rs).
Its annotated upstream tag is unsigned. The first candidate requires a manual
run with `upstream_version=v1.18.0` and `allow_unsigned_tag=true` through the
`firecracker-runtime-overrides` environment. Once published, scheduled runs
verify the existing candidate and report a no-op.

The v1.17.0 record was reviewed on 2026-10-03 against the official
[release](https://github.com/firecracker-microvm/firecracker/releases/tag/v1.17.0),
[support policy](https://github.com/firecracker-microvm/firecracker/blob/main/docs/RELEASE_POLICY.md),
and the release commit's
[seccomp build](https://github.com/firecracker-microvm/firecracker/blob/95f868c8e345b1cc8faccd1a3c910b4989dc3f58/src/firecracker/build.rs)
and [default filter selection](https://github.com/firecracker-microvm/firecracker/blob/95f868c8e345b1cc8faccd1a3c910b4989dc3f58/src/firecracker/src/seccomp.rs).
Its annotated upstream tag is unsigned. Publishing its first candidate requires
a manual run with `upstream_version=v1.17.0` and `allow_unsigned_tag=true`,
including the protected `firecracker-runtime-overrides` approval. Scheduled runs
do not grant this override; after publication they verify the existing candidate
and report a no-op.

Discovery and the build use the read-only workflow token for GitHub release
metadata. The build fetches the official archive and checksum URLs without
credentials.

Runtime ingestion accepts POSIX ustar and the GNU ustar format used by v1.17.0.
GNU members must be regular files with short inline names and empty extension
fields. GNU long-name and sparse metadata remain unsupported; all members still
pass the same path, mode, size, duplicate, and checksum validation. Only the
runtime pair and its `SHA256SUMS` file are copied from the upstream archive.

Before reporting a no-op, `verify-published-firecracker-runtime.sh` verifies the
published release identity and immutable state, its exact four asset records and
downloaded bytes, the runtime manifest schema and cross-field contract, and the
tag target against manifest provenance. A malformed or mutable matching release
is a failed discovery, not a no-op. A new candidate contains exactly
`firecracker`, `jailer`, `runtime-manifest.json`, and `runtime-checksums.txt`.
Publication emits GitHub's native `release: published` event for the Task 5
integration workflow; it does not send a second dispatch API request. The
workflow does not edit `runtime-catalog.json`.

Runtime publication and validation use protected GitHub Environments:

- `firecracker-runtime-publish` protects every candidate publication and holds
  the environment-scoped `YEET_RUNTIME_GITHUB_APP_CLIENT_ID` variable and
  `YEET_RUNTIME_GITHUB_APP_PRIVATE_KEY` secret.
- `firecracker-runtime-overrides` adds a separate approval when an unsigned tag
  or signer rotation is explicitly requested. The normal
  `firecracker-runtime-publish` protection still applies afterward.
- `firecracker-runtime-integration-publish` holds the same repository-scoped
  App credential only for publishing passed integration evidence.
- `firecracker-runtime-canary` protects the ordinary 24-hour canary;
  `firecracker-runtime-emergency` separately approves a shortened soak and
  requires an attested approver and reason.
- `firecracker-runtime-canary-publish` holds the App credential only for the
  immutable canary-evidence release, while `firecracker-runtime-promotion`
  protects catalog promotion and revocation pull requests.

The GitHub App must be installed only on `yeetrun/yeet-vm-images` and grant the
repository permissions `Administration: read` and `Contents: write`. The
workflow mints a repository-scoped installation token with those same explicit
permissions and exposes it only to the publication step. There is no
personal-token or default `GITHUB_TOKEN` publication fallback. If App
configuration, protected environments, or reviewed signer material is missing,
the workflow fails before creating a runtime tag or release.
Before publication, repository immutable releases must be enabled; the publisher
checks that setting before it creates the immutable runtime tag.
The App credentials and scheduled publication remain disabled until the Task 5
integration workflow is present on `main` with both its native release consumer
and manual recovery entrypoint.

The fixed `firecracker-runtime-publish` concurrency group serializes automated
tag/release writes and never cancels an in-progress transaction. The trusted
repository boundary includes repository administrators because they can change
workflow and Environment configuration; this automation does not claim to
serialize independent administrator actions.

Runtime integration is tracked separately from candidate publication. The
`test-firecracker-runtime-kvm.yml` workflow accepts only an exact runtime ID and
manifest digest, exact immutable Ubuntu/NixOS guest-base and current/previous
kernel release IDs, and a full commit from `yeetrun/yeet-os`. Manual runs default
to the commit for v0.12.15. The Ubuntu KVM runner boots a disposable Yeet OS
host from the same checkout, with nested KVM and a private ZFS pool. Inside
that host the runner builds Catch from the release's `yeet/`
Go module and runs its `yeet/scripts/test-firecracker-runtime-integration.sh`
driver. Automatic runs on runtime publication remain disabled in
`runtime-integration.json` until all release-event inputs are pinned.

A passed run publishes exactly `runtime-attestation.json` and
`runtime-attestation.sha256` in a new immutable
`<runtime-id>-integration-<run-id>` release. The attestation binds the runtime
digest, harness commit, tested Yeet commit, four immutable guest/kernel IDs, and
the passed evidence dimensions. The harness verifies the component releases,
assembles a disposable hash-bound compatibility bundle for the existing Yeet
integration driver, and never publishes that bundle. Publication uses the protected
`firecracker-runtime-integration-publish` Environment and a repository-scoped
App token only for the immutable release transaction. A partial tag or draft is
preserved; recovery starts a new workflow run and therefore uses a new run ID.

Candidate listing is also deliberate. `promote-firecracker-runtime.yml`
re-verifies the immutable runtime and integration evidence, changes only
`runtime-catalog.json`, and opens `promote/<runtime-id>/candidate` as a reviewed
pull request. Stable promotion requires that same exact candidate plus an
immutable passed canary attestation and opens `promote/<runtime-id>/stable`.
The canary runs five complete KVM matrices, recording at least 25 boots, 10
natural reboots, five disk restore cycles, both kernels, both guests, raw and
ZFS storage, custom roots, jailer privilege drop, runtime trial/fallback/
rollback, Catch restart, and recovery. Its default soak is 24 hours; a shorter
run must pass the separate emergency Environment and records the approver and
reason in the closed attestation contract.

`revoke-firecracker-runtime.yml` creates a reviewed catalog-only PR that clears
the runtime from active channels, retains the immutable entry, marks it
revoked, and appends one digest-qualified reason and timestamp. A revoked
runtime ID cannot be promoted again. Promotion and revocation never push to
`main`, force-push, auto-merge, delete releases, or rewrite immutable evidence.

Detailed workflow inputs live in `.github/workflows/`. The README describes
the release model; the workflow files are the source of truth for dispatch
parameters.

Verification covers checksums, required kernel config values, embedded guest
tools, manifest metadata, package-source defaults, terminfo integration, and
image-family-specific rootfs policy.
