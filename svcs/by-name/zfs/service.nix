# Native upstream OpenZFS 2.4.5 (libzpool + zfs_sculpt) running directly on Sculpt OS (x86_64-genode)
# ZERO Linux kernel, ZERO VM — connects to Sculpt's native GUI terminal, RTC clock,
# and persistent `/zfs` storage via structured Genode capabilities.
{
  zfsGenode,
  ramQuota ? "256M",
  capQuota ? 1000,
}:
{
  name = "zfs";
  dependsOn = [
    "zfs-terminal"
    "system-clock"
    "recall-fs"
  ];
  goaPackages = [ zfsGenode ];
  child = {
    name = "zfs";
    pkg = zfsGenode.pkgRef;
    ram = ramQuota;
    caps = capQuota;
    connect = {
      terminal = {
        child = "zfs_terminal";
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
