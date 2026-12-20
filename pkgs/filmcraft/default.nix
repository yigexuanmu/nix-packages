# FilmCraft —— 官方 release 预编译二进制的重打包
#
# 上游是纯 Rust 写的专业非线性视频编辑器（Cargo workspace，自带 H.264/HEVC/ProRes/AAC
# 编解码器），从源码构建依赖多、耗时长；官方每个稳定版都提供 Linux tar.gz，
# 目录已经接近 FHS（bin/{filmcraft,filmcraft-cli} + share/{applications,icons,metainfo,mime,doc}），
# 因此直接重打包分发物（与同作者的 photocraft 包同一套做法）。
#
# 动态依赖：
#   NEEDED：libasound / libgcc_s / libm / libc（glibc）
#   dlopen：libvulkan / libEGL / libGL / libX11 / libX11-xcb / libwayland-client /
#           libwayland-egl / libxkbcommon / libxkbcommon-x11 / libXcursor / libXi /
#           libdbus-1 / libva / libva-drm
# 用 autoPatchelfHook 的 runtimeDependencies 把上述库目录写进二进制 RPATH，
# 运行期 dlopen 才找得到（NixOS 没有系统 ld.so.cache）。
#
# GPU 合成走 wgpu（Vulkan）。NixOS 把驱动放在 /run/opengl-driver（addDriverRunpath.driverLink），
# Vulkan loader 的默认搜索路径不包含它，找不到 ICD 会退回 CPU 合成器。所以这里加一层
# wrapper，启动时把系统驱动目录的 share 子目录补进 XDG_DATA_DIRS（vulkan/icd.d 与
# glvnd/egl_vendor.d 都在那里），只在目录存在时追加且幂等。
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  desktop-file-utils,
  makeWrapper,
  alsa-lib,
  dbus,
  libGL,
  libva,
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
      # 取自官方 release 的 SHA256SUMS.txt（附 .asc 签名）
      sha256 = "899e882e0b09ecbb7f3903b3babc61e774fb9c517074e3f0c47afb1b91b9a172";
    };
    aarch64-linux = {
      suffix = "linux-aarch64";
      sha256 = "1d4904136260dc566dc7335a7d7f2c101ba52f455aca1e43f45c2651dc296432";
    };
    # 官方另发 riscv64 的 tar.gz 与 AppImage/deb/rpm/flatpak，需要时按上面的格式补。
  };

  system = stdenv.hostPlatform.system;
  srcInfo = sources.${system} or null;

  # 监听 dlopen 目标；NEEDED 里的 libgcc_s.so.1 由 stdenv.cc.cc.lib 提供
  runtimeDependencies = [
    alsa-lib # libasound.so.2（NEEDED）
    dbus # libdbus-1.so.3
    libGL # libEGL.so.1 / libGL.so.1（libglvnd）
    libva.out # libva.so.2 / libva-drm.so.2（VA-API 硬解，可选）
                       # 注意 libva 的默认输出是 dev（只有头文件），运行时库在 out
    vulkan-loader # libvulkan.so.1
    wayland # libwayland-client / libwayland-egl
    libxkbcommon # libxkbcommon / libxkbcommon-x11
    libx11 # libX11 / libX11-xcb
    libxcb
    libxcursor
    libxi
  ];
in
stdenv.mkDerivation rec {
  pname = "filmcraft";
  version = "0.21.1";

  # 用 if 而不是直接取表，是为了让不支持的平台仍能求值（flake 会对所有
  # flakeExposed 系统求 isDerivation），只在真正构建时才报错。
  src =
    if srcInfo == null then
      throw "filmcraft: 没有 ${system} 的官方构建产物（只有 Linux x86_64/aarch64 的 tar.gz）"
    else
      fetchurl {
        name = "filmcraft-${version}-${srcInfo.suffix}.tar.gz";
        url = "https://github.com/storytold/filmcraft/releases/download/v${version}/filmcraft-${version}-${srcInfo.suffix}.tar.gz";
        inherit (srcInfo) sha256;
      };

  sourceRoot = "filmcraft-${version}-${srcInfo.suffix}";

  nativeBuildInputs = [
    autoPatchelfHook
    desktop-file-utils # 安装时校验 desktop 文件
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

    runHook postInstall
  '';

  # 让 Vulkan/GLVND 能找到系统驱动：只在驱动目录真的存在时追加，
  # 幂等（重复启动不会叠加），且只 append 不抢占用户已有的 XDG_DATA_DIRS 顺序。
  # 非 NixOS 上没有 /run/opengl-driver，这段直接跳过，不会造成副作用。
  postFixup = ''
    for prog in filmcraft filmcraft-cli; do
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

    # 两个二进制自报版本：能跑起来就说明 ELF 解释器与 glibc 匹配，
    # 也顺带证明 wrapper 的 shell 片段没写坏
    versionOutput=$($out/bin/filmcraft --version)
    echo "$versionOutput"
    case "$versionOutput" in
      "filmcraft ${version}") ;;
      *) echo "版本号不符：$versionOutput" >&2; exit 1 ;;
    esac

    cliVersionOutput=$($out/bin/filmcraft-cli --version)
    echo "$cliVersionOutput"
    case "$cliVersionOutput" in
      "filmcraft-cli ${version}") ;;
      *) echo "CLI 版本号不符：$cliVersionOutput" >&2; exit 1 ;;
    esac

    desktop-file-validate $out/share/applications/ai.storyteller.filmcraft.desktop
    test -x $out/bin/filmcraft
    test -x $out/bin/filmcraft-cli
    test -f $out/share/icons/hicolor/scalable/apps/ai.storyteller.filmcraft.svg
    test -f $out/share/metainfo/ai.storyteller.filmcraft.metainfo.xml
    test -f $out/share/doc/filmcraft/LICENSE-APACHE
    test -f $out/share/doc/filmcraft/LICENSE-MIT

    # 驱动目录注入是 GPU 加速的前提，防止以后重构时被悄悄删掉
    for prog in filmcraft filmcraft-cli; do
      grep -q 'XDG_DATA_DIRS' "$out/bin/$prog" || {
        echo "$prog 缺少驱动目录注入" >&2
        exit 1
      }
      test -x "$out/bin/.$prog-wrapped"
    done

    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Open-source professional non-linear video editor written in pure Rust (official release build)";
    longDescription = ''
      FilmCraft 是纯 Rust 编写的开源专业非线性视频编辑器，支持剪辑、调色、音频混合、
      效果与关键帧、标题与字幕及自带编解码器；附带 filmcraft-cli（命令行工具与 MCP
      server）。此处重打包官方预编译产物，不经源码构建。
    '';
    homepage = "https://github.com/storytold/filmcraft";
    downloadPage = "https://github.com/storytold/filmcraft/releases";
    changelog = "https://github.com/storytold/filmcraft/releases/tag/v${version}";
    license = with licenses; [
      mit
      asl20
    ];
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "filmcraft";
  };
}
