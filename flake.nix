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

      # First-class Nixpkgs overlay exposing the entire Sculpt OS / Genode package set
      # and builders under `pkgs.sculpt` (composable via `overrideScope`).
      overlay = final: _prev: {
        sculpt = final.lib.makeScope final.newScope (
          s:
          let
            hostTools = import ./nix/host-tools.nix { pkgs = final; };
            hid = import ./nix/hid.nix { inherit (final) lib; };

            goaLib = import ./nix/goa.nix {
              pkgs = final;
              goaSrc = goa;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              sculptDepot = "${s.sculpt-desktop-depot}/depot";
            };

            appvmLib = import ./nix/appvm.nix {
              pkgs = final;
              inherit nixpkgs system;
            };

            sculptModules = import ./nix/modules/default.nix {
              pkgs = final;
              inherit goaLib;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
              sculptDepot = s.sculpt-depot;
            };

            sixosLib = import ./nix/sixos.nix {
              pkgs = final;
              inherit goaLib;
              infuseSrc = infuse;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
              sculptDepot = s.sculpt-desktop-depot;
              extraScope = {
                helloGoa = s.hello-goa;
                sculptTelegram = s.sculpt-telegram;
                sculptBrowser = s.sculpt-browser;
                nixGenode = s.nix-genode;
                zfsGenode = s.zfs-genode;
              };
            };
          in
          {
            inherit
              hostTools
              hid
              goaLib
              appvmLib
              sculptModules
              sixosLib
              ;
            inherit (goaLib) goa buildGoaPackage;
            inherit (appvmLib) mkAppVm;
            inherit (sculptModules) sculptSystem baseModule;
            inherit (sixosLib) infuse loadServicesDir resolveServiceGraph;
            mkSculptTarget = sixosLib.mkTarget;

            genode-toolchain-x86 = import ./nix/genode-toolchain.nix {
              pkgs = final;
              genodeSrc = genode;
              platform = "x86";
            };

            genode-qt6-tools = import ./nix/genode-qt6-tools.nix {
              pkgs = final;
            };

            genode-contrib = import ./nix/genode-contrib.nix {
              pkgs = final;
              genodeSrc = genode;
            };

            sculpt-depot = import ./nix/sculpt-depot.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
            };

            sculpt-desktop-depot = import ./nix/sculpt-depot.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
              genodeQt6Tools = s.genode-qt6-tools;
              pnameSuffix = "-desktop";
              extraArchives = map (p: "genodelabs/pkg/x86_64/${p}") desktopPkgNames;
            };

            genodeStdenv = import ./nix/genode-stdenv.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeQt6Tools = s.genode-qt6-tools;
              sculptDepot = s.sculpt-desktop-depot;
            };

            inherit (s.genodeStdenv) mkGenodePackage mkSculptDepotPkg;

            tdlib-genode = import ./nix/tdlib-genode.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
            };

            sculpt-telegram = import ./nix/sculpt-telegram.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
              tdlibGenode = s.tdlib-genode;
            };

            web-engines-genode = import ./nix/web-engines-genode.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
            };

            litehtml-genode = s.web-engines-genode.litehtmlGenode;
            quickjs-genode = s.web-engines-genode.quickjsGenode;

            sculpt-browser = import ./nix/sculpt-browser.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
              litehtmlGenode = s.litehtml-genode;
              quickjsGenode = s.quickjs-genode;
            };

            qt6-moc-genode = import ./nix/qt6-moc-genode.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
              genodeQt6Tools = s.genode-qt6-tools;
            };

            genode-native-toolchain = import ./nix/genode-native-toolchain.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              sculptDesktopDepot = s.sculpt-desktop-depot;
            };

            nix-genode-deps = import ./nix/nix-genode-deps.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
            };

            nix-genode = import ./nix/nix-genode.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
              nixGenodeDeps = s.nix-genode-deps;
            };

            zfs-genode = import ./nix/zfs-genode.nix {
              pkgs = final;
              inherit (s) genodeStdenv;
            };

            libzpool-genode = s.zfs-genode.libzpoolGenode;
            vfs-zfs-genode = s.zfs-genode.vfsZfsLib;

            mkGenodeQemuTest = import ./nix/mk-genode-qemu-test.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
              sculptDesktopDepot = s.sculpt-desktop-depot;
            };

            sculpt-nix-selfhost-test = import ./nix/sculpt-nix-selfhost-test.nix {
              pkgs = final;
              inherit (s) mkGenodeQemuTest;
              nixGenode = s.nix-genode;
              infuseSrc = infuse;
              nixpkgsSrc = nixpkgs;
            };

            sculpt-zfs-test = import ./nix/sculpt-zfs-test.nix {
              pkgs = final;
              inherit (s) mkGenodeQemuTest;
              zfsGenode = s.zfs-genode;
            };

            sculpt-browser-test = import ./nix/sculpt-browser-test.nix {
              pkgs = final;
              inherit (s) mkGenodeQemuTest;
              sculptBrowser = s.sculpt-browser;
            };

            sculpt-telegram-selfhost-test = import ./nix/sculpt-telegram-selfhost-test.nix {
              pkgs = final;
              inherit (s) mkGenodeQemuTest;
              genodeSrc = genode;
              sculptDesktopDepot = s.sculpt-desktop-depot;
              nixGenode = s.nix-genode;
              qt6MocGenode = s.qt6-moc-genode;
              genodeNativeToolchain = s.genode-native-toolchain;
              tdlibGenode = s.tdlib-genode;
            };

            appvm-telegram = appvmLib.mkAppVm {
              name = "telegram";
              apps = p: [ p.telegram-desktop ];
              autoStartCmd = "Telegram";
            };

            sculpt-image = import ./nix/sculpt-image.nix {
              pkgs = final;
              genodeSrc = genode;
              genodeToolchain = s.genode-toolchain-x86;
              genodeContrib = s.genode-contrib;
              sculptDepot = s.sculpt-depot;
            };

            sculpt-rebuild = final.writeShellApplication {
              name = "sculpt-rebuild";
              runtimeInputs = with final; [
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

            desktopConfiguration = s.sculptSystem {
              specialArgs = {
                sculptDesktopDepot = s.sculpt-desktop-depot;
                helloGoa = s.hello-goa;
                sculptTelegram = s.sculpt-telegram;
                sculptBrowser = s.sculpt-browser;
                nixGenode = s.nix-genode;
                zfsGenode = s.zfs-genode;
              };
              modules = [ ./examples/sculpt-config/desktop.nix ];
            };

            sculpt-desktop = s.desktopConfiguration.config.system.build.image;
          }
        );
      };

      pkgs = import nixpkgs {
        inherit system;
        overlays = [ overlay ];
      };

      sculpt = pkgs.sculpt;

      sculptConfigurations = {
        default = sculpt.sculptSystem {
          modules = [ ./examples/sculpt-config/configuration.nix ];
        };
        desktop = sculpt.desktopConfiguration;
      };

      sculptTargets = {
        desktop = sculpt.mkSculptTarget {
          infusions = [ (import ./examples/sculpt-config/sixos-desktop.nix) ];
        };
      };

      mkQemuRunner =
        {
          name,
          image,
          ramMB ? 2048,
          smp ? 2,
          desktop ? false,
        }:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [ pkgs.qemu ];
          text = ''
            set -euo pipefail
            IMG="${image}/sculpt.img"
            TMP_IMG="$(mktemp --suffix=-${name}.img)"
            trap 'rm -f "$TMP_IMG"' EXIT
            cp "$IMG" "$TMP_IMG"
            chmod u+w "$TMP_IMG"

            KVM_ARGS=()
            if [ -w /dev/kvm ]; then
              KVM_ARGS=(-enable-kvm -cpu Skylake-Client)
            else
              KVM_ARGS=(-cpu Skylake-Client)
            fi

            exec qemu-system-x86_64 \
              -machine q35 \
              "''${KVM_ARGS[@]}" \
              -m ${toString ramMB} \
              -smp ${toString smp} \
              -drive format=raw,file="$TMP_IMG" \
              -netdev user,id=net0 \
              -device e1000,netdev=net0 \
              ${pkgs.lib.optionalString desktop ''
                -device usb-ehci \
                -device usb-tablet \
                -audio pa,model=intel-hda \
              ''} \
              -serial stdio \
              "$@"
          '';
        };

      sculpt-qemu = mkQemuRunner {
        name = "sculpt-qemu";
        image = sculpt.sculpt-image;
      };

      sculpt-desktop-qemu = mkQemuRunner {
        name = "sculpt-desktop-qemu";
        image = sculpt.sculpt-desktop;
        ramMB = 4096;
        smp = 4;
        desktop = true;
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

      # Target exercising all 21 SixOS services + deep infuse.nix capability route override
      allServicesTarget = sculpt.mkSculptTarget {
        infusions = [
          (import ./examples/sculpt-config/sixos-desktop.nix)
          {
            enabledServices.__append = [
              "qt6-textedit"
              "vbox7-telegram"
              "mesa-gears"
              "pdf-view"
              "zfs"
            ];
            svcs.sculpt-telegram.child.connect.nic.child.__assign = "network";
            svcs.sculpt-browser.child.connect.nic.child.__assign = "network";
            svcs.nix.child.connect.nic.child.__assign = "network";
            svcs.zfs.child.connect.fs.child.__assign = "default_fs_rw";
          }
        ];
      };

      templateTarget = sculpt.mkSculptTarget {
        infusions = [ (import ./templates/default/target.nix) ];
      };

      mkGenodeElfCheck =
        name: binPath:
        pkgs.runCommand "check-${name}"
          {
            nativeBuildInputs = with pkgs; [
              binutils
              python3
            ];
          }
          ''
            python3 "${./scripts/check-genode-elf.py}" \
              "${binPath}" \
              "${sculpt.sculpt-desktop-depot}/depot/genodelabs/bin/x86_64"
            touch "$out"
          '';
    in
    {
      overlays.default = overlay;

      sculptModules.default = sculpt.baseModule;

      templates.default = {
        path = ./templates/default;
        description = "Declarative SixOS-style Sculpt OS 26.10 desktop with native Qt6 + TDLib Telegram";
      };

      lib.${system} = {
        inherit (sculpt)
          buildGoaPackage
          genodeStdenv
          hid
          infuse
          loadServicesDir
          mkAppVm
          mkGenodePackage
          mkGenodeQemuTest
          mkSculptDepotPkg
          mkSculptTarget
          resolveServiceGraph
          sculptSystem
          ;
      };

      formatter.${system} = pkgs.nixfmt;

      inherit sculptConfigurations sculptTargets;

      packages.${system} = {
        inherit (sculpt)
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
          litehtml-genode
          quickjs-genode
          sculpt-browser
          qt6-moc-genode
          genode-native-toolchain
          nix-genode-deps
          nix-genode
          libzpool-genode
          vfs-zfs-genode
          zfs-genode
          appvm-telegram
          goa
          ;
        sculpt-nix-selfhost-test = sculpt.sculpt-nix-selfhost-test.image;
        sculpt-zfs-test = sculpt.sculpt-zfs-test.image;
        sculpt-browser-test = sculpt.sculpt-browser-test.image;
        sculpt-telegram-selfhost-test = sculpt.sculpt-telegram-selfhost-test.image;
        default = sculpt.sculpt-desktop;
      };

      apps.${system} = {
        sculpt-rebuild = {
          type = "app";
          program = "${sculpt.sculpt-rebuild}/bin/sculpt-rebuild";
          meta.description = "NixOS/SixOS-style generational Sculpt OS builder, VM runner, and switcher";
        };
        sculpt-qemu = {
          type = "app";
          program = "${sculpt-qemu}/bin/sculpt-qemu";
          meta.description = "Boot the minimal from-source Sculpt OS 26.10.1 image in QEMU";
        };
        sculpt-desktop-qemu = {
          type = "app";
          program = "${sculpt-desktop-qemu}/bin/sculpt-desktop-qemu";
          meta.description = "Boot the full from-source Sculpt OS 26.10.1 desktop in QEMU";
        };
        sculpt-nix-selfhost-test = {
          type = "app";
          program = "${sculpt.sculpt-nix-selfhost-test.runner}/bin/sculpt-nix-selfhost-test";
          meta.description = "Boot Sculpt OS (base-hw) in QEMU and build a Sculpt system closure natively with Nix 2.35";
        };
        sculpt-zfs-test = {
          type = "app";
          program = "${sculpt.sculpt-zfs-test.runner}/bin/sculpt-zfs-test";
          meta.description = "Boot Sculpt OS (base-hw) in QEMU and run native OpenZFS 2.4.5 pool/dataset/snapshot/import self-test";
        };
        sculpt-browser-test = {
          type = "app";
          program = "${sculpt.sculpt-browser-test.runner}/bin/sculpt-browser-test";
          meta.description = "Boot Sculpt OS (base-hw) in QEMU and run native Qt6 + litehtml + QuickJS-NG + libcurl web browser self-test";
        };
        sculpt-telegram-selfhost-test = {
          type = "app";
          program = "${sculpt.sculpt-telegram-selfhost-test.runner}/bin/sculpt-telegram-selfhost-test";
          meta.description = "Boot Sculpt OS (base-hw) in QEMU and compile + run sculpt-telegram natively on Sculpt OS with GCC 14.2, Qt6 moc, and Nix 2.35";
        };
        gen-ports-lock = {
          type = "app";
          program = "${gen-ports-lock}/bin/gen-ports-lock";
          meta.description = "Regenerate nix/ports-lock.nix from Genode .port descriptions";
        };
      };

      # Pure Nix checks run by `nix flake check`
      checks.${system} = {
        nixfmt =
          pkgs.runCommand "check-nixfmt"
            {
              nativeBuildInputs = [ pkgs.nixfmt ];
            }
            ''
              find "${self}" -name '*.nix' -exec nixfmt --check {} +
              touch "$out"
            '';

        hid-nixos-desktop = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "nixos-desktop-deploy";
          hidText = sculptConfigurations.desktop.config.system.build.deployHid;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        hid-nixos-desktop-preset = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "nixos-desktop-apps-preset";
          hidText = sculptConfigurations.desktop.config.system.build.extraPresets.desktop_apps;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        hid-sixos-desktop = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "sixos-desktop-deploy";
          hidText = sculptTargets.desktop.deployHid;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        hid-sixos-desktop-preset = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "sixos-desktop-apps-preset";
          hidText = sculptTargets.desktop.extraPresets.desktop_apps;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        hid-template-default = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "template-default-deploy";
          hidText = templateTarget.deployHid;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        hid-all-services = sculpt.hid.checkHID {
          inherit pkgs;
          genodeSrc = genode;
          name = "all-21-services-deploy";
          hidText = allServicesTarget.deployHid;
          schema = "repos/gems/src/app/depot_deploy/deploy.hsd";
        };

        sculpt-telegram-runtime = sculpt.sculpt-telegram.validatedRuntime;
        sculpt-telegram-elf = mkGenodeElfCheck "sculpt-telegram-elf" "${sculpt.sculpt-telegram}/bin/sculpt_telegram";
        sculpt-browser-runtime = sculpt.sculpt-browser.validatedRuntime;
        sculpt-browser-elf = mkGenodeElfCheck "sculpt-browser-elf" "${sculpt.sculpt-browser}/bin/sculpt_browser";
        qt6-moc-genode-elf = mkGenodeElfCheck "qt6-moc-genode-elf" "${sculpt.qt6-moc-genode}/bin/moc";

        nix-genode-runtime = sculpt.nix-genode.validatedRuntime;
        nix-genode-elf = mkGenodeElfCheck "nix-genode-elf" "${sculpt.nix-genode}/bin/nix";

        zfs-genode-runtime = sculpt.zfs-genode.validatedRuntime;
        zfs-genode-elf = mkGenodeElfCheck "zfs-genode-elf" "${sculpt.zfs-genode}/bin/zfs_sculpt";
        vfs-zfs-elf = mkGenodeElfCheck "vfs-zfs-elf" "${sculpt.vfs-zfs-genode}/lib/vfs_zfs.lib.so";
      };

      devShells.${system}.default = pkgs.mkShell {
        name = "nix-sculpt-dev";
        packages =
          sculpt.hostTools.sculptBuildInputs
          ++ sculpt.hostTools.devShellExtras
          ++ [
            sculpt.genode-toolchain-x86
            sculpt.genode-qt6-tools
            sculpt.goa
          ];

        GENODE_SRC = "${genode}";
        GENODE_CONTRIB = "${sculpt.genode-contrib}";
        CROSS_DEV_PREFIX = "${sculpt.genode-toolchain-x86}/bin/genode-x86-";

        shellHook = ''
          echo "nix-sculpt devShell (Sculpt OS 26.10.1 / Genode toolchain 25.05)"
          echo "  GENODE_SRC       = $GENODE_SRC"
          echo "  GENODE_CONTRIB   = $GENODE_CONTRIB"
          echo "  CROSS_DEV_PREFIX = $CROSS_DEV_PREFIX"
        '';
      };
    };
}
