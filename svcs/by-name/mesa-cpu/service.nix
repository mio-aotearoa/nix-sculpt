{ }:
{
  name = "mesa-cpu";
  child = {
    name = "mesa_cpu";
    pkg = "mesa_gpu-cpu";
    rawBody = ''
      + provides
        + gpu
        + rom mesa_gpu.lib.so
    '';
  };
}
