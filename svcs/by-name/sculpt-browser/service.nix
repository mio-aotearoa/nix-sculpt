# Native Qt 6.8.3 + litehtml 0.10 (HTML5/CSS3) + QuickJS-NG 0.18.0 (ES2023) + libcurl/OpenSSL Web Browser
# Runs directly on Genode's base-hw microkernel — ZERO Linux kernel, ZERO VM!
#
# Structured `connect` lets SixOS `infuse.nix` override individual capability routes
# (e.g. `svcs.sculpt-browser.child.connect.nic.child.__assign = "wireguard_vpn";`).
{
  sculptBrowser,
  ramQuota ? "256M",
  capQuota ? 1000,
}:
{
  name = "sculpt-browser";
  dependsOn = [
    "wm"
    "mesa-cpu"
    "system-clock"
    "recall-fs"
  ];
  goaPackages = [ sculptBrowser ];
  child = {
    name = "sculpt_browser";
    pkg = sculptBrowser.pkgRef;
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
