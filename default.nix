# 仓库内容清单，不含 flake 也能用：
#     nix-build . -A clash-party
#     nix-instantiate --eval -E '(import ./. {}).clash-party.name'
#
# 约定：pkgs/<name>/default.nix 就是一个包，属性名 = 目录名。
# 下划线开头的目录不算包（可放共享源码 / 片段）。
# lib / overlays 是特殊属性，overlay.nix 会把它们排除，不会进 nixpkgs。
{ pkgs ? import <nixpkgs> { } }:

let
  inherit (pkgs) lib;

  isPackageDir =
    name: type:
    type == "directory" && !(lib.hasPrefix "_" name);

  packageNames = builtins.attrNames (lib.filterAttrs isPackageDir (builtins.readDir ./pkgs));

  packages = lib.genAttrs packageNames (
    name: pkgs.callPackage (./pkgs + "/${name}") { }
  );
in
packages
// {
  lib = import ./lib { inherit pkgs; };

  overlays = import ./overlays;
}
