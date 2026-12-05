{ pkgs }:

with pkgs.lib; {
  # 需要复用的 Nix 函数写在这里，经 `(import ./. {}).lib` 取用。
}
