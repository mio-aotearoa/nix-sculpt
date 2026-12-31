# Dedicated native Sculpt OS GUI terminal window for interactive Nix CLI / REPL
{
  width ? 800,
  height ? 520,
  ram ? "8M",
  caps ? 120,
}:
{
  name = "nix-terminal";
  dependsOn = [ "wm" ];
  child = {
    name = "nix_terminal";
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
                  fg = "#1d263b";
                };
              }
              {
                tag = "color";
                name = "8";
                attrs = {
                  fg = "#5277c3";
                };
              }
            ];
          }
        ];
      }
    ];
  };
}
