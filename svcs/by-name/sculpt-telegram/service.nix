# Native Qt 6.8.3 + official TDLib 1.8.72 Telegram Desktop client for Sculpt OS
# Runs directly on Genode's base-hw microkernel — ZERO Linux kernel, ZERO VM!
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
    "recall-fs"
  ];
  goaPackages = [ sculptTelegram ];
  child = {
    name = "sculpt_telegram";
    pkg = "nixsculpt/pkg/sculpt_telegram/0.1.0";
    ram = ramQuota;
    caps = capQuota;
    rawBody = ''
      + connect
        + gui | + child wm
        + fs  | + child default_fs_rw
        + rom mesa_gpu.lib.so | + child mesa_cpu
    '';
  };
}
