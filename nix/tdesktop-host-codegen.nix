# Host-native Telegram Desktop 7.5.3 codegen tools (`codegen_emoji`, `codegen_lang`, `codegen_style`)
#
# Built natively for `x86_64-linux` from upstream `pkgs.telegram-desktop.unwrapped.src` so
# cross-compilation of Telegram Desktop for Genode `x86_64` can execute them on the build host.
{ pkgs }:

pkgs.telegram-desktop.unwrapped.overrideAttrs (old: {
  pname = "tdesktop-host-codegen";

  # Only build the 3 host codegen binaries — skip the entire Telegram app & Rust widget helper
  ninjaFlags = [
    "codegen_emoji"
    "codegen_lang"
    "codegen_style"
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bin"
    for tool in codegen_emoji codegen_lang codegen_style; do
      bin="$(find . -maxdepth 5 -type f -executable -name "$tool" | head -n1)"
      if [ -z "$bin" ]; then
        echo "ERROR: $tool not found in build dir!" >&2
        exit 1
      fi
      cp "$bin" "$out/bin/$tool"
    done
    runHook postInstall
  '';
})
