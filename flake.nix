{
  description = "Compile Sculpt OS (Genode OS Framework) from source and port packages with Nix";

  inputs = {
    nixpkgs.url = "https://nixos.org/channels/nixpkgs-unstable/nixexprs.tar.zst";

    genode = {
      url = "git+https://codeberg.org/genodelabs/genode.git?ref=refs/tags/sculpt-26.10.1&shallow=1";
      flake = false;
    };

    goa = {
      url = "git+https://codeberg.org/genodelabs/goa.git?shallow=1";
      flake = false;
    };

    infuse = {
      url = "https://codeberg.org/api/v1/repos/amjoseph/infuse.nix/archive/fb79a7663a229c41400256359882261fc23f001a.tar.gz";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      genode,
      goa,
      infuse,
    }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
      hostTools = import ./nix/host-tools.nix { inherit pkgs; };

      genode-toolchain-x86 = import ./nix/genode-toolchain.nix {
        inherit pkgs;
        genodeSrc = genode;
        platform = "x86";
      };

      genode-qt6-tools = import ./nix/genode-qt6-tools.nix {
        inherit pkgs;
      };

      tdlib-genode = import ./nix/tdlib-genode.nix {
        inherit pkgs;
        genodeToolchain = genode-toolchain-x86;
        sculptDepot = sculpt-desktop-depot;
      };

      sculpt-telegram = import ./nix/sculpt-telegram.nix {
        inherit pkgs;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeQt6Tools = genode-qt6-tools;
        sculptDepot = sculpt-desktop-depot;
        tdlibGenode = tdlib-genode;
      };

      appvmLib = import ./nix/appvm.nix {
        inherit pkgs nixpkgs system;
      };

      appvm-telegram = appvmLib.mkAppVm {
        name = "telegram";
        apps = p: [ p.telegram-desktop ];
        autoStartCmd = "Telegram";
      };

      genode-contrib = import ./nix/genode-contrib.nix {
        inherit pkgs;
        genodeSrc = genode;
      };

      sculpt-depot = import ./nix/sculpt-depot.nix {
        inherit pkgs;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
      };

      desktopPkgNames = [
        "themed_wm"
        "window_layouter"
        "themed_decorator"
        "wm"
        "sticks_blue_backdrop"
        "system_shell"
        "recall_fs"
        "font"
        "black_hole"
        "clipboard"
        "dynamic_rom"
        "cpu_load_display"
        "screenshot_trigger"
        "touch_keyboard"
        "file_vault"
        "bsd_audio"
        "record_play_mixer"
        "acpica"
        "system_clock-pc"
        "pc_i2c_hid"
        "wireguard"
        "nic_router-nat"
        "nano3d"
        "pdf_view"
        "top"
        "mesa_gpu-cpu"
        "mesa_gpu-intel"
        "mesa_gears"
        "qt6_textedit"
        "vbox7"
      ];

      sculpt-desktop-depot = import ./nix/sculpt-depot.nix {
        inherit pkgs;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
        genodeQt6Tools = genode-qt6-tools;
        pnameSuffix = "-desktop";
        extraArchives = map (p: "genodelabs/pkg/x86_64/${p}") desktopPkgNames;
      };

      sculpt-image = import ./nix/sculpt-image.nix {
        inherit pkgs;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
        sculptDepot = sculpt-depot;
      };

      goaLib = import ./nix/goa.nix {
        inherit pkgs;
        goaSrc = goa;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        sculptDepot = "${sculpt-desktop-depot}/depot";
      };

      sculptModules = import ./nix/modules/default.nix {
        inherit pkgs goaLib;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
        sculptDepot = sculpt-depot;
      };

      sixosLib = import ./nix/sixos.nix {
        inherit pkgs goaLib;
        infuseSrc = infuse;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
        sculptDepot = sculpt-desktop-depot;
        extraScope = {
          helloGoa = hello-goa;
          sculptTelegram = sculpt-telegram;
        };
      };

      sculpt-rebuild = pkgs.writeShellApplication {
        name = "sculpt-rebuild";
        runtimeInputs = with pkgs; [
          coreutils
          findutils
          jq
          nix
          qemu
        ];
        text = builtins.readFile ./scripts/sculpt-rebuild.sh;
      };

      hello-goa = goaLib.buildGoaPackage {
        pname = "hello-goa";
        version = "0.1.0";
        src = ./examples/hello-goa;
        meta.description = "Minimal Goa example package built from source for Sculpt OS 26.10";
      };

      sculpt-qemu = pkgs.writeShellApplication {
        name = "sculpt-qemu";
        runtimeInputs = [ pkgs.qemu ];
        text = ''
          set -euo pipefail
          IMG="${sculpt-image}/sculpt.img"
          TMP_IMG="$(mktemp --suffix=-sculpt.img)"
          trap 'rm -f "$TMP_IMG"' EXIT
          cp "$IMG" "$TMP_IMG"
          chmod u+w "$TMP_IMG"

          KVM_ARGS=()
          if [ -w /dev/kvm ]; then
            KVM_ARGS=(-enable-kvm -cpu host)
          else
            KVM_ARGS=(-cpu max)
          fi

          exec qemu-system-x86_64 \
            "''${KVM_ARGS[@]}" \
            -m 2048 \
            -smp 2 \
            -drive format=raw,file="$TMP_IMG" \
            -netdev user,id=net0 \
            -device e1000,netdev=net0 \
            -serial stdio \
            "$@"
        '';
      };

      sculptConfigurations = {
        default = sculptModules.sculptSystem {
          modules = [ ./examples/sculpt-config/configuration.nix ];
        };
        desktop = sculptModules.sculptSystem {
          specialArgs = {
            sculptDesktopDepot = sculpt-desktop-depot;
            helloGoa = hello-goa;
            sculptTelegram = sculpt-telegram;
          };
          modules = [ ./examples/sculpt-config/desktop.nix ];
        };
      };

      sculptTargets = {
        desktop = sixosLib.mkTarget {
          infusions = [ (import ./examples/sculpt-config/sixos-desktop.nix) ];
        };
      };

      sculpt-desktop = sculptConfigurations.desktop.config.system.build.image;

      sculpt-desktop-qemu = pkgs.writeShellApplication {
        name = "sculpt-desktop-qemu";
        runtimeInputs = [ pkgs.qemu ];
        text = ''
          set -euo pipefail
          IMG="${sculpt-desktop}/sculpt.img"
          TMP_IMG="$(mktemp --suffix=-sculpt-desktop.img)"
          trap 'rm -f "$TMP_IMG"' EXIT
          cp "$IMG" "$TMP_IMG"
          chmod u+w "$TMP_IMG"

          KVM_ARGS=()
          if [ -w /dev/kvm ]; then
            KVM_ARGS=(-enable-kvm -cpu host)
          else
            KVM_ARGS=(-cpu max)
          fi

          exec qemu-system-x86_64 \
            "''${KVM_ARGS[@]}" \
            -m 4096 \
            -smp 4 \
            -drive format=raw,file="$TMP_IMG" \
            -netdev user,id=net0 \
            -device e1000,netdev=net0 \
            -device usb-ehci \
            -device usb-tablet \
            -audio pa,model=intel-hda \
            -serial stdio \
            "$@"
        '';
      };

      gen-ports-lock = pkgs.writeShellApplication {
        name = "gen-ports-lock";
        runtimeInputs = with pkgs; [
          python3
          gnumake
          git
          nix
        ];
        text = ''
          exec python3 "${./scripts/gen-ports-lock.py}" \
            --genode-dir "${genode}" \
            --output "nix/ports-lock.nix" \
            "$@"
        '';
      };
    in
    {
      lib.${system} = {
        inherit (goaLib) buildGoaPackage;
        inherit (sculptModules) sculptSystem hid;
        inherit (sixosLib) infuse loadServicesDir resolveServiceGraph;
        inherit (appvmLib) mkAppVm;
        mkSculptTarget = sixosLib.mkTarget;
      };

      formatter.${system} = pkgs.nixfmt;

      inherit sculptConfigurations sculptTargets;

      packages.${system} = {
        inherit
          genode-toolchain-x86
          genode-qt6-tools
          genode-contrib
          sculpt-depot
          sculpt-desktop-depot
          sculpt-image
          sculpt-desktop
          sculpt-rebuild
          hello-goa
          tdlib-genode
          sculpt-telegram
          appvm-telegram
          ;
        goa = goaLib.goa;
        default = sculpt-desktop;
      };

      apps.${system} = {
        sculpt-rebuild = {
          type = "app";
          program = "${sculpt-rebuild}/bin/sculpt-rebuild";
        };
        sculpt-qemu = {
          type = "app";
          program = "${sculpt-qemu}/bin/sculpt-qemu";
        };
        sculpt-desktop-qemu = {
          type = "app";
          program = "${sculpt-desktop-qemu}/bin/sculpt-desktop-qemu";
        };
        gen-ports-lock = {
          type = "app";
          program = "${gen-ports-lock}/bin/gen-ports-lock";
        };
      };

      devShells.${system}.default = pkgs.mkShell {
        name = "nix-sculpt-dev";
        packages =
          hostTools.sculptBuildInputs
          ++ hostTools.devShellExtras
          ++ [
            genode-toolchain-x86
            goaLib.goa
          ];

        GENODE_SRC = "${genode}";
        GENODE_CONTRIB = "${genode-contrib}";
        CROSS_DEV_PREFIX = "${genode-toolchain-x86}/bin/genode-x86-";

        shellHook = ''
          echo "nix-sculpt devShell (Sculpt OS 26.10.1 / Genode toolchain 25.05)"
          echo "  GENODE_SRC       = $GENODE_SRC"
          echo "  GENODE_CONTRIB   = $GENODE_CONTRIB"
          echo "  CROSS_DEV_PREFIX = $CROSS_DEV_PREFIX"
        '';
      };
    };
}
