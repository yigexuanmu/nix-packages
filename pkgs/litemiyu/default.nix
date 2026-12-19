# LiteMiyu —— 官方 release 预编译二进制的重打包
#
# 上游是 Rust 写的终端 Agent Harness，整个程序是一个全静态链接的 ELF
# （readelf 无动态段），不依赖任何共享库，因此不需要 autoPatchelfHook / 解释器修正。
# 每个 release 提供 Linux x86_64 / aarch64 / loongarch64 的 tar.gz；nixpkgs
# 目前没有 loongarch64-linux，故只打包 x86_64-linux 与 aarch64-linux。
#
# 压缩包里有三个东西：
#   - litemiyu：主程序，单文件静态可执行
#   - tools/web：随程序分发的联网工具（POSIX sh 脚本，运行时需要 curl）
#   - LICENSE / THIRD-PARTY-LICENSES.txt
#
# 程序按自己的位置找 tools/web：系统包把主程序装在 /usr/bin/litemiyu，
# 把工具装在 /usr/share/litemiyu/tools/web；这里照搬为
# $out/bin/litemiyu -> $out/share/litemiyu/tools/web（互为 ../ 关系）。
# tools/web 用 makeWrapper 把 curl 放进 PATH，避免用户环境里没有 curl 时
# 联网工具直接报 "curl is not installed"。
{
  lib,
  stdenv,
  fetchurl,
  makeWrapper,
  curl,
}:

let
  sources = {
    x86_64-linux = {
      suffix = "linux-x86_64";
      sha256 = "a1c026f86332d80f9359a098a8af002563297eb84aaa317bd2754529daa17079";
    };
    aarch64-linux = {
      suffix = "linux-aarch64";
      sha256 = "928047844edc41bce90c70d50c2a6915f419aecbe6ec7f44fdcf9268ad510627";
    };
    # 上游另有 loongarch64 的 tar.gz，但 nixpkgs / NixOS 目前没有
    # loongarch64-linux 平台，这里不收录；官方另有 macOS aarch64 /
    # Android(Termux) 的产物，也仅收 Linux。
  };

  system = stdenv.hostPlatform.system;
  srcInfo = sources.${system} or null;
in
stdenv.mkDerivation rec {
  pname = "litemiyu";
  version = "2026.12.3";

  # 哈希取自官方 release 的 SHA256SUMS（与本地下载实测一致）。
  # 用 if 而不是直接取表，让不支持的平台仍可求值，构建时才报明确错误。
  src =
    if srcInfo == null then
      throw "litemiyu: 没有 ${system} 的官方构建产物（这里只打包 NixOS 支持的 Linux x86_64/aarch64）"
    else
      fetchurl {
        name = "litemiyu-${version}-${srcInfo.suffix}.tar.gz";
        url = "https://github.com/miyu-agent/litemiyu/releases/download/v${version}/litemiyu-${version}-${srcInfo.suffix}.tar.gz";
        inherit (srcInfo) sha256;
      };

  sourceRoot = "litemiyu-${version}-${srcInfo.suffix}";

  nativeBuildInputs = [ makeWrapper ];

  # 上游产物已经 strip，静态二进制没有 .dynamic，不需要 patchelf / strip
  dontStrip = true;
  dontPatchELF = true;

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 litemiyu $out/bin/litemiyu

    # 保持与上游系统包一致的查找路径：bin/litemiyu 的 ../share/litemiyu/tools/web
    install -Dm755 tools/web $out/share/litemiyu/tools/.web-wrapped
    makeWrapper $out/share/litemiyu/tools/.web-wrapped $out/share/litemiyu/tools/web \
      --prefix PATH : ${lib.makeBinPath [ curl ]}

    install -Dm644 LICENSE $out/share/licenses/litemiyu/LICENSE
    install -Dm644 THIRD-PARTY-LICENSES.txt $out/share/licenses/litemiyu/THIRD-PARTY-LICENSES.txt

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    versionOutput=$($out/bin/litemiyu --version)
    echo "$versionOutput"
    case "$versionOutput" in
      "litemiyu ${version}") ;;
      *) echo "版本号不符：$versionOutput" >&2; exit 1 ;;
    esac

    # 二进制按 exe 位置找 ../share/litemiyu/tools/web，这里确认布局没被改坏
    test -x "$out/bin/litemiyu"
    test -f "$out/bin/../share/litemiyu/tools/web"
    test -x "$out/bin/../share/litemiyu/tools/web"
    grep -q '${curl}/bin' "$out/share/litemiyu/tools/web"
    test -f "$out/share/licenses/litemiyu/LICENSE"

    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Extremely lightweight TUI Agent Harness (official release binary)";
    longDescription = ''
      LiteMiyu 是轻量的终端 AI Agent Harness，单个全静态二进制即可运行，支持 ACP、
      shell 集成以及随程序分发的 web 联网工具。此处直接重打包官方 release 产物。
    '';
    homepage = "https://github.com/miyu-agent/litemiyu";
    downloadPage = "https://github.com/miyu-agent/litemiyu/releases";
    changelog = "https://github.com/miyu-agent/litemiyu/releases/tag/v${version}";
    license = licenses.agpl3Plus;
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
    mainProgram = "litemiyu";
  };
}
