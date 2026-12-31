# Example NixOS-style Sculpt OS 26.10 configuration
#
# Build:   nix run .#sculpt-rebuild -- build --flake .#default
# Boot VM: nix run .#sculpt-rebuild -- vm --flake .#default
# Switch:  nix run .#sculpt-rebuild -- switch --flake .#default --target /mnt/sculpt
{ pkgs, goaLib, ... }:

{
  sculpt = {
    hostName = "nix-sculpt-pc";
    arch = "x86_64";
    board = "pc";
    kernel = "hw";
    gpu = "intel";

    # Optional: enable Sculpt runtime options automatically on boot
    deploy.options = [
      # "recall_fs"
      # "window_manager"
      # "system_shell"
    ];

    # Optional: bundle custom Goa packages built from source into the generation's depot
    packages = [ ];

    # Optional: declarative WiFi networks (written to /config/26.10/wifi)
    # network.wifi."MySSID" = {
    #   passphrase = "secret";
    #   protection = "WPA2";
    # };
  };
}
