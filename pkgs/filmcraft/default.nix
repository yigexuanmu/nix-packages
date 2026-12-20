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
# 导出硬件编码（NVENC）是运行时 dlopen("libnvidia-encode.so.1") 等驱动库；glibc 的
# ld.so.cache 在 NixOS 上不存在，驱动库只在 /run/opengl-driver/lib，所以还把这个目录
# 追加进两个二进制的 RUNPATH，否则导出只能退回 CPU 编码器。
# 另外，上游字库只扫描几个固定目录（/usr/share/fonts、/usr/local/share/fonts、
# ~/.local/share/fonts、~/.fonts），不走 fontconfig。NixOS 上没有 /usr/share/fonts，
# 系统/用户字体都在 /nix/store 里，所以字体列表只能看到 ~/.local/share/fonts 和内置字体。
# 启动器用 fc-list 把 fontconfig 认识的所有字体软链到 ~/.fonts/.filmcraft-system-fonts
# （只链字体文件，因为上游不会跟进目录软链）。不能改用 bwrap 挂载 /usr/share/fonts：
# 非特权用户命名空间里的 bind 挂载会被加上 nodev，导致 /dev/dri 与 /dev/nvidia* 不可用，
# FilmCraft 会退化到 llvmpipe CPU 渲染。~/.fonts 是上游本来就会扫描的目录，且 NixOS
# 默认 fontconfig 不扫描它，不会带来重复条目。
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  desktop-file-utils,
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
  coreutils,
  fontconfig,
  patchelf,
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
  ];

  buildInputs = runtimeDependencies ++ [
    stdenv.cc.cc.lib
    coreutils
    fontconfig
  ];

  inherit runtimeDependencies;

  # 追加到 autoPatchelfHook 生成的 RUNPATH 末尾：上游在运行时
  # dlopen("libnvidia-encode.so.1") / ("libcuda.so.1") / ("libnvcuvid.so.1")，
  # NixOS 没有 /etc/ld.so.cache，驱动库只在 /run/opengl-driver/lib；不在 RUNPATH
  # 里时 dlopen 失败，导出会报 “no NVIDIA encoder driver” 并退回 CPU 软编码。
  # （等价于 NixOS 的 addDriverRunpath，不能放 postFixup：autoPatchelf 会覆盖 RPATH。）
  appendRunpaths = [ "${addDriverRunpath.driverLink}/lib" ];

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

  # 两个程序共用同一个启动器：
  #   1. 把系统驱动目录的 share 子目录补进 XDG_DATA_DIRS（Vulkan/GLVND 找 ICD 用）；
  #   2. NixOS 上 /usr/share/fonts 不存在时，用 fc-list 在 ~/.fonts/.filmcraft-system-fonts
  #      生成按扩展名过滤的字体软链目录（列表不变直接复用），让程序能列出 fontconfig
  #      认识的全部字体。不建命名空间挂载，避免 nodev 屏蔽 GPU 设备节点。
  postFixup = ''
    for prog in filmcraft filmcraft-cli; do
      mv "$out/bin/$prog" "$out/bin/.$prog-real"
    done

    mkdir -p "$out/libexec"
    cat > "$out/libexec/filmcraft-launch" <<'EOF'
#!${stdenv.shell}
# FilmCraft 启动器：GPU 驱动目录 + 字体目录可见性（见 nix 包内注释）。
set -u

real="$1"
shift

driverShare="${addDriverRunpath.driverLink}/share"
if [ -d "$driverShare/vulkan/icd.d" ]; then
  case ":''${XDG_DATA_DIRS:-}:" in
    *":$driverShare:"*) ;;
    *) export XDG_DATA_DIRS="''${XDG_DATA_DIRS:+$XDG_DATA_DIRS:}$driverShare" ;;
  esac
fi

# 普通发行版已有 /usr/share/fonts，程序自己能扫描；直接启动。
if [ -d /usr/share/fonts ] || [ -z "''${HOME:-}" ]; then
  exec "$real" "$@"
fi

export PATH="${coreutils}/bin:$PATH"
cache_home="''${XDG_CACHE_HOME:-$HOME/.cache}"
font_cache="$cache_home/filmcraft/system-fonts"
list="$font_cache/list.txt"
fonts_target="$HOME/.fonts/.filmcraft-system-fonts"

if mkdir -p "$font_cache" 2>/dev/null; then
  tmp_list="$(mktemp "$font_cache/.list.XXXXXX" 2>/dev/null)" || tmp_list=""
  if [ -n "$tmp_list" ]; then
    "${fontconfig}/bin/fc-list" --format '%{file}\n' 2>/dev/null | LC_ALL=C sort -u > "$tmp_list" || true
    if [ -s "$tmp_list" ]; then
      if [ ! -d "$fonts_target" ] || [ ! -f "$list" ] || ! cmp -s "$tmp_list" "$list"; then
        mkdir -p "$HOME/.fonts" 2>/dev/null || true
        tmp_dir="$(mktemp -d "$HOME/.fonts/.filmcraft-fonts.XXXXXX" 2>/dev/null)" || tmp_dir=""
        if [ -n "$tmp_dir" ]; then
          n=0
          while IFS= read -r f; do
            case "$f" in
              *.ttf|*.TTF|*.otf|*.OTF|*.ttc|*.TTC|*.otc|*.OTC)
                if [ -f "$f" ]; then
                  n=$((n + 1))
                  ext="''${f##*.}"
                  ln -s "$f" "$tmp_dir/$(printf '%05d.%s' "$n" "$ext")"
                fi
                ;;
            esac
          done < "$tmp_list"
          if [ "$n" -gt 0 ]; then
            rm -rf "$fonts_target"
            mv "$tmp_dir" "$fonts_target"
            cat "$tmp_list" > "$list"
          else
            rm -rf "$tmp_dir"
          fi
        fi
      fi
    fi
    rm -f "$tmp_list"
  fi
fi

exec "$real" "$@"
EOF
    chmod +x "$out/libexec/filmcraft-launch"

    for prog in filmcraft filmcraft-cli; do
      cat > "$out/bin/$prog" <<EOF
#!${stdenv.shell}
exec "$out/libexec/filmcraft-launch" "$out/bin/.$prog-real" "\$@"
EOF
      chmod +x "$out/bin/$prog"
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

    # 驱动目录注入与字体目录包装是运行的前提，防止以后重构时被悄悄删掉
    for prog in filmcraft filmcraft-cli; do
      test -x "$out/bin/$prog"
      test -x "$out/bin/.$prog-real"
    done
    grep -q 'XDG_DATA_DIRS' "$out/libexec/filmcraft-launch"
    grep -q 'fc-list' "$out/libexec/filmcraft-launch"
    grep -q 'filmcraft-system-fonts' "$out/libexec/filmcraft-launch"
    ! grep -q 'bwrap' "$out/libexec/filmcraft-launch"

    # 驱动库目录必须在 RUNPATH 里，否则 NVENC 的 dlopen("libnvidia-encode.so.1") 会失败
    for prog in filmcraft filmcraft-cli; do
      case "$(${patchelf}/bin/patchelf --print-rpath "$out/bin/.$prog-real")" in
        *"${addDriverRunpath.driverLink}/lib"*) ;;
        *) echo "$prog 的 RUNPATH 缺少驱动目录，NVENC 将不可用" >&2; exit 1 ;;
      esac
    done
    test -x "$out/libexec/filmcraft-launch"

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
