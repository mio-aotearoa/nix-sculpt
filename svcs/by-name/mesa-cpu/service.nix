{ }:
{
  name = "mesa-cpu";
  child = {
    name = "mesa_cpu";
    pkg = "mesa_gpu-cpu";
    connect = {
      rm = "parent";
    };
    provides = [ "rom mesa_gpu.lib.so" ];
  };
}
