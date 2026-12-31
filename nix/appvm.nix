# Declarative NixOS AppVM builder for Sculpt OS VirtualBox 7 (`vbox7`)
#
# Runs real upstream Linux desktop applications (such as Telegram Desktop,
# Firefox, Signal, LibreOffice, VS Code) inside a capability-isolated
# Sculpt OS `vbox7` VM with bidirectional clipboard, shared `/shared` folder,
# HDA/OSS audio, DHCP networking, and auto-login Openbox desktop.
{
  pkgs,
  nixpkgs,
  system ? "x86_64-linux",
}:

let
  inherit (pkgs) lib;
  makeDiskImage = import "${nixpkgs}/nixos/lib/make-disk-image.nix";

  mkVbox7Xml =
    {
      name,
      ramMB,
      vcpus,
      vramMB ? 64,
    }:
    pkgs.writeText "machine.vbox7" ''
      <?xml version="1.0"?>
      <VirtualBox xmlns="http://www.virtualbox.org/" version="1.19-linux">
        <Machine uuid="{8a4c15ef-929b-4c16-8c9a-c9aa32e3cc9b}" name="NixOS AppVM (${name})" OSType="Linux26_64" snapshotFolder="Snapshots">
          <MediaRegistry>
            <HardDisks>
              <HardDisk uuid="{e65876fd-b855-4a35-bbfe-115447c1b9ba}" location="machine.vdi" format="VDI" type="Normal"/>
            </HardDisks>
          </MediaRegistry>
          <Hardware>
            <CPU count="${toString vcpus}">
              <HardwareVirtExLargePages enabled="true"/>
              <PAE enabled="true"/>
              <LongMode enabled="true"/>
              <X2APIC enabled="true"/>
            </CPU>
            <Chipset type="ICH9"/>
            <Memory RAMSize="${toString ramMB}"/>
            <Firmware type="EFI"/>
            <HID Pointing="USBTablet"/>
            <Display controller="VBoxSVGA" VRAMSize="${toString vramMB}" monitorCount="1"/>
            <RemoteDisplay enabled="false"/>
            <Paravirt provider="KVM"/>
            <BIOS>
              <IOAPIC enabled="true"/>
              <SmbiosUuidLittleEndian enabled="true"/>
            </BIOS>
            <USB>
              <Controllers>
                <Controller name="OHCI" type="OHCI"/>
              </Controllers>
            </USB>
            <Network>
              <Adapter slot="0" enabled="true" MACAddress="080027B46610" cable="true" type="82540EM">
                <BridgedInterface name="eth0"/>
              </Adapter>
            </Network>
            <AudioAdapter controller="HDA" driver="OSS" enabled="true" enabledIn="true" enabledOut="true"/>
            <RTC localOrUTC="UTC"/>
            <SharedFolders>
              <SharedFolder name="shared" hostPath="/shared" writable="true" autoMount="true" autoMountPoint="/shared"/>
            </SharedFolders>
            <Clipboard mode="Bidirectional"/>
            <StorageControllers>
              <StorageController name="SATA" type="AHCI" PortCount="1" useHostIOCache="true" Bootable="true">
                <AttachedDevice type="HardDisk" hotpluggable="false" port="0" device="0">
                  <Image uuid="{e65876fd-b855-4a35-bbfe-115447c1b9ba}"/>
                </AttachedDevice>
              </StorageController>
            </StorageControllers>
          </Hardware>
        </Machine>
      </VirtualBox>
    '';

  mkAppVm =
    {
      name ? "telegram",
      ramMB ? 2048,
      vcpus ? 2,
      vramMB ? 64,
      additionalSpace ? "1024M",
      apps ? (p: [ p.telegram-desktop ]),
      autoStartCmd ? "Telegram",
      extraModules ? [ ],
    }:
    let
      nixos = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          (
            { config, pkgs, ... }:
            {
              system.stateVersion = "26.05";

              boot.loader.systemd-boot.enable = true;
              boot.loader.efi.canTouchEfiVariables = false;
              boot.growPartition = true;
              boot.initrd.availableKernelModules = [
                "ahci"
                "ata_piix"
                "ohci_pci"
                "ehci_pci"
                "xhci_pci"
                "sd_mod"
                "sr_mod"
              ];

              fileSystems."/" = {
                device = "/dev/disk/by-label/nixos";
                autoResize = true;
                fsType = "ext4";
              };
              fileSystems."/boot" = {
                device = "/dev/disk/by-label/ESP";
                fsType = "vfat";
              };

              networking = {
                hostName = "sculpt-appvm-${name}";
                useDHCP = true;
              };

              # VirtualBox 7 Guest Additions: dynamic display resize, mouse,
              # bidirectional clipboard, and auto-mounted `/shared` folder.
              virtualisation.virtualbox.guest.enable = true;

              services.xserver = {
                enable = true;
                windowManager.openbox.enable = true;
                displayManager.lightdm.enable = true;
                displayManager.sessionCommands = lib.optionalString (autoStartCmd != null && autoStartCmd != "") ''
                  ${autoStartCmd} &
                '';
              };

              services.displayManager = {
                defaultSession = "none+openbox";
                autoLogin = {
                  enable = true;
                  user = "sculpt";
                };
              };

              # PipeWire audio over VirtualBox HDA -> Sculpt OS bsd_audio/mixer
              services.pipewire = {
                enable = true;
                alsa.enable = true;
                pulse.enable = true;
              };

              fonts.packages = with pkgs; [
                dejavu_fonts
                noto-fonts
                noto-fonts-color-emoji
              ];

              users.users.sculpt = {
                isNormalUser = true;
                extraGroups = [
                  "wheel"
                  "audio"
                  "video"
                  "vboxsf"
                ];
                initialPassword = "sculpt";
              };
              security.sudo.wheelNeedsPassword = false;

              environment.systemPackages =
                (with pkgs; [
                  xdg-utils
                  xterm
                ])
                ++ apps pkgs;
            }
          )
        ]
        ++ extraModules;
      };

      vdiDisk = makeDiskImage {
        inherit lib pkgs;
        config = nixos.config;
        format = "vdi";
        partitionTableType = "efi";
        diskSize = "auto";
        inherit additionalSpace;
        name = "sculpt-appvm-${name}-vdi";
        baseName = "machine";
      };

      vboxXml = mkVbox7Xml {
        inherit
          name
          ramMB
          vcpus
          vramMB
          ;
      };

      readmeFile = pkgs.writeText "sculpt-appvm-${name}-README.md" ''
        # Sculpt OS VirtualBox 7 AppVM: ${name}

        Copy `machine.vdi` and `machine.vbox7` into the `vm` filesystem
        configured for Sculpt OS `vbox7` (e.g. `/vm/${name}/`), then deploy
        the `vbox7` package (or enable the `vbox7-telegram` SixOS service).

        - Memory: ${toString ramMB} MiB, vCPUs: ${toString vcpus}
        - Auto-start command: `${toString autoStartCmd}`
        - User: `sculpt` (auto-login, password `sculpt`)
        - Shared folder: `/shared` (bidirectional clipboard enabled)
      '';

      bundle = pkgs.runCommand "sculpt-appvm-${name}" { } ''
        mkdir -p "$out"
        ln -s "${vdiDisk}/machine.vdi" "$out/machine.vdi"
        cp "${vboxXml}" "$out/machine.vbox7"
        cp "${readmeFile}" "$out/README.md"
      '';
    in
    bundle
    // {
      inherit nixos vdiDisk vboxXml;
    };
in
{
  inherit mkAppVm mkVbox7Xml;
}
