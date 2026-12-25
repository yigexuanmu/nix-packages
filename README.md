# nix-packages

Mioha 的个人 Nix 包仓库，布局参考 [NUR](https://github.com/nix-community/NUR) 与
[nur-packages-template](https://github.com/nix-community/nur-packages-template)：
每个 `pkgs/<name>/default.nix` 就是一个包，属性名等于目录名，`flake.nix`
把整组包同时以 overlay、`packages`、`legacyPackages` 三种形式暴露出来，
另外提供 NUR 同款的 `homeModules`（Home Manager 侧用）与 `nixosModules`（NixOS 侧用）。

## 包含的包

| 属性 | 说明 | 许可 |
| --- | --- | --- |
| `harmonyos-sans` | 华为 HarmonyOS Sans 字体 | free（华为字体协议） |
| `clash-party` | Clash Party（mihomo 图形客户端）deb 重打包 | GPL-3.0 |
| `codearts-agent` | 华为 CodeArts Agent（VS Code 系 IDE）deb 重打包 | unfree |
| `waywallen-layer-shell` | waywallen-display 的 layer-shell 预编译二进制 | 未标注 |
| `photocraft` | PhotoCraft 图像编辑器（官方 release 二进制） | MIT OR Apache-2.0 |
| `filmcraft` | FilmCraft 非线性视频编辑器（官方 release 二进制） | MIT OR Apache-2.0 |
| `key2touch` | 把键盘 / 手柄映射为触屏操作（Wayland / Waydroid，GTK4 应用） | GPL-3.0-or-later |
| `litemiyu` | LiteMiyu 终端 Agent Harness（官方 release 静态二进制） | AGPL-3.0 |
| `bakaxl` | BakaXL 4 Minecraft 启动器（官方 Linux deb 重打包，附 jdk8/17/21/25） | unfree |

`key2touch` 还需要系统的 uinput 权限才能创建虚拟触摸屏，NixOS 上这样启用它自带的
udev 规则与内核模块（并把用户加入 `input` 组）：

```nix
services.udev.packages = [ inputs.nix-packages.packages.${pkgs.stdenv.hostPlatform.system}.key2touch ];
boot.kernelModules = [ "uinput" ];
users.users.<name>.extraGroups = [ "input" ];
```

`litemiyu` 是单文件静态二进制，不依赖任何共享库；随包的 `web` 联网工具已经通过
wrapper 把 `curl` 放进 `PATH`，装好即可直接运行。

`bakaxl` 的启动器本身不带 Java，但会从 `JAVA_HOME` 和 `PATH` 中扫描可用的 Java。
wrapper 参考 prismlauncher，把 `jdks`（默认 `jdk25 jdk21 jdk17 jdk8`）一起放进
`PATH`，不同版本的 Minecraft 都能在启动器里选到对应 JDK；需要裁剪时用
`pkgs.bakaxl.override { jdks = [ pkgs.jdk21 pkgs.jdk17 ]; }`。

`clash-party` 在 NixOS 上开启 TUN 需要它的 privileged helper 做完「内核授权」。
上游的 `clash-party-helper install` 会往 `/etc/systemd/system` 写单元，而 NixOS
该目录只读，必然失败。导入本仓库的 `nixosModules.default` 并启用模块即可由 NixOS
声明式地准备好 helper、sidecar core、逐字节匹配的 systemd 单元与 socket：

```nix
imports = [ inputs.nix-packages.nixosModules.default ];
services.clash-party-helper.enable = true;
# 有多个普通用户时需显式指定使用者（默认取唯一的 isNormalUser）：
# services.clash-party-helper.owner = "mioha";
```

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

### Home Manager

仓库提供 `homeModules.default`（别名 `homeManagerModules.default`，与 NUR 一致），
它就是帮你把上面那行 overlay 接上：

```nix
homeManagerConfiguration {
  modules = [
    inputs.nix-packages.homeModules.default
    # ...
  ];
  # 之后 pkgs.clash-party / pkgs.codearts-agent / ... 在 HM 侧同样可用
}
```

它只在 Home Manager 自己构造 `pkgs` 时生效（HM 会应用 `nixpkgs.overlays`）。
如果你把 `pkgs` 传进去且 overlay 被忽略（`pkgs.path` 不是你想要的那个 nixpkgs 时就是这种情况），
改用下面的单包形式。

### 只取单个包（不接 overlay）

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

## 给 AI 的约定

新增或修改包时，按上面的 1–4 步写 `pkgs/<name>/default.nix`（`callPackage` 参数注入、
源用 `fetchurl`/`fetchFromGitHub` 带 hash、`meta` 写全、`sourceProvenance` 标清二进制、
`nix build .#<name>` 验证通过），同时把这行包名补进上面「包含的包」表格，然后
`git add -A && git commit && git push` 到 `main`；最后提醒用户在自己的配置仓库里
`nix flake update nix-packages` 并重建（否则消费端仍用旧 rev）。

## 说明

- 这里的表达式只做打包与安装路径修正，程序本体都来自各自上游的分发物。
- 各包保持上游许可证，见上表的「许可」列；本仓库自身的 Nix 表达式可自由取用。
- 本仓库不接入 CI 缓存，首次使用时会本地构建。
