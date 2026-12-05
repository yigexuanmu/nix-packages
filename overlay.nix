# 只把本仓库的包叠到 nixpkgs 上，不引入任何 namespace：
#     nixpkgs.overlays = [ inputs.nix-packages.overlays.default ];
#
# 注意：这样会覆盖 nixpkgs 里的同名属性（目前四个名字都不与 nixpkgs 冲突）。
self: super:
let
  isReserved =
    n:
    n == "lib"
    || n == "overlays"
    || n == "nixosModules"
    || n == "homeModules"
    || n == "homeManagerModules"
    || n == "darwinModules"
    || n == "flakeModules";

  nurAttrs = import ./default.nix { pkgs = super; };

  names = builtins.filter (n: !isReserved n) (builtins.attrNames nurAttrs);
in
builtins.listToAttrs (
  map (n: {
    name = n;
    value = nurAttrs.${n};
  }) names
)
