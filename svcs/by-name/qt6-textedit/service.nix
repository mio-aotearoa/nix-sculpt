# Native Qt 6.8.3 Rich Text Editor desktop app built 100% from source for Sculpt OS 26.10.1
{
  ramQuota ? "96M",
  capQuota ? 500,
}:
{
  name = "qt6-textedit";
  dependsOn = [
    "wm"
    "mesa-cpu"
    "recall-fs"
  ];
  child = {
    name = "qt6_textedit";
    pkg = "qt6_textedit";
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
      fs = {
        child = "default_fs_rw";
      };
      "rom mesa_gpu.lib.so" = {
        child = "mesa_cpu";
      };
    };
  };
}
