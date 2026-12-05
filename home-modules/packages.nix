# 把本仓库的包挂到 Home Manager 的 pkgs 上，和 NUR 的 homeManagerModules 一个思路：
#
#     modules = [ inputs.nix-packages.homeModules.default ];
#     # 之后 pkgs.clash-party / pkgs.codearts-agent / ... 直接可用
#
# 只在 Home Manager 自己构造 pkgs 时生效（它会应用 nixpkgs.overlays）。
# 如果调用方把 pkgs 传进来并被当作最终实例、overlay 被忽略，就改用：
#
#     inputs.nix-packages.packages.${pkgs.stdenv.hostPlatform.system}.<name>
{ ... }:
{
  nixpkgs.overlays = [ (import ../overlay.nix) ];
}
