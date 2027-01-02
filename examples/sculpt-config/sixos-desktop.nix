# SixOS-inspired Sculpt OS 26.10.1 Desktop infusion (using amjoseph/infuse.nix)
#
# Instead of monolithic NixOS evalModules options, every Sculpt service lives in
# `svcs/by-name/<name>/service.nix` (packages-as-services) with explicit `dependsOn`
# capability edges, and hosts compose/override them via `infuse.nix` combinators.
#
# Build:   nix build .#sculptTargets.desktop.toplevel
# Boot VM: nix run .#sculpt-rebuild -- vm --flake .#desktop
# Switch:  nix run .#sculpt-rebuild -- switch --flake .#desktop --target /mnt/sculpt
{
  hostName.__assign = "sixos-sculpt-desktop";

  # Enable top-level desktop services — transitive dependencies (`wm`, `recall-fs`,
  # `mixer`) are resolved automatically from each service's `dependsOn` list.
  enabledServices.__append = [
    "wm-backdrop"
    "system-shell"
    "cpu-load"
    "audio"
    "system-clock"
    "acpi-support"
    "black-hole"
    "hello-goa"
    "sculpt-telegram"
    "sculpt-browser"
    "nix"
  ];

  # Deeply infuse individual service parameters without module boilerplate:
  svcs = {
    wm-backdrop.__input = {
      fillColor.__assign = "#182838";
      wallpaperAlpha.__assign = 215;
    };
    cpu-load.__input.ram.__assign = "40M";
  };

  presets.__append = [ "desktop_apps" ];

  # Offline desktop application bundle included in depot.tar — reuses SixOS
  # `svcs/by-name/*` definitions directly (single source of truth, infuse-composable)
  # plus structured Nix child declarations for additional standalone desktop packages.
  extraPresets.desktop_apps.__assign = {
    info = "offline desktop applications bundle";
    services = [
      "wm-backdrop"
      "system-shell"
      "cpu-load"
      "system-clock"
      "black-hole"
      "pdf-view"
      "mesa-cpu"
      "mesa-gears"
      "qt6-textedit"
      "sculpt-telegram"
      "sculpt-browser"
      "nix"
      "zfs"
      "vbox7-telegram"
    ];
    children = {
      mesa_intel = {
        pkg = "mesa_gpu-intel";
        provides = [
          "gpu"
          "rom mesa_gpu.lib.so"
        ];
      };
      nano3d_demo = {
        pkg = "nano3d";
        connect.gui.child = "wm";
      };
      file_vault.pkg = "file_vault";
      wireguard_vpn.pkg = "wireguard";
      nic_nat.pkg = "nic_router-nat";
      touch_kbd = {
        pkg = "touch_keyboard";
        connect.gui.child = "wm";
      };
      screenshot.pkg = "screenshot_trigger";
      top_monitor.pkg = "top";
      themed_wm_pkg.pkg = "themed_wm";
      font_pkg.pkg = "font";
      clipboard_pkg.pkg = "clipboard";
    };
  };
}
