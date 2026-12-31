# Native upstream Nix 2.35 package manager running directly on Sculpt OS (x86_64-genode)
# ZERO Linux kernel, ZERO VM — connects to Sculpt's native GUI terminal, DHCP TCP/IP stack,
# RTC clock, and persistent `/nix` filesystem via structured Genode capabilities.
{
  nixGenode,
  ramQuota ? "512M",
  capQuota ? 1000,
}:
{
  name = "nix";
  dependsOn = [
    "nix-terminal"
    "system-clock"
    "recall-fs"
  ];
  goaPackages = [ nixGenode ];
  child = {
    name = "nix";
    pkg = nixGenode.pkgRef;
    ram = ramQuota;
    caps = capQuota;
    connect = {
      terminal = {
        child = "nix_terminal";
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
    };
  };
}
