{
  description = "My declarative Sculpt OS 26.10 desktop built with nix-sculpt";

  inputs = {
    nix-sculpt.url = "github:mio-aotearoa/nix-sculpt";
  };

  outputs =
    { self, nix-sculpt }:
    let
      system = "x86_64-linux";
      sculptLib = nix-sculpt.lib.${system};
    in
    {
      sculptTargets.desktop = sculptLib.mkSculptTarget {
        infusions = [ (import ./target.nix) ];
      };

      packages.${system}.default = self.sculptTargets.desktop.image;
    };
}
