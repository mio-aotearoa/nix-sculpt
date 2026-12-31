{ }:
{
  name = "system-shell";
  dependsOn = [
    "wm"
    "recall-fs"
  ];
  options = [ "system_shell" ];
}
