# Dedicated native Sculpt OS GUI terminal window for interactive OpenZFS 2.4.5 CLI
{
  width ? 800,
  height ? 520,
  ram ? "8M",
  caps ? 120,
}:
{
  name = "zfs-terminal";
  dependsOn = [ "wm" ];
  child = {
    name = "zfs_terminal";
    binary = "terminal";
    inherit ram caps;
    provides = [ "terminal" ];
    connect = {
      gui = {
        child = "wm";
      };
      "fs font" = {
        child = "font";
      };
      "rom vfs.lib.so" = "parent";
      "rom terminal" = "parent";
    };
    children = [
      {
        tag = "config";
        children = [
          {
            tag = "initial";
            attrs = {
              inherit width height;
            };
          }
          {
            tag = "vfs";
            children = [
              {
                tag = "dir";
                name = "font";
                children = [
                  {
                    tag = "fs";
                    attrs = {
                      label = "font -> /";
                    };
                  }
                ];
              }
            ];
          }
          {
            tag = "palette";
            children = [
              {
                tag = "color";
                name = "0";
                attrs = {
                  fg = "#16242b";
                };
              }
              {
                tag = "color";
                name = "8";
                attrs = {
                  fg = "#2d9da6";
                };
              }
            ];
          }
        ];
      }
    ];
  };
}
