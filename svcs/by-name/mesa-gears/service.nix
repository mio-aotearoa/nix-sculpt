{ }:
{
  name = "mesa-gears";
  dependsOn = [
    "wm"
    "mesa-cpu"
  ];
  child = {
    name = "mesa_gears";
    pkg = "mesa_gears";
    rawBody = ''
      + connect
        + gui | + child wm
        + gpu | + child mesa_cpu
        + rom mesa_gpu.lib.so | + child mesa_cpu
    '';
  };
}
