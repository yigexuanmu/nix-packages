# PhotoCraft —— 官方 release 预编译二进制的重打包
#
# 上游是纯 Rust 项目（cargo workspace，craft-libs 等依赖被固定到具体 commit），
# 从源码构建需要跟进这些 Git 依赖，代价高且易碎；官方每个版本都提供 Linux
# tar.gz，目录已经接近 FHS（bin/{photocraft,photocraft-cli} + share/{applications,
# icons,metainfo,mime,man,doc,补全}），因此直接重打包分发物。
#
# 二进制只 NEEDED libc/libm/libgcc_s（最高要求 glibc 2.35），图形栈全程 dlopen：
# libvulkan / libEGL / libX11 / libX11-xcb / libwayland-client / libxkbcommon /
# libXcursor / libXi / libdbus-1。这些库必须能被 dlopen 找到，而 dlopen 沿调用方
# 的 DT_RUNPATH 查找，所以用 autoPatchelfHook 的 runtimeDependencies 把库目录
# 写进二进制 RPATH 即可，不需要靠 LD_LIBRARY_PATH 兜底。
#
# 但光能加载 libvulkan.so.1 还不够：loader 还得找到 ICD 清单。vulkan-loader 只搜
# $XDG_DATA_DIRS/*/vulkan/icd.d、/etc/vulkan/icd.d、~/.local/share/vulkan/icd.d，
# 而 NixOS 把驱动放在 /run/opengl-driver（addDriverRunpath.driverLink）——
# 不在上面的列表里。找不到 ICD 时 wgpu 连 adapter 都拿不到，再被上游的
# --safe-gpu 重试降级成 CPU 合成器：看起来能跑，其实硬件加速没生效。
# 所以这里加一层 wrapper，启动时把系统驱动目录补进 XDG_DATA_DIRS
# （同一路径下的 glvnd/egl_vendor.d 也一并被 libglvnd 认到）。
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  desktop-file-utils,
  makeWrapper,
  dbus,
  libGL,
  wayland,
  libxkbcommon,
  libx11,
  libxcb,
  libxcursor,
  libxi,
  vulkan-loader,
  # NixOS 的驱动目录；写成带默认值的参数，是为了消费者用较旧的 nixpkgs
  # （没有 addDriverRunpath 这个属性）时仍能求值。
  addDriverRunpath ? {
    driverLink = "/run/opengl-driver";
  },
}:

let
  sources = {
    x86_64-linux = {
      suffix = "linux-x86_64";
      # 取自官方 release 的 SHA256SUMS.txt（附 .asc 签名），与本地下载实测一致
      sha256 = "4383aef67a07cc370ad250a6ed60015205d3e6c463faf3ff4b0f67b8178ccfc8";
    };
    aarch64-linux = {
      suffix = "linux-aarch64";
      sha256 = "fcc81c38ae62c72fa9f4fd1ec3d18396493ba261662792d6995cc35905ce71d2";
    };
    # 官方另发 riscv64 的 deb/rpm/tar.gz 与 freebsd 的 tar.gz，需要时按上面的格式补。
  };

  system = stdenv.hostPlatform.system;
  srcInfo = sources.${system} or null;

  # 监听 dlopen 目标；NEEDED 里的 libgcc_s.so.1 由 stdenv.cc.cc.lib 提供
  runtimeDependencies = [
    dbus # libdbus-1.so.3
    libGL # libEGL.so.1（libglvnd）
    vulkan-loader # libvulkan.so.1；nixpkgs 版已 patch 成会找 /run/opengl-driver 下的 ICD
    wayland # libwayland-client / libwayland-egl
    libxkbcommon # libxkbcommon / libxkbcommon-x11
    libx11 # libX11 / libX11-xcb
    libxcb
    libxcursor
    libxi
  ];
in
stdenv.mkDerivation rec {
  pname = "photocraft";
  version = "0.23.1";

  # 用 if 而不是直接取表，是为了让不支持的平台仍能求值（flake 会对所有
  # flakeExposed 系统求 isDerivation），只在真正构建时才报错。
  src =
    if srcInfo == null then
      throw "photocraft: 没有 ${system} 的官方构建产物（只有 Linux x86_64/aarch64 的 tar.gz）"
    else
      fetchurl {
        name = "photocraft-${version}-${srcInfo.suffix}.tar.gz";
        url = "https://github.com/storytold/photocraft/releases/download/v${version}/photocraft-${version}-${srcInfo.suffix}.tar.gz";
        inherit (srcInfo) sha256;
      };

  sourceRoot = "photocraft-${version}-${srcInfo.suffix}";

  nativeBuildInputs = [
    autoPatchelfHook
    desktop-file-utils # 安装时校验 desktop 文件并生成 mimeinfo 缓存
    makeWrapper
  ];

  buildInputs = runtimeDependencies ++ [ stdenv.cc.cc.lib ];

  inherit runtimeDependencies;

  # 上游产物已 strip 过
  dontStrip = true;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out
    cp -a bin share $out/

    # 上游 desktop 文件是从 AppImage 里抽的：删掉只对 AppImage 集成器有意义的
    # X-AppImage-Integrate 键和那两条 AppRun/AppImage 注释（留着会变成孤立注释）
    desktopFile=$out/share/applications/ai.storyteller.photocraft.desktop
    sed -i -e '/^X-AppImage-/d' -e '/^# .*App\(Run\|Image\)/d' "$desktopFile"

    runHook postInstall
  '';

  # 让 Vulkan/GLVND 能找到系统驱动：只在驱动目录真的存在时追加，
  # 幂等（重复启动不会叠加），且只 append 不抢占用户已有的 XDG_DATA_DIRS 顺序。
  # 非 NixOS 上没有 /run/opengl-driver，这段直接跳过，不会造成副作用。
  postFixup = ''
    for prog in photocraft photocraft-cli; do
      wrapProgram "$out/bin/$prog" --run '
        driverShare="${addDriverRunpath.driverLink}/share"
        if [ -d "$driverShare/vulkan/icd.d" ]; then
          case ":''${XDG_DATA_DIRS:-}:" in
            *":$driverShare:"*) ;;
            *) export XDG_DATA_DIRS="''${XDG_DATA_DIRS:+$XDG_DATA_DIRS:}$driverShare" ;;
          esac
        fi
      '
    done
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    # 二进制自报版本：能跑起来就说明 ELF 解释器与 glibc 匹配，
    # 也顺带证明 wrapper 的 shell 片段没写坏
    versionOutput=$($out/bin/photocraft-cli --version)
    echo "$versionOutput"
    case "$versionOutput" in
      "photocraft-cli ${version} "*) ;;
      *) echo "版本号不符：$versionOutput" >&2; exit 1 ;;
    esac

    $out/bin/photocraft --version
    desktop-file-validate $out/share/applications/ai.storyteller.photocraft.desktop
    test -x $out/bin/photocraft
    test -f $out/share/icons/hicolor/scalable/apps/ai.storyteller.photocraft.svg

    # 驱动目录注入是 GPU 加速的前提，防止以后重构时被悄悄删掉
    for prog in photocraft photocraft-cli; do
      grep -q 'XDG_DATA_DIRS' "$out/bin/$prog" || {
        echo "$prog 缺少驱动目录注入" >&2
        exit 1
      }
      test -x "$out/bin/.$prog-wrapped"
    done

    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Native image editor for layered PSD documents (official release build)";
    longDescription = ''
      PhotoCraft 是用 Rust 写的原生图像编辑器（Photoshop 的洁净室重实现），支持图层、
      蒙版、调整图层、图层样式、文字与笔刷，可读写分层 PSD/PSB；附带 photocraft-cli
      （headless 批处理与 MCP server）。此处重打包官方预编译产物，不经源码构建。
    '';
    homepage = "https://github.com/storytold/photocraft";
    downloadPage = "https://github.com/storytold/photocraft/releases";
    changelog = "https://github.com/storytold/photocraft/releases/tag/v${version}";
    license = with licenses; [
      mit
      asl20
    ];
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "photocraft";
  };
}
