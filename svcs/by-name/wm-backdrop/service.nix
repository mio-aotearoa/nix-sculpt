{
  fillColor ? "#223344",
  wallpaperAlpha ? 200,
  gridAlpha ? 200,
  logoAlpha ? 150,
}:
{
  name = "wm-backdrop";
  child = {
    name = "wm_backdrop";
    pkg = "sticks_blue_backdrop";
    priority = "bg";
    rawBody = ''
      + connect | + gui | + child gui | label: backdrop
      + config
        + libc
        + vfs
          + rom genode_logo.png
          + rom grid.png
          + rom sticks_blue.png
        + fill | color: ${fillColor}
        + image | png: sticks_blue.png | alpha: ${toString wallpaperAlpha} | scale: zoom | anchor: bottom_left
        + image | png: grid.png        | alpha: ${toString gridAlpha} | tiled: yes
        + image | png: genode_logo.png | alpha: ${toString logoAlpha} | anchor: bottom_right
                                         xpos: -20 | ypos: -20
    '';
  };
}
