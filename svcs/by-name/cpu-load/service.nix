{
  ram ? null,
}:
{
  name = "cpu-load";
  dependsOn = [ "wm" ];
  child = {
    name = "cpu_load";
    pkg = "cpu_load_display";
    inherit ram;
    connect = {
      gui = {
        child = "wm";
      };
    };
  };
}
