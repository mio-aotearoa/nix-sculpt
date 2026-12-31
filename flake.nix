{
  description = "Compile Sculpt OS (Genode OS Framework) from source and port packages with Nix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    genode = {
      url = "git+https://codeberg.org/genodelabs/genode.git?ref=refs/tags/sculpt-26.10.1&shallow=1";
      flake = false;
    };

    goa = {
      url = "git+https://codeberg.org/genodelabs/goa.git?shallow=1";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      genode,
      goa,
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
        sculptDepot = "${sculpt-depot}/depot";
      };

      sculptModules = import ./nix/modules/default.nix {
        inherit pkgs goaLib;
        genodeSrc = genode;
        genodeToolchain = genode-toolchain-x86;
        genodeContrib = genode-contrib;
        sculptDepot = sculpt-depot;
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
      };

      formatter.${system} = pkgs.nixfmt;

      sculptConfigurations = {
        default = sculptModules.sculptSystem {
          modules = [ ./examples/sculpt-config/configuration.nix ];
        };
      };

      packages.${system} = {
        inherit
          genode-toolchain-x86
          genode-contrib
          sculpt-depot
          sculpt-image
          sculpt-rebuild
          hello-goa
          ;
        goa = goaLib.goa;
        default = sculpt-image;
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
