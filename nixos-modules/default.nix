# NixOS 模块清单（与 NUR 的 nixosModules 约定一致），key 即模块名。
{
  default = import ./clash-party.nix;
  clash-party = import ./clash-party.nix;
}
