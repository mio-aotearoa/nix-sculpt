{ }:
{
  name = "mesa-gears";
  dependsOn = [
    "wm"
    "mesa-cpu"
    "black-hole"
  ];
  child = {
    name = "mesa_gears";
    pkg = "mesa_gears";
    connect = {
      gui = {
        child = "wm";
      };
      gpu = {
        child = "black_hole";
      };
      "rom mesa_gpu.lib.so" = {
        child = "mesa_cpu";
      };
    };
  };
}
