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

  # Offline desktop application bundle included in depot.tar
  extraPresets.desktop_apps.__assign = ''
    deploy | info: offline desktop applications bundle

    + option board   | required: yes
    + option sculpt  | required: yes
    + option managed | required: yes
    + option recall_fs
    + option window_manager
    + option system_shell
    + option system_clock
    + option black_hole

    + child wm_backdrop | pkg: sticks_blue_backdrop | priority: bg
      + connect | + gui | + child gui | label: backdrop

    + child cpu_load | pkg: cpu_load_display
      + connect | + gui | + child wm

    + child pdf_viewer | pkg: pdf_view
      + connect
        + gui | + child wm
        + fs  | + child default_fs_rw

    + child mesa_cpu | pkg: mesa_gpu-cpu
      + connect | + rm | + parent
      + provides
        + rom mesa_gpu.lib.so

    + child mesa_intel | pkg: mesa_gpu-intel
      + provides
        + gpu
        + rom mesa_gpu.lib.so

    + child gears_demo | pkg: mesa_gears
      + connect
        + gui | + child wm
        + gpu | + child black_hole
        + rom mesa_gpu.lib.so | + child mesa_cpu

    + child nano3d_demo | pkg: nano3d
      + connect | + gui | + child wm

    + child qt6_editor | pkg: qt6_textedit
      + connect
        + gui                 | + child wm
        + report shape        | + child wm
        + report clipboard    | + child wm
        + rom clipboard       | + child wm
        + fs                  | + child default_fs_rw
        + rom mesa_gpu.lib.so | + child mesa_cpu

    + child sculpt_telegram | pkg: nixsculpt/pkg/sculpt_telegram/0.1.0
      + connect
        + gui                 | + child wm
        + report shape        | + child wm
        + report clipboard    | + child wm
        + rom clipboard       | + child wm
        + nic                 | + child network
        + rtc                 | + child system_clock
        + fs                  | + child default_fs_rw
        + rom mesa_gpu.lib.so | + child mesa_cpu

    + child nix_terminal | binary: terminal | caps: 120 | ram: 8M
      + provides | + terminal
      + config
      | + initial | width: 800 | height: 520
      | + vfs | + dir font | + fs | label: font -> /
      + connect
        + gui            | + child wm
        + fs font        | + child font
        + rom vfs.lib.so | + parent
        + rom terminal   | + parent

    + child nix | pkg: nixsculpt/pkg/nix/2.35.6
      + connect
        + terminal | + child nix_terminal
        + nic      | + child network
        + rtc      | + child system_clock
        + fs       | + child default_fs_rw

    + child vbox7_vm | pkg: vbox7
      + connect
        + rm                  | + parent
        + gui                 | + child wm
        + report shape        | + child wm
        + report clipboard    | + child wm
        + rom clipboard       | + child wm
        + nic                 | + child network
        + rtc                 | + child system_clock
        + gpu                 | + child black_hole
        + rom mesa_gpu.lib.so | + child mesa_cpu

    + child file_vault | pkg: file_vault
    + child wireguard_vpn | pkg: wireguard
    + child nic_nat | pkg: nic_router-nat
    + child touch_kbd | pkg: touch_keyboard
      + connect | + gui | + child wm
    + child screenshot | pkg: screenshot_trigger
    + child top_monitor | pkg: top
    + child themed_wm_pkg | pkg: themed_wm
    + child font_pkg | pkg: font
    + child clipboard_pkg | pkg: clipboard
    -
  '';
}
