# Full from-source Sculpt OS 26.10.1 Desktop configuration
#
# Boots straight into the Sculpt Window Manager desktop with wallpaper,
# interactive terminal shell, CPU load monitor, audio + mixer, system clock,
# ACPI support, and offline-bundled desktop packages (Mesa 3D, PDF viewer,
# Nano3D, File Vault, WireGuard, Touch Keyboard, Screenshot Trigger, top, etc.).
#
# Build:   nix build .#sculpt-desktop
# Boot VM: nix run .#sculpt-desktop-qemu
# Switch:  nix run .#sculpt-rebuild -- switch --flake .#desktop --target /mnt/sculpt
{
  pkgs,
  goaLib,
  sculptDesktopDepot,
  helloGoa,
  sculptTelegram,
  sculptBrowser,
  nixGenode,
  zfsGenode,
  ...
}:

let
  mkTerminalChild =
    {
      width ? 800,
      height ? 520,
    }:
    {
      binary = "terminal";
      caps = 120;
      ram = "8M";
      provides = [ "terminal" ];
      connect = {
        gui.child = "wm";
        "fs font".child = "font";
        "rom vfs.lib.so" = "parent";
        "rom terminal" = "parent";
      };
      children = [
        {
          tag = "config";
          children = [
            {
              tag = "initial";
              attrs = {
                inherit width height;
              };
            }
            {
              tag = "vfs";
              children = [
                {
                  tag = "dir";
                  name = "font";
                  children = [
                    {
                      tag = "fs";
                      attrs = {
                        label = "font -> /";
                      };
                    }
                  ];
                }
              ];
            }
          ];
        }
      ];
    };
in
{
  sculpt = {
    hostName = "nix-sculpt-desktop";
    arch = "x86_64";
    board = "pc";
    kernel = "hw";
    gpu = "intel";

    # Pull from the full desktop depot and bake all desktop packages into depot.tar
    # inside sculpt.img so the whole desktop boots and runs 100% offline.
    depot = {
      source = sculptDesktopDepot;
      mode = "tar";
      providers = [
        "genodelabs"
      ];
    };

    # Keep only presets whose packages are compiled 100% from source
    presets = [
      "empty"
      "window_manager"
      "nano3d"
      "desktop_apps"
    ];

    # All menu options backed by our from-source desktop depot
    menuOptions = [
      "black_hole"
      "audio"
      "mixer"
      "system_clock"
      "acpi_support"
      "recall_fs"
      "touchpad"
      "log_view"
      "window_manager"
      "system_shell"
    ];

    # Custom preset bundling additional desktop apps into depot.tar so they are
    # immediately available offline inside Sculpt's GUI and deploy configs.
    extraPresets.desktop_apps = {
      info = "offline desktop applications bundle";
      options = [
        "recall_fs"
        "window_manager"
        "system_shell"
        "system_clock"
        "black_hole"
      ];
      children = {
        wm_backdrop = {
          pkg = "sticks_blue_backdrop";
          priority = "bg";
          connect = {
            gui = {
              child = "gui";
              label = "backdrop";
            };
          };
        };

        cpu_load = {
          pkg = "cpu_load_display";
          connect.gui.child = "wm";
        };

        pdf_viewer = {
          pkg = "pdf_view";
          connect = {
            gui.child = "wm";
            fs.child = "default_fs_rw";
          };
        };

        mesa_cpu = {
          pkg = "mesa_gpu-cpu";
          connect.rm = "parent";
          provides = [ "rom mesa_gpu.lib.so" ];
        };

        mesa_intel = {
          pkg = "mesa_gpu-intel";
          provides = [
            "gpu"
            "rom mesa_gpu.lib.so"
          ];
        };

        gears_demo = {
          pkg = "mesa_gears";
          connect = {
            gui.child = "wm";
            gpu.child = "black_hole";
            "rom mesa_gpu.lib.so".child = "mesa_cpu";
          };
        };

        nano3d_demo = {
          pkg = "nano3d";
          connect.gui.child = "wm";
        };

        qt6_editor = {
          pkg = "qt6_textedit";
          connect = {
            gui.child = "wm";
            "report shape".child = "wm";
            "report clipboard".child = "wm";
            "rom clipboard".child = "wm";
            fs.child = "default_fs_rw";
            "rom mesa_gpu.lib.so".child = "mesa_cpu";
          };
        };

        sculpt_telegram = {
          pkg = sculptTelegram.pkgRef;
          connect = {
            gui.child = "wm";
            "report shape".child = "wm";
            "report clipboard".child = "wm";
            "rom clipboard".child = "wm";
            nic.child = "network";
            rtc.child = "system_clock";
            fs.child = "default_fs_rw";
            "rom mesa_gpu.lib.so".child = "mesa_cpu";
          };
        };

        sculpt_browser = {
          pkg = sculptBrowser.pkgRef;
          connect = {
            gui.child = "wm";
            "report shape".child = "wm";
            "report clipboard".child = "wm";
            "rom clipboard".child = "wm";
            nic.child = "network";
            rtc.child = "system_clock";
            fs.child = "default_fs_rw";
            "rom mesa_gpu.lib.so".child = "mesa_cpu";
          };
        };

        nix_terminal = mkTerminalChild { };

        nix = {
          pkg = nixGenode.pkgRef;
          connect = {
            terminal.child = "nix_terminal";
            nic.child = "network";
            rtc.child = "system_clock";
            fs.child = "default_fs_rw";
          };
        };

        zfs_terminal = mkTerminalChild { };

        zfs = {
          pkg = zfsGenode.pkgRef;
          connect = {
            terminal.child = "zfs_terminal";
            rtc.child = "system_clock";
            fs.child = "default_fs_rw";
          };
        };

        vbox7_vm = {
          pkg = "vbox7";
          connect = {
            rm = "parent";
            gui.child = "wm";
            "report shape".child = "wm";
            "report clipboard".child = "wm";
            "rom clipboard".child = "wm";
            nic.child = "network";
            rtc.child = "system_clock";
            gpu.child = "black_hole";
            "rom mesa_gpu.lib.so".child = "mesa_cpu";
          };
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

    # Default desktop booted immediately on startup:
    # Window manager + backdrop wallpaper + terminal shell + CPU monitor + audio/clock/ACPI
    deploy = {
      options = [
        "recall_fs"
        "window_manager"
        "black_hole"
        "system_shell"
        "audio"
        "mixer"
        "system_clock"
        "acpi_support"
      ];

      children = {
        wm_backdrop = {
          pkg = "sticks_blue_backdrop";
          priority = "bg";
          connect = {
            gui = {
              child = "gui";
              label = "backdrop";
            };
          };
          children = [
            {
              tag = "config";
              children = [
                { tag = "libc"; }
                {
                  tag = "vfs";
                  children = [
                    {
                      tag = "rom";
                      name = "genode_logo.png";
                    }
                    {
                      tag = "rom";
                      name = "grid.png";
                    }
                    {
                      tag = "rom";
                      name = "sticks_blue.png";
                    }
                  ];
                }
                {
                  tag = "fill";
                  attrs = {
                    color = "#223344";
                  };
                }
                {
                  tag = "image";
                  attrs = {
                    png = "sticks_blue.png";
                    alpha = 200;
                    scale = "zoom";
                    anchor = "bottom_left";
                  };
                }
                {
                  tag = "image";
                  attrs = {
                    png = "grid.png";
                    alpha = 200;
                    tiled = true;
                  };
                }
                {
                  tag = "image";
                  attrs = {
                    png = "genode_logo.png";
                    alpha = 150;
                    anchor = "bottom_right";
                    xpos = -20;
                    ypos = -20;
                  };
                }
              ];
            }
          ];
        };

        cpu_load = {
          pkg = "cpu_load_display";
          connect = {
            gui = {
              child = "wm";
            };
          };
        };
      };
    };

    # Also bundle our custom Goa-built, native Qt6+TDLib Telegram, native Web Browser, native Nix 2.35, and native OpenZFS 2.4.5 packages
    packages = [
      helloGoa
      sculptTelegram
      sculptBrowser
      nixGenode
      zfsGenode
    ];
  };
}
