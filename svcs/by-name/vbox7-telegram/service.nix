# Capability-isolated VirtualBox 7 AppVM for running real upstream Telegram Desktop
# (and other Nixpkgs Linux desktop apps) on Sculpt OS 26.10.1.
#
# Pair with `nix build .#appvm-telegram` and copy `machine.vdi` + `machine.vbox7`
# to Sculpt's persistent `vm` filesystem (e.g. `/vm/telegram/`).
{
  childName ? "vbox7_telegram",
  ramQuota ? "2560M",
  capQuota ? 2500,
  vmFsLabel ? "vm",
  sharedFsLabel ? "shared",
}:
{
  name = "vbox7-telegram";
  dependsOn = [
    "wm"
    "mesa-cpu"
    "black-hole"
    "audio"
    "system-clock"
    "recall-fs"
  ];
  child = {
    name = childName;
    pkg = "vbox7";
    ram = ramQuota;
    caps = capQuota;
    connect = {
      rm = "parent";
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
      play = {
        child = "mixer";
      };
      record = {
        child = "mixer";
      };
      gpu = {
        child = "black_hole";
      };
      "rom mesa_gpu.lib.so" = {
        child = "mesa_cpu";
      };
      "fs ${vmFsLabel}" = {
        child = "default_fs_rw";
      };
      "fs ${sharedFsLabel}" = {
        child = "default_fs_rw";
      };
    };
  };
}
