{ osSource, revision }:
let
  os = builtins.getFlake ("git+file://" + osSource + "?rev=" + revision);
  host = os.inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      os.nixosModules.default
      ({ pkgs, ... }: {
        services.yeet-host.enable = true;
        system.stateVersion = "26.05";
        networking.hostName = "kvm-matrix";
        networking.hostId = "dc87a1bf";
        boot.supportedFilesystems = [ "zfs" ];
        boot.kernelModules = [ "kvm-intel" "kvm-amd" "vhost_vsock" ];
        users.groups.yeet-vm = { };
        users.users.yeet-vm = {
          isSystemUser = true;
          group = "yeet-vm";
          extraGroups = [ "kvm" ];
          home = "/nonexistent";
          shell = "/usr/sbin/nologin";
        };
        environment.systemPackages = with pkgs; [
          check-jsonschema
          gcc
          gh
          git
          jq
          python3
        ];
        virtualisation.vmVariant = {
          virtualisation = {
            graphics = false;
            cores = 3;
            memorySize = 4096;
            diskSize = 40960;
            emptyDiskImages = [{
              size = 32768;
              driveConfig.deviceExtraOpts.serial = "matrix-zfs";
            }];
            qemu.forceAccel = true;
            qemu.options = [ "-cpu host" ];
            sharedDirectories = {
              ci = { source = "$MATRIX_EXCHANGE"; target = "/mnt/ci"; };
              go = { source = "$MATRIX_GO"; target = "/mnt/go"; };
            };
          };
          systemd.services.kvm-matrix = {
            wantedBy = [ "multi-user.target" ];
            wants = [ "network-online.target" ];
            after = [ "network-online.target" "yeet-ns.service" ];
            unitConfig = {
              RequiresMountsFor = [ "/mnt/ci" "/mnt/go" ];
              SuccessAction = "poweroff";
              FailureAction = "poweroff";
            };
            serviceConfig = {
              Type = "oneshot";
              TimeoutStartSec = "90min";
              StandardOutput = "journal+console";
              StandardError = "journal+console";
            };
            script = ''
              set -euo pipefail
              export PATH="/mnt/go/bin:/run/wrappers/bin:/run/current-system/sw/bin:$PATH"
              export HOME=/root GOTOOLCHAIN=local CGO_ENABLED=0
              # Use the writable unit directory that the Yeet OS release registers with systemd.
              export GOFLAGS="-ldflags=-X=github.com/yeetrun/yeet/pkg/svc.SystemdUnitDirectory=/var/lib/yeet-systemd/etc/systemd/system"
              test -f /etc/yeet-os/managed
              test -c /dev/kvm
              install -d -o root -g root -m 0755 /var/lib/yeet-runtime-integration
              zpool create -m none matrix /dev/disk/by-id/virtio-matrix-zfs
              # Catch requires at least 12 GiB of usable ZFS capacity for a new VM.
              test "$(zfs get -Hp -o value available matrix)" -ge "$((12 * 1024 ** 3))"
              cd /mnt/ci/harness
              export YEET_KVM_YEET_SOURCE_DIR=/mnt/ci/yeet-os
              mapfile -t context < /mnt/ci/context
              export GITHUB_ACTIONS="''${context[0]}" GITHUB_REPOSITORY="''${context[1]}"
              export GH_TOKEN="$(cat /mnt/ci/token)"
              mapfile -d "" -t args < /mnt/ci/args
              scripts/test-firecracker-runtime-kvm.sh "''${args[@]}" --matrix-out /mnt/ci/runtime-matrix.json
            '';
          };
          # The released test driver launches isolated guests before Catch enrollment.
          systemd.services.matrix-iso-dns = {
            wantedBy = [ "multi-user.target" ];
            requires = [ "yeet-ns.service" ];
            after = [ "yeet-ns.service" ];
            before = [ "kvm-matrix.service" ];
            serviceConfig.ExecStart = "${pkgs.yeet}/bin/catch -data-dir /var/lib/yeet iso-dns";
          };
        };
      })
    ];
  };
in
host.config.system.build.vm
