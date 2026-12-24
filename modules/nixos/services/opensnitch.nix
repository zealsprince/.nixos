{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.services.opensnitch;

  # Use the packaged defaults as a base, but force the process monitor method to
  # the one selected via NixOS (e.g. "proc" to avoid kernel/ebpf incompat).
  packagedDefaultConfigPath = "${cfg.package}/etc/opensnitchd/default-config.json";
  packagedSystemFwPath = "${cfg.package}/etc/opensnitchd/system-fw.json";

  packagedDefaultConfig = builtins.fromJSON (builtins.readFile packagedDefaultConfigPath);

  generatedDefaultConfig = packagedDefaultConfig // {
    ProcMonitorMethod = cfg.monitorMethod;
  };

  generatedDefaultConfigText = builtins.toJSON generatedDefaultConfig;

  # Lets an agent read the rules at any time and change them while I've opened a
  # window with `agent-firewall 6h`. /run is root's and empties on reboot, so a
  # window can't be forged or outlive the boot.
  windowFile = "/run/agent-firewall-until";

  firewallRules = pkgs.writeScriptBin "firewall-rules" (
    # -I keeps the caller's environment and directory out of a root process
    "#!${pkgs.python3}/bin/python3 -I\n"
    + builtins.replaceStrings
      [
        "@rulesDir@"
        "@stateDir@"
        "@windowFile@"
      ]
      [
        cfg.rulesDir
        cfg.stateDir
        windowFile
      ]
      (builtins.readFile ./scripts/firewall-rules.py)
  );

  agentFirewall = pkgs.writeShellApplication {
    name = "agent-firewall";
    text = ''
      usage() {
        echo "usage: agent-firewall <duration, e.g. 30m or 6h, up to 24h> | status | off" >&2
        exit 1
      }

      [ $# -eq 1 ] || usage

      case "$1" in
        status) exec sudo -n firewall-rules status ;;
        off) exec sudo -n firewall-rules close ;;
      esac

      [[ "$1" =~ ^([1-9][0-9]{0,3})([mh])$ ]] || usage

      seconds=$((BASH_REMATCH[1] * 60))
      if [ "''${BASH_REMATCH[2]}" = h ]; then
        seconds=$((seconds * 60))
      fi
      [ "$seconds" -le 86400 ] || usage

      # -k ignores a cached sudo login, so opening a window always asks
      if [ "$EUID" -ne 0 ]; then
        exec sudo -k /run/current-system/sw/bin/agent-firewall "$1"
      fi

      read -r uptime _ </proc/uptime
      echo "$((''${uptime%.*} + seconds))" >${windowFile}
      echo "agent-firewall: agents can change rules for $1"
    '';
  };
in
{
  options.my.services.opensnitch = {
    enable = lib.mkEnableOption "OpenSnitch firewall application daemon (opensnitchd)";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.opensnitch;
      description = "Which OpenSnitch package to install/provide (must include opensnitchd).";
    };

    # Most people want OpenSnitch active at boot, but this keeps parity with your other service modules.
    startAtBoot = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Whether to start OpenSnitch daemon automatically at boot (multi-user target).";
    };

    # Persistent state (rules + optional runtime config we manage).
    stateDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/opensnitch";
      description = "Persistent state directory for OpenSnitch.";
    };

    rulesDir = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.stateDir}/rules";
      description = "Persistent directory for OpenSnitch rules.";
    };

    configDir = lib.mkOption {
      type = lib.types.str;
      default = "/etc/opensnitchd";
      description = "Persistent configuration directory for OpenSnitch daemon.";
    };

    configFile = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.configDir}/default-config.json";
      description = "Config file path passed to opensnitchd via --config-file.";
    };

    monitorMethod = lib.mkOption {
      type = lib.types.enum [
        "ebpf"
        "proc"
        "ftrace"
        "audit"
      ];
      default = "ebpf";
      description = "Method to monitor processes.";
    };

    agentUser = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "User whose agents may read the rules, and change them inside an agent-firewall window. Null installs neither tool.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.package
    ]
    ++ lib.optionals (cfg.agentUser != null) [
      firewallRules
      agentFirewall
    ];

    # Only firewall-rules is passwordless. It checks the window itself, and
    # agent-firewall, which opens one, stays behind the normal sudo prompt.
    security.sudo.extraRules = lib.mkIf (cfg.agentUser != null) [
      {
        users = [ cfg.agentUser ];
        commands = [
          {
            command = "/run/current-system/sw/bin/firewall-rules";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];

    # Ensure state directories exist and persist between rebuilds.
    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0755 root root -"
      "d ${cfg.rulesDir} 0755 root root -"
    ];

    # Manage OpenSnitch config files via Nix so they always exist, regardless of
    # tmpfiles/service start ordering.
    #
    # Note: OpenSnitch expects these paths (and the GUI relies on them).
    environment.etc."opensnitchd/default-config.json".text = generatedDefaultConfigText;
    environment.etc."opensnitchd/system-fw.json".source = packagedSystemFwPath;

    # We fully own the unit to avoid fragment/drop-in composition issues and
    # ensure a single authoritative ExecStart (systemd refuses multiple ExecStart=
    # lines for Type=simple services).
    services.opensnitch.enable = lib.mkForce false;

    systemd.services.opensnitchd = {
      description = "Application firewall OpenSnitch";
      documentation = [ "https://github.com/evilsocket/opensnitch/wiki" ];

      wantedBy = lib.mkIf cfg.startAtBoot [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];

      serviceConfig = {
        Type = "simple";
        ExecStart = "${cfg.package}/bin/opensnitchd --config-file ${cfg.configFile} -rules-path ${cfg.rulesDir} -process-monitor-method ${cfg.monitorMethod}";
        Restart = "always";
        RestartSec = "30";
        TimeoutStopSec = "10";

        # OpenSnitch needs privileges to interface with firewall/packet filtering.
        User = "root";
        Group = "root";
      };
    };
  };
}
