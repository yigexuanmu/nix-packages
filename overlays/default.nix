{
  # 需要以 overlay 形式分发的东西（例如覆盖 nixpkgs 里已有包的修补）写在这里，
  # 消费方式：`nixpkgs.overlays = [ inputs.nix-packages.overlays.<name> ];`
  #
  # my-override = final: prev: { ... };
}
