# NixOS 侧对 Clash Party 的适配。
#
# 上游 GUI 开启 TUN 时会调用 pkexec 执行
#   /var/lib/clash-party/clash-party-helper install
# 这个 helper 会直接往 /etc/systemd/system 写两个单元并 systemctl enable，
# 而 NixOS 的 /etc/systemd/system 是只读的，所以内核授权必然失败。
#
# 这里按 helper 的判定条件把该做的状态预先声明出来：
#   1. /var/lib/clash-party/{clash-party-helper,cores/*} 由 root 所有、内容与包内一致；
#   2. /etc/systemd/system/clash-party-helper.{service,socket} 与 helper 生成的文本逐字节一致
#      （serve 的 /ping 会读这两个文件做 unitUpToDate 校验）；
#   3. socket 单元启用，监听 /run/clash-party/helper.sock（root:owner 组，0660）。
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.clash-party-helper;

  normalUsers = lib.filter (name: config.users.users.${name}.isNormalUser) (
    lib.attrNames config.users.users
  );

  ownerName = cfg.owner;
  owner = if ownerName == null then null else config.users.users.${ownerName};
  ownerUid = if owner == null then null else owner.uid;
  ownerGroupName = if owner == null then null else owner.group;
  ownerGid =
    if ownerGroupName == null then null else config.users.groups.${ownerGroupName}.gid;

  # 断言会给出明确报错；这里用占位值避免求值阶段直接抛异常。
  ownerUidText = if ownerUid == null then "0" else toString ownerUid;
  ownerGidText = if ownerGid == null then "0" else toString ownerGid;

  package = cfg.package;
  helperPath = "/var/lib/clash-party/clash-party-helper";
  helperSource = "${package}/opt/clash-party/resources/helper/clash-party-helper";
  coreNames = [
    "mihomo"
    "mihomo-alpha"
    "mihomo-smart"
  ];

  # 必须与 helper 的 render_socket_unit / render_service_unit 逐字节一致。
  socketUnit = builtins.concatStringsSep "\n" (
    [
      "[Unit]"
      "Description=Clash Party Privileged Helper Socket"
      ""
      "[Socket]"
      "ListenStream=/run/clash-party/helper.sock"
      "SocketUser=root"
      "SocketGroup=${ownerGidText}"
      "SocketMode=0660"
      "DirectoryMode=0755"
      "Accept=no"
      "Backlog=64"
      ""
      "[Install]"
      "WantedBy=sockets.target"
    ]
    ++ [ "" ]
  );

  serviceUnit = builtins.concatStringsSep "\n" (
    [
      "[Unit]"
      "Description=Clash Party Privileged Helper Service"
      "Requires=clash-party-helper.socket"
      "After=clash-party-helper.socket nftables.service iptables.service"
      "StartLimitIntervalSec=60"
      "StartLimitBurst=5"
      ""
      "[Service]"
      "Type=simple"
      ''ExecStart="${helperPath}" serve''
      "UMask=0007"
      "Environment=CLASH_PARTY_HELPER_OWNER_UID=${ownerUidText}"
      "Environment=CLASH_PARTY_HELPER_OWNER_GID=${ownerGidText}"
      "Environment=CLASH_PARTY_HELPER_IDLE_TIMEOUT=20s"
      "KillMode=control-group"
      "TimeoutStopSec=8s"
      "Restart=on-failure"
      "RestartSec=2s"
    ]
    ++ [ "" ]
  );
in
{
  options.services.clash-party-helper = {
    enable = lib.mkEnableOption "Clash Party privileged helper (TUN / 内核授权)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.clash-party or (pkgs.callPackage ../pkgs/clash-party { });
      defaultText = lib.literalExpression "pkgs.clash-party";
      description = "Clash Party 包（需与 GUI 使用的版本一致）。";
    };

    owner = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = if builtins.length normalUsers == 1 then builtins.head normalUsers else null;
      defaultText = lib.literalExpression ''
        the only user with users.users.<name>.isNormalUser = true
      '';
      example = "mioha";
      description = ''
        Clash Party 的使用者（也是 helper 服务的授权用户）。
        默认取系统中唯一的普通用户；有多个普通用户时必须显式指定。
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.owner != null;
        message = "services.clash-party-helper.owner 必须指定 Clash Party 的使用者（存在多个普通用户）";
      }
      {
        assertion = ownerUid != null && ownerUid != 0;
        message = "services.clash-party-helper.owner 必须是已定义的非 root 用户";
      }
      {
        assertion = ownerGid != null && ownerGid != 0;
        message = "services.clash-party-helper.owner 的主组不能是 root 组";
      }
    ];

    # 上游 GUI 会校验这些路径：root 所有、非软链、组/其他不可写、可执行，
    # 且内容哈希与包内二进制一致。用 C+ 保证每次重建都覆盖更新。
    systemd.tmpfiles.rules = [
      "d /var/lib/clash-party 0755 root root -"
      "d /var/lib/clash-party/cores 0755 root root -"
      "C+ ${helperPath} 0555 root root - ${helperSource}"
    ]
    ++ map (core: "C+ /var/lib/clash-party/cores/${core} 0555 root root - ${package}/opt/clash-party/resources/sidecar/${core}") coreNames;

    systemd.units."clash-party-helper.socket" = {
      text = socketUnit;
      wantedBy = [ "sockets.target" ];
    };

    systemd.units."clash-party-helper.service" = {
      text = serviceUnit;
    };
  };
}
