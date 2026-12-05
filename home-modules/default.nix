# Home Manager 模块清单（与 NUR 的 homeModules 约定一致），key 即模块名。
{
  # 把本仓库的包挂到 HM 的 pkgs 上
  default = import ./packages.nix;
}
