{
  description = "Mioha's personal Nix package collection (NUR-style layout)";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;

      forAllSystems = lib.genAttrs lib.systems.flakeExposed;

      # 本仓库含 unfree 包（codearts-agent），自建实例需放行；
      # 通过 overlays.default 使用的消费者，仍由各自的 nixpkgs.config 决定。
      pkgsFor = system: import nixpkgs { inherit system; config.allowUnfree = true; };
    in
    {
      # nixpkgs.overlays = [ inputs.nix-packages.overlays.default ];
      overlays.default = import ./overlay.nix;

      # Home Manager: modules = [ inputs.nix-packages.homeModules.default ];
      homeModules = import ./home-modules;
      homeManagerModules = self.homeModules;

      # NixOS: modules = [ inputs.nix-packages.nixosModules.default ];
      nixosModules = import ./nixos-modules;

      # 全部包的完整属性集（等价于 `nix-build . -A <name>`）
      legacyPackages = forAllSystems (system: import ./default.nix { pkgs = pkgsFor system; });

      # 只保留 derivation，便于 `nix build .#<name>` 和 flake 展示
      packages = forAllSystems (
        system: lib.filterAttrs (_: v: lib.isDerivation v) self.legacyPackages.${system}
      );
    };
}
