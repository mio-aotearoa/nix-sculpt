#!/usr/bin/env bash
# sculpt-rebuild: NixOS-style declarative build, switch, rollback & VM tool for Sculpt OS
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: sculpt-rebuild <command> [options]

Commands:
  build             Build Sculpt OS generation toplevel (./result)
  vm                Build and boot the Sculpt OS generation in QEMU
  install           Write initial bootable sculpt.img to a block device (--device /dev/sdX)
  switch            Atomically deploy a new Sculpt OS generation to a mounted Sculpt
                    partition (--target /mnt/sculpt) with GRUB2 generational rollback
  list-generations  List installed Sculpt OS generations on --target
  rollback          Roll back GRUB2 default entry to a previous generation on --target

Options:
  --flake <ref>     Flake configuration ref (default: .#default)
  --target <dir>    Mounted Sculpt GENODE partition (for switch/list-generations/rollback)
  --device <dev>    Target block device (for install, e.g., /dev/sdX)
  --gen <num>       Generation number (for rollback; defaults to previous generation)
  -h, --help        Show this help
EOF
}

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

CMD="$1"
shift

FLAKE=".#default"
TARGET=""
DEVICE=""
ROLLBACK_GEN=""
EXTRA_QEMU_ARGS=()

while [ $# -gt 0 ]; do
  case "$1" in
    --flake)
      FLAKE="$2"
      shift 2
      ;;
    --target)
      TARGET="$2"
      shift 2
      ;;
    --device)
      DEVICE="$2"
      shift 2
      ;;
    --gen)
      ROLLBACK_GEN="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      EXTRA_QEMU_ARGS=("$@")
      break
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done

# Split flake ref "path#attr"
FLAKE_URI="${FLAKE%%#*}"
FLAKE_ATTR="${FLAKE#*#}"
if [ "$FLAKE_URI" = "$FLAKE" ]; then
  FLAKE_ATTR="default"
fi
# Support both SixOS-style `sculptTargets.<name>` and NixOS-style `sculptConfigurations.<name>`
if nix eval "${FLAKE_URI}#sculptTargets.${FLAKE_ATTR}.toplevel.drvPath" >/dev/null 2>&1; then
  TOPLEVEL_REF="${FLAKE_URI}#sculptTargets.${FLAKE_ATTR}.toplevel"
else
  TOPLEVEL_REF="${FLAKE_URI}#sculptConfigurations.${FLAKE_ATTR}.config.system.build.toplevel"
fi

regenerate_grub_cfg() {
  local target="$1"
  local default_gen="$2"
  local grub_cfg="$target/boot/grub/grub.cfg"
  local tmp_cfg="$target/boot/grub/grub.cfg.new"

  mkdir -p "$target/boot/grub"
  cat > "$tmp_cfg" <<EOF
insmod font
loadfont /boot/font.pf2
set timeout=5
set default="sculpt-gen-${default_gen}"
set gfxpayload=auto

EOF

  # Emit entries newest-first so GRUB menu mirrors NixOS generations
  local gen_dirs=()
  while IFS= read -r d; do
    gen_dirs+=("$d")
  done < <(find "$target/boot/generations" -mindepth 1 -maxdepth 1 -type d | sort -V -r)

  for gd in "${gen_dirs[@]}"; do
    local gname
    gname="$(basename "$gd")"
    local gnum="${gname%%-*}"
    local glabel="$gname"
    local kernel="hw"
    if [ -f "$gd/manifest.json" ]; then
      local host ver
      host="$(jq -r '.hostName // "sculpt"' "$gd/manifest.json")"
      kernel="$(jq -r '.kernel // "hw"' "$gd/manifest.json")"
      ver="$(jq -r '.sculptVersion // "26.10"' "$gd/manifest.json")"
      glabel="Sculpt OS ${ver} (${host}, ${kernel}) — Gen ${gnum} [${gname#*-}]"
    fi
    local image_file="image-${kernel}.elf.gz"
    if [ ! -f "$gd/boot/${image_file}" ]; then
      for f in "$gd"/boot/image*.elf*; do
        if [ -f "$f" ]; then
          image_file="$(basename "$f")"
          break
        fi
      done
    fi
    cat >> "$tmp_cfg" <<EOF
menuentry "${glabel}" --id "sculpt-gen-${gnum}" {
    insmod ext2
    insmod multiboot2
    multiboot2 /boot/generations/${gname}/boot/bender intel_hwp_performance
    module2 /boot/generations/${gname}/boot/${image_file} image-${kernel}.elf
}

EOF
  done

  mv -f "$tmp_cfg" "$grub_cfg"
  sync
}

case "$CMD" in
  build)
    echo "Building Sculpt OS generation: $TOPLEVEL_REF"
    nix build "$TOPLEVEL_REF" -L
    echo "Built generation at ./result:"
    jq . ./result/manifest.json
    ;;

  vm)
    echo "Building Sculpt OS generation: $TOPLEVEL_REF"
    TOPLEVEL="$(nix build "$TOPLEVEL_REF" --no-link --print-out-paths -L)"
    TMP_IMG="$(mktemp --suffix=-sculpt.img)"
    trap 'rm -f "$TMP_IMG"' EXIT
    cp "$TOPLEVEL/sculpt.img" "$TMP_IMG"
    chmod u+w "$TMP_IMG"

    KVM_ARGS=()
    if [ -w /dev/kvm ]; then
      KVM_ARGS=(-enable-kvm -cpu Skylake-Client)
    else
      KVM_ARGS=(-cpu Skylake-Client)
    fi

    echo "Booting Sculpt OS generation in QEMU..."
    exec qemu-system-x86_64 \
      -machine q35 \
      "${KVM_ARGS[@]}" \
      -m 2048 \
      -smp 2 \
      -drive format=raw,file="$TMP_IMG" \
      -netdev user,id=net0 \
      -device e1000,netdev=net0 \
      -serial stdio \
      "${EXTRA_QEMU_ARGS[@]}"
    ;;

  install)
    if [ -z "$DEVICE" ]; then
      echo "Error: --device /dev/sdX is required for install" >&2
      exit 1
    fi
    TOPLEVEL="$(nix build "$TOPLEVEL_REF" --no-link --print-out-paths -L)"
    echo "About to overwrite $DEVICE with $TOPLEVEL/sculpt.img"
    read -r -p "Type YES to continue: " confirm
    if [ "$confirm" != "YES" ]; then
      echo "Aborted."
      exit 1
    fi
    sudo dd if="$TOPLEVEL/sculpt.img" of="$DEVICE" bs=4M status=progress conv=fsync
    echo "Installed Sculpt OS image to $DEVICE."
    ;;

  switch)
    if [ -z "$TARGET" ]; then
      echo "Error: --target /mnt/sculpt is required for switch" >&2
      exit 1
    fi
    if [ ! -d "$TARGET" ]; then
      echo "Error: target directory '$TARGET' does not exist" >&2
      exit 1
    fi

    TOPLEVEL="$(nix build "$TOPLEVEL_REF" --no-link --print-out-paths -L)"
    STORE_HASH="$(basename "$TOPLEVEL" | cut -c1-12)"
    STAMP="$(date +%Y%m%d-%H%M%S)"

    mkdir -p "$TARGET/boot/generations" "$TARGET/config" "$TARGET/depot"

    # Determine next monotonically increasing generation number
    LAST_GEN=0
    while IFS= read -r d; do
      g="$(basename "$d")"
      n="${g%%-*}"
      if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -gt "$LAST_GEN" ]; then
        LAST_GEN="$n"
      fi
    done < <(find "$TARGET/boot/generations" -mindepth 1 -maxdepth 1 -type d)
    NEXT_GEN=$((LAST_GEN + 1))
    GEN_NAME="${NEXT_GEN}-${STAMP}-${STORE_HASH}"
    GEN_DIR="$TARGET/boot/generations/$GEN_NAME"

    echo "Deploying generation ${NEXT_GEN} (${GEN_NAME}) to ${TARGET}..."
    mkdir -p "$GEN_DIR/boot" "$GEN_DIR/config"
    cp -a "$TOPLEVEL/boot/." "$GEN_DIR/boot/"
    cp -a "$TOPLEVEL/config/." "$GEN_DIR/config/"
    cp -a "$TOPLEVEL/manifest.json" "$GEN_DIR/manifest.json"
    chmod -R u+w "$GEN_DIR"

    # Ensure top-level /boot/font.pf2 exists for GRUB
    if [ -f "$GEN_DIR/boot/font.pf2" ] && [ ! -f "$TARGET/boot/font.pf2" ]; then
      cp "$GEN_DIR/boot/font.pf2" "$TARGET/boot/font.pf2"
    fi

    # Atomically update active /config/<version>/ files (live-reloaded by Sculpt!)
    for ver_dir in "$TOPLEVEL/config"/*; do
      ver="$(basename "$ver_dir")"
      mkdir -p "$TARGET/config/$ver"
      for cfg_file in "$ver_dir"/*; do
        fname="$(basename "$cfg_file")"
        cp "$cfg_file" "$TARGET/config/$ver/$fname.new"
        chmod u+w "$TARGET/config/$ver/$fname.new"
        mv -f "$TARGET/config/$ver/$fname.new" "$TARGET/config/$ver/$fname"
      done
    done

    # Sync any bundled custom depot packages
    if [ -d "$TOPLEVEL/depot" ] && [ -n "$(ls -A "$TOPLEVEL/depot" 2>/dev/null)" ]; then
      cp -r --no-preserve=mode "$TOPLEVEL/depot/." "$TARGET/depot/"
    fi

    # Record current generation pointer and rewrite GRUB2 menu atomically
    echo "$NEXT_GEN" > "$TARGET/boot/generations/current"
    regenerate_grub_cfg "$TARGET" "$NEXT_GEN"
    echo "Switched to Sculpt OS generation ${NEXT_GEN} (${GEN_NAME})."
    ;;

  list-generations)
    if [ -z "$TARGET" ]; then
      echo "Error: --target /mnt/sculpt is required" >&2
      exit 1
    fi
    CUR=""
    [ -f "$TARGET/boot/generations/current" ] && CUR="$(cat "$TARGET/boot/generations/current")"
    find "$TARGET/boot/generations" -mindepth 1 -maxdepth 1 -type d | sort -V | while IFS= read -r d; do
      g="$(basename "$d")"
      n="${g%%-*}"
      mark=" "
      [ "$n" = "$CUR" ] && mark="*"
      echo " $mark Gen ${n}: ${g}"
    done
    ;;

  rollback)
    if [ -z "$TARGET" ]; then
      echo "Error: --target /mnt/sculpt is required" >&2
      exit 1
    fi
    CUR=0
    [ -f "$TARGET/boot/generations/current" ] && CUR="$(cat "$TARGET/boot/generations/current")"
    if [ -z "$ROLLBACK_GEN" ]; then
      ROLLBACK_GEN=$((CUR - 1))
    fi
    MATCH="$(find "$TARGET/boot/generations" -mindepth 1 -maxdepth 1 -type d -name "${ROLLBACK_GEN}-*" | head -n 1)"
    if [ -z "$MATCH" ]; then
      echo "Error: generation ${ROLLBACK_GEN} not found in $TARGET/boot/generations" >&2
      exit 1
    fi
    echo "Rolling back to generation ${ROLLBACK_GEN} ($(basename "$MATCH"))..."
    if [ -d "$MATCH/config" ]; then
      chmod -R u+w "$TARGET/config" 2>/dev/null || true
      cp -rf "$MATCH/config/." "$TARGET/config/"
      chmod -R u+w "$TARGET/config"
    fi
    echo "$ROLLBACK_GEN" > "$TARGET/boot/generations/current"
    regenerate_grub_cfg "$TARGET" "$ROLLBACK_GEN"
    echo "Rolled back to generation ${ROLLBACK_GEN}."
    ;;

  *)
    echo "Unknown command: $CMD" >&2
    usage
    exit 1
    ;;
esac
