{
  fillColor ? "#223344",
  wallpaperAlpha ? 200,
  gridAlpha ? 200,
  logoAlpha ? 150,
}:
{
  name = "wm-backdrop";
  dependsOn = [ "wm" ];
  child = {
    name = "wm_backdrop";
    pkg = "sticks_blue_backdrop";
    priority = "bg";
    connect = {
      gui = {
        child = "gui";
        label = "backdrop";
      };
    };
    children = [
      {
        tag = "config";
        children = [
          { tag = "libc"; }
          {
            tag = "vfs";
            children = [
              {
                tag = "rom";
                name = "genode_logo.png";
              }
              {
                tag = "rom";
                name = "grid.png";
              }
              {
                tag = "rom";
                name = "sticks_blue.png";
              }
            ];
          }
          {
            tag = "fill";
            attrs = {
              color = fillColor;
            };
          }
          {
            tag = "image";
            attrs = {
              png = "sticks_blue.png";
              alpha = wallpaperAlpha;
              scale = "zoom";
              anchor = "bottom_left";
            };
          }
          {
            tag = "image";
            attrs = {
              png = "grid.png";
              alpha = gridAlpha;
              tiled = true;
            };
          }
          {
            tag = "image";
            attrs = {
              png = "genode_logo.png";
              alpha = logoAlpha;
              anchor = "bottom_right";
              xpos = -20;
              ypos = -20;
            };
          }
        ];
      }
    ];
  };
}
