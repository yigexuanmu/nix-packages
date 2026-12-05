# nix-packages

Mioha 的个人 Nix 包仓库，布局参考 [NUR](https://github.com/nix-community/NUR) 与
[nur-packages-template](https://github.com/nix-community/nur-packages-template)：
每个 `pkgs/<name>/default.nix` 就是一个包，属性名等于目录名，`flake.nix`
把整组包同时以 overlay、`packages`、`legacyPackages` 三种形式暴露出来。

## 包含的包

| 属性 | 说明 | 许可 |
| --- | --- | --- |
| `harmonyos-sans` | 华为 HarmonyOS Sans 字体 | free（华为字体协议） |
| `clash-party` | Clash Party（mihomo 图形客户端）deb 重打包 | GPL-3.0 |
| `codearts-agent` | 华为 CodeArts Agent（VS Code 系 IDE）deb 重打包 | unfree |
| `waywallen-layer-shell` | waywallen-display 的 layer-shell 预编译二进制 | 未标注 |

## 用法

### 作为 flake input（推荐）

```nix
{
  inputs = {
    nix-packages = {
      url = "github:yigexuanmu/nix-packages";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # 整组包叠到 nixpkgs 上：pkgs.harmonyos-sans / pkgs.clash-party / ...
  nixpkgs.overlays = [ inputs.nix-packages.overlays.default ];
}
```

不想要 overlay、只想取单个包时（Home Manager 侧常这么用，因为它的 `pkgs`
可能没有加载 overlay）：

```nix
inputs.nix-packages.packages.${pkgs.stdenv.hostPlatform.system}.clash-party
```

`codearts-agent` 是 unfree 包，用这种方式取用时，取用方的 nixpkgs 需要
`nixpkgs.config.allowUnfree = true`。

### 直接构建

```bash
nix build github:yigexuanmu/nix-packages#clash-party
nix build github:yigexuanmu/nix-packages#codearts-agent
nix eval --raw github:yigexuanmu/nix-packages#legacyPackages.x86_64-linux.harmonyos-sans.name
```

### 不用 flake（legacy）

```bash
nix-build -A clash-party                      # 在仓库目录里
nix-instantiate --eval -E '(import /path/to/nix-packages {}).clash-party.name'
```

非 flake 用法不会自动放行 unfree 包，需要自己传
`--arg pkgs 'import <nixpkgs> { config.allowUnfree = true; }'`。

## 加一个包

1. 建目录 `pkgs/<name>/default.nix`，函数参数用 `callPackage` 自动注入；
2. 需要固定源时优先 `fetchurl` / `fetchFromGitHub` 带 hash，不要 `builtins.fetchTarball`；
3. `meta` 至少写 `description`、`license`、`platforms`，二进制包补
   `sourceProvenance = [ sourceTypes.binaryNativeCode ]`；
4. `nix build .#<name>` 验证，然后 `nix fmt`（若本地有 nixfmt）。

目录名以下划线开头不会被当作包，可以放共享源码或片段。

## 说明

- 这里的表达式只做打包与安装路径修正，程序本体都来自各自上游的分发物。
- 各包保持上游许可证，见上表的「许可」列；本仓库自身的 Nix 表达式可自由取用。
- 本仓库不接入 CI 缓存，首次使用时会本地构建。
