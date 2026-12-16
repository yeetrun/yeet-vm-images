# Exercise KVM without a network device or a writable guest disk.
# Older runner Nix versions cannot load the image flake's relative inputs.
# This check uses only the exact same pinned package set.
{ pkgs ? let
    pin = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes.nixpkgs.locked;
  in
  import
    (builtins.fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/${pin.rev}.tar.gz";
      sha256 = pin.narHash;
    })
    { system = "x86_64-linux"; }
}:
let
  initrd = pkgs.runCommand "runner-initrd" { nativeBuildInputs = [ pkgs.cpio ]; } ''
    mkdir bin dev proc sys
    cp ${pkgs.pkgsStatic.busybox}/bin/busybox bin/
    ln -s busybox bin/sh
    cat > init <<'EOF'
    #!/bin/sh
    /bin/busybox mount -t proc proc /proc
    echo "kvm-guest-$(/bin/busybox uname -m)"
    /bin/busybox poweroff -f
    EOF
    chmod +x init
    find . -print0 | sort -z | cpio --null --reproducible -o -H newc > "$out"
  '';
in
pkgs.writeShellScriptBin "runner-smoke" ''
  set -euo pipefail
  test -r /dev/kvm && test -w /dev/kvm
  log=$(mktemp)
  trap 'rm -f "$log"' EXIT
  timeout 90 ${pkgs.qemu_kvm}/bin/qemu-system-x86_64 \
    -nodefaults -no-user-config -machine q35,accel=kvm -cpu host -m 384 \
    -serial stdio -display none -no-reboot -kernel ${pkgs.linux}/bzImage \
    -initrd ${initrd} -append 'console=ttyS0 quiet panic=1' | tee "$log"
  grep -q '^kvm-guest-x86_64' "$log"
''
