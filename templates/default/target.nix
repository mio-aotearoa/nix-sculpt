# SixOS-inspired Sculpt OS 26.10 target infusion
#
# Customize services and capability routes declaratively using `amjoseph/infuse.nix`.
# Build:  nix build
# Boot:   nix run github:mio-aotearoa/nix-sculpt#sculpt-rebuild -- vm --flake .#desktop
# Switch: nix run github:mio-aotearoa/nix-sculpt#sculpt-rebuild -- switch --flake .#desktop --target /mnt/sculpt
{
  hostName.__assign = "my-sculpt-desktop";

  enabledServices.__append = [
    "wm-backdrop"
    "system-shell"
    "cpu-load"
    "audio"
    "system-clock"
    "acpi-support"
    "black-hole"
    "sculpt-telegram"
  ];

  svcs = {
    wm-backdrop.__input = {
      fillColor.__assign = "#182838";
      wallpaperAlpha.__assign = 215;
    };
    # Example of overriding a single capability route or RAM quota via infuse.nix:
    sculpt-telegram.child.ram.__assign = "384M";
  };
}
