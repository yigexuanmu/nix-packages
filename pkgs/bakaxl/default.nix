# BakaXL 4（Minecraft 启动器）的 deb 重打包。
#
# 上游是闭源的 Tauri（GTK3 + WebKit2GTK 4.1）应用，官方通过 cnb.cool 的
# Release 分发 linux-x86_64 的 deb。deb 里的目录非常接近 FHS：
#   /usr/bin/BakaXL
#   /usr/lib/BakaXL/gstreamer-1.0/libgsttauriasset.so   Tauri asset:// 协议的 GStreamer 源
#   /usr/share/{applications,icons}
# 把程序原样放进 $out 的同名相对路径后，二进制按“自身位于 <prefix>/bin”推导出
# <prefix>/lib/BakaXL/gstreamer-1.0 依然成立；同时 wrapper 里显式补上 GStreamer
# 插件路径与 WebKit 的 asset 协议白名单，避免任何一处硬编码 /usr 的路径落空。
#
# Java：BakaXL 自己不带运行时，启动时先读 JAVA_HOME，再扫描 PATH 每个目录下的
# java（见其 Linux 探测逻辑）；同时会扫描 /usr/lib/jvm、/usr/java 等系统目录。
# 参考 nixpkgs 的 prismlauncher，这里默认把 jdk25/21/17/8 一起放进 wrapper 的
# PATH（可用 jdks 参数覆盖），这样不同 Minecraft 版本都能在启动器里选到对应 JDK。
{
  lib,
  stdenv,
  fetchurl,
  dpkg,
  autoPatchelfHook,
  makeWrapper,
  wrapGAppsHook3,
  cairo,
  dbus,
  gdk-pixbuf,
  glib,
  gsettings-desktop-schemas,
  gtk3,
  libsoup_3,
  webkitgtk_4_1,
  gst_all_1,
  jdk8,
  jdk17,
  jdk21,
  jdk25,
  jdks ? [
    jdk25
    jdk21
    jdk17
    jdk8
  ],
}:

stdenv.mkDerivation rec {
  pname = "bakaxl";
  version = "4.0.4";

  src = fetchurl {
    url = "https://cnb.cool/BakaXL/BakaXL/-/releases/download/${version}/bakaxl-${version}-linux-x86_64.deb";
    hash = "sha256-96tQ25rp0VIDrjZtb10Wn2akjsipiTZ5sVY1RMR4NFI=";
  };

  nativeBuildInputs = [
    dpkg
    autoPatchelfHook
    wrapGAppsHook3
    makeWrapper
  ];

  buildInputs = [
    cairo
    dbus
    gdk-pixbuf
    glib
    gsettings-desktop-schemas
    gtk3
    libsoup_3
    webkitgtk_4_1

    # libgsttauriasset.so 的 NEEDED（libgstbase-1.0 / libgstreamer-1.0）
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base

    # 运行期由 GStreamer 注册表加载的解码插件（界面音效 / 音乐 / 背景视频）
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-ugly
    gst_all_1.gst-libav

    stdenv.cc.cc.lib
  ];

  # deb 的 Depends 只有 libwebkit2gtk-4.1-0、libgtk-3-0；其余是上述库的传递依赖。
  unpackPhase = "dpkg -x $src .";

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin $out/lib
    install -Dm755 usr/bin/BakaXL $out/bin/BakaXL
    cp -r usr/lib/BakaXL $out/lib/

    mkdir -p $out/share
    cp -r usr/share/applications usr/share/icons $out/share/

    runHook postInstall
  '';

  # 不用 wrapGAppsHook3 的自动包装，以便把 GStreamer / JDK 参数一次写进同一个 wrapper。
  dontWrapGApps = true;

  postFixup = ''
    # 渲染相关：
    # * BAKAXL_WEBKIT_COMPAT=0 让 BakaXL 不再往 WebKit 注入
    #   WEBKIT_DISABLE_DMABUF_RENDERER=1。在 NVIDIA + Wayland(niri) + WebKitGTK
    #   2.54.3 上，禁用 DMABUF 渲染器反而会出现大块缺失/透明的损坏画面
    #   （上游 issue BakaXL-Launcher/BakaXL#952），且 WebKitWebProcess 会
    #   完全退回 CPU 渲染。本仓库的 WebKitGTK 已 >= 2.54.3，不再需要该回退。
    # * 不再设置 __NV_DISABLE_EXPLICIT_SYNC：驱动带 egl-wayland2 且 niri 支持
    #   linux-drm-syncobj，保留显式同步才是正确路径；关闭同步同样会引入帧错乱。
    # * 不再往 LD_LIBRARY_PATH 塞 /run/opengl-driver/lib：libglvnd + driverLink
    #   的 vendor json 已负责找到 NVIDIA EGL，注入多余库路径反而干扰加载。
    wrapProgram $out/bin/BakaXL \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : ${lib.makeBinPath (lib.reverseList jdks)} \
      --prefix WEBKIT_GST_ALLOWED_URI_PROTOCOLS : asset \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "$out/lib/BakaXL/gstreamer-1.0" \
      --set-default BAKAXL_WEBKIT_COMPAT 0
  '';

  installCheckPhase = ''
    runHook preInstallCheck

    test -x "$out/bin/BakaXL"
    test -f "$out/lib/BakaXL/gstreamer-1.0/libgsttauriasset.so"
    test -f "$out/share/applications/BakaXL.desktop"
    test -f "$out/share/icons/hicolor/256x256@2/apps/BakaXL.png"

    grep -q '${lib.makeBinPath (lib.reverseList jdks)}' "$out/bin/BakaXL"
    grep -q 'WEBKIT_GST_ALLOWED_URI_PROTOCOLS' "$out/bin/BakaXL"
    grep -q 'GST_PLUGIN_SYSTEM_PATH_1_0' "$out/bin/BakaXL"
    grep -q 'BAKAXL_WEBKIT_COMPAT' "$out/bin/BakaXL"

    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "BakaXL 4 Next Generation Minecraft Launcher (official Linux build)";
    longDescription = ''
      BakaXL 4 是使用 Tauri 编写的 Minecraft 启动器（Next Generation BakaXL Launcher），
      支持实例管理、下载与启动。此处重打包官方发布的 Linux x86_64 deb，
      并把多个 JDK 一并放进 wrapper 的 PATH 供启动器选择。
    '';
    homepage = "https://github.com/BakaXL-Launcher/BakaXL";
    downloadPage = "https://cnb.cool/BakaXL/BakaXL/-/releases";
    license = licenses.unfree;
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "BakaXL";
  };
}
