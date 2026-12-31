# Native Qt 6.8.3 + official TDLib 1.8.72 Telegram Desktop client for Sculpt OS
# Runs directly on Genode's base-hw microkernel — ZERO Linux kernel, ZERO VM!
#
# Structured `connect` lets SixOS `infuse.nix` override individual capability routes
# (e.g. `svcs.sculpt-telegram.child.connect.nic.child.__assign = "wireguard_vpn";`).
{
  sculptTelegram,
  ramQuota ? "256M",
  capQuota ? 1000,
}:
{
  name = "sculpt-telegram";
  dependsOn = [
    "wm"
    "mesa-cpu"
    "system-clock"
    "recall-fs"
  ];
  goaPackages = [ sculptTelegram ];
  child = {
    name = "sculpt_telegram";
    pkg = sculptTelegram.pkgRef;
    ram = ramQuota;
    caps = capQuota;
    connect = {
      gui = {
        child = "wm";
      };
      "report shape" = {
        child = "wm";
      };
      "report clipboard" = {
        child = "wm";
      };
      "rom clipboard" = {
        child = "wm";
      };
      nic = {
        child = "network";
      };
      rtc = {
        child = "system_clock";
      };
      fs = {
        child = "default_fs_rw";
      };
      "rom mesa_gpu.lib.so" = {
        child = "mesa_cpu";
      };
    };
  };
}
