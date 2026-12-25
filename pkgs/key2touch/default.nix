# key2touch —— Wayland 下把键盘 / 手柄映射成触屏操作的 Python + GTK4 应用
#
# 上游没有 pyproject / release tag，按 git rev 打包（version 取最近提交日期）。
# 仓库里的 bin/key2touch 只是 `exec python3 -m key2touch`，在 NixOS 上找不到固定
# 解释器；这里用 makeWrapper 固定 pythonEnv，并按上游预期布局装到
# $out/lib/key2touch：gui.py 通过 __file__ 上两级目录的 data/ 找托盘图标，
# DATA_DIR 必须是 $out/lib/key2touch/data。
#
# gtk4-layer-shell 必须先于 libwayland-client 加载，否则 layer surface 初始化失败。
# 上游 __main__.py 靠 LD_PRELOAD 做到这点，但它用 ctypes.util.find_library 找库，
# 在 NixOS 上查不到 store 路径；这里用环境变量把 store 里的库路径告诉它，只在真正
# 启动 GUI 时才 re-exec 带 LD_PRELOAD，CLI 子命令（key2touch on/off/status…）不再
# 白白预加载整个 GTK 栈。
#
# tray.py 的 _item_prop 原本每次读取任意托盘属性都会重新构造全部 GLib.Variant，
# 其中 IconPixmap（~30 KB 的 a(iiay)）在 PyGObject 里构造一次约 0.16 s；托盘宿主
# 轮询属性时主循环会被卡住数秒（启动慢、界面卡顿）。patch 后只在初始化时构造一次。
#
# NixOS 上启用 udev 规则 / uinput 模块（否则只能读键盘、不能建虚拟触摸屏）：
#     services.udev.packages = [ pkgs.key2touch ];
#     boot.kernelModules = [ "uinput" ];
#     users.users.<name>.extraGroups = [ "input" ];
{
  lib,
  stdenv,
  fetchFromGitHub,
  python3,
  makeWrapper,
  wrapGAppsHook4,
  gobject-introspection,
  gtk4,
  libadwaita,
  gtk4-layer-shell,
  librsvg,
}:

let
  pythonEnv = python3.withPackages (ps: [
    ps.evdev
    ps.pygobject3
    ps.pycairo
  ]);
in
stdenv.mkDerivation rec {
  pname = "key2touch";
  version = "unstable-2026-12-24";

  src = fetchFromGitHub {
    owner = "SHORiN-KiWATA";
    repo = "key2touch";
    rev = "08e8e050032df919e35548a71b84fb744f6d1ef0";
    hash = "sha256-of86G7s7yr4kZqodSR2XfwNQFR8LS14HZl5iEx80Ri4=";
  };

  patches = [
    ./tray-cache-properties.patch
    ./layer-shell-lib-env.patch
  ];

  nativeBuildInputs = [
    makeWrapper
    wrapGAppsHook4
    gobject-introspection
  ];

  buildInputs = [
    pythonEnv
    gtk4
    libadwaita
    gtk4-layer-shell
    librsvg # 托盘图标是 SVG，需要 gdk-pixbuf 的 svg loader
  ];

  # 上游没有构建系统；tests/ 是纯逻辑 unittest，不需要显示服务器
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/lib/key2touch $out/bin \
      $out/share/applications \
      $out/share/icons/hicolor/scalable/apps \
      $out/share/doc/key2touch \
      $out/lib/udev/rules.d \
      $out/lib/modules-load.d

    cp -r key2touch $out/lib/key2touch/
    install -Dm644 data/io.github.shorin_kiwata.key2touch.svg \
      $out/lib/key2touch/data/io.github.shorin_kiwata.key2touch.svg
    install -Dm644 data/io.github.shorin_kiwata.key2touch.desktop \
      $out/share/applications/io.github.shorin_kiwata.key2touch.desktop
    install -Dm644 data/io.github.shorin_kiwata.key2touch.svg \
      $out/share/icons/hicolor/scalable/apps/io.github.shorin_kiwata.key2touch.svg
    install -Dm644 data/60-key2touch-uinput.rules \
      $out/lib/udev/rules.d/60-key2touch-uinput.rules
    install -Dm644 data/key2touch-uinput.conf \
      $out/lib/modules-load.d/key2touch-uinput.conf
    install -Dm644 README.md $out/share/doc/key2touch/README.md

    makeWrapper ${pythonEnv}/bin/python3 $out/bin/key2touch \
      --add-flags "-m key2touch" \
      --prefix PYTHONPATH : "$out/lib/key2touch" \
      --set KEY2TOUCH_LAYER_SHELL_LIB "${gtk4-layer-shell}/lib/libgtk4-layer-shell.so"

    runHook postInstall
  '';

  doCheck = true;
  checkPhase = ''
    runHook preCheck
    PYTHONPATH="$PWD" ${pythonEnv}/bin/python3 -m unittest discover -s tests
    runHook postCheck
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    # CLI 路径（--help / agent-help）不需要显示服务器，但会走完整 wrapper 链
    $out/bin/key2touch --help >/dev/null
    $out/bin/key2touch agent-help >/dev/null

    test -f $out/share/applications/io.github.shorin_kiwata.key2touch.desktop
    test -f $out/share/icons/hicolor/scalable/apps/io.github.shorin_kiwata.key2touch.svg
    test -f $out/lib/key2touch/data/io.github.shorin_kiwata.key2touch.svg
    test -f $out/lib/udev/rules.d/60-key2touch-uinput.rules
    test -f $out/lib/modules-load.d/key2touch-uinput.conf

    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Map keyboard and gamepad input to touchscreen actions on Wayland (made for Waydroid games)";
    longDescription = ''
      key2touch 直接读写内核 evdev / uinput，把键盘按键、摇杆、手柄按键映射成
      虚拟触摸屏上的点击、滑动、摇杆与视角操作，带 GTK4/libadwaita 可视化编辑器和
      跟随窗口焦点、多显示器、HUD 等功能。此处从上游源码打包，Python 依赖与
      GTK4 / libadwaita / gtk4-layer-shell 均由 Nix 提供。
    '';
    homepage = "https://github.com/SHORiN-KiWATA/key2touch";
    license = licenses.gpl3Plus;
    platforms = platforms.linux;
    mainProgram = "key2touch";
  };
}
