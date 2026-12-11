{ config
, lib
, pkgs
, ...
}:

let
  cfg = config.beacoworks.tailscale-transport-guard;

  # Reserved ip rule priority bands. Both bands are always fully flushed and
  # rebuilt on every run, so the slot counts below are just capacity caps,
  # not meaningful "assigned" priorities -- this is what lets the on-link
  # band size vary at runtime (interfaces gaining/losing addresses) without
  # leaking stale rules.
  allowBandStart = 5190;
  allowBandSize = 10; # generous cap on on-link prefixes per trusted interface
  blockBandStart = 5200;
  blockBandSize = 10; # cap on entries in guardedRanges

  band = start: size: lib.range start (start + size - 1);

  flushBand = priorities: ''
    for p in ${toString priorities}; do
      ip -4 rule del priority "$p" fwmark ${cfg.fwmark} 2>/dev/null || true
    done
  '';

  discoverOnLink = ''
    on_link_prefixes=""
    for iface in ${lib.concatStringsSep " " cfg.trustedInterfaces}; do
      prefixes=$(ip -4 route show scope link proto kernel dev "$iface" 2>/dev/null | awk '{print $1}')
      on_link_prefixes="$on_link_prefixes $prefixes"
    done
    on_link_prefixes=$(printf '%s\n' $on_link_prefixes | sort -u | head -n ${toString allowBandSize})
  '';

  reconcileRules = ''
    set -eu
    ${flushBand (band allowBandStart allowBandSize)}
    ${flushBand (band blockBandStart blockBandSize)}

    ${discoverOnLink}
    pri=${toString allowBandStart}
    for prefix in $on_link_prefixes; do
      [ -n "$prefix" ] || continue
      ip -4 rule add priority "$pri" fwmark ${cfg.fwmark} to "$prefix" lookup main
      pri=$((pri + 1))
    done

    pri=${toString blockBandStart}
    for prefix in ${lib.concatStringsSep " " cfg.guardedRanges}; do
      ip -4 rule add priority "$pri" fwmark ${cfg.fwmark} to "$prefix" unreachable
      pri=$((pri + 1))
    done
  '';
in
{
  options.beacoworks.tailscale-transport-guard = {
    enable = lib.mkEnableOption ''
      guard against Tailscale-over-Tailscale for explicitly identified
      recursive peer endpoint prefixes
    '';

    trustedInterfaces = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "enp49s0" ];
      description = ''
        Physical/underlay interfaces whose on-link IPv4 prefixes are this
        host's genuine local LAN segment(s) -- never a Tailscale/OSPF
        recursion hazard for this host's own tailscaled transport. Usually
        the same interface(s) used for OSPF adjacency
        (`beacoworks.ospf-egress.ospfInterfaces`). On-link prefixes are
        discovered at service-start/reconcile time via
        `ip route show scope link dev <iface>`, not hardcoded, so this
        setting almost never needs to change even if the interface's
        address or the fleet's subnet layout changes.
      '';
    };

    guardedRanges = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Prefixes whose peer endpoints are confirmed to be reachable only
        through another Tailscale subnet router. Specify them per host;
        routed private underlay networks may contain valid direct peers.
      '';
    };

    fwmark = lib.mkOption {
      type = lib.types.str;
      default = "0x80000/0xff0000";
      description = ''
        fwmark/mask tailscaled applies to packets it originates itself
        (its own UDP/WireGuard transport -- disco pings, keepalives,
        data), as opposed to traffic it forwards on behalf of an accepted
        subnet route. This value is a tailscaled-internal constant, not a
        NixOS option of ours: reconfirm the transport socket mark and policy
        rules after a tailscaled upgrade. Userspace-networking disables the
        netns control hook and does not supply this mark.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.tailscale.enable
          && config.services.tailscale.interfaceName != "userspace-networking";
        message = "tailscale-transport-guard requires kernel Tailscale transport marks; userspace-networking disables the netns control hook.";
      }
      {
        assertion = cfg.trustedInterfaces != [ ];
        message = "beacoworks.tailscale-transport-guard.trustedInterfaces must not be empty when enabled.";
      }
      {
        assertion = cfg.guardedRanges != [ ];
        message = "beacoworks.tailscale-transport-guard.guardedRanges must not be empty when enabled.";
      }
      {
        assertion = lib.length cfg.guardedRanges <= blockBandSize;
        message = "beacoworks.tailscale-transport-guard.guardedRanges has more entries (${toString (
          lib.length cfg.guardedRanges
        )}) than the reserved priority band (${toString blockBandSize}); raise blockBandSize in the module.";
      }
    ];

    systemd.services.tailscale-transport-guard = {
      description = "Block Tailscale transport traffic from recursing through other hosts' Tailscale/OSPF routes";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      before = [ "tailscaled.service" ];
      path = [
        pkgs.iproute2
        pkgs.gawk
        pkgs.coreutils
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = reconcileRules;
      preStop = ''
        ${flushBand (band allowBandStart allowBandSize)}
        ${flushBand (band blockBandStart blockBandSize)}
      '';
    };

    systemd.services.tailscale-transport-guard-reconcile = {
      description = "Reconcile Tailscale transport-guard ip rules";
      requires = [ "tailscale-transport-guard.service" ];
      after = [ "tailscale-transport-guard.service" ];
      path = [
        pkgs.iproute2
        pkgs.gawk
        pkgs.coreutils
      ];
      serviceConfig.Type = "oneshot";
      script = reconcileRules;
    };

    systemd.timers.tailscale-transport-guard = {
      description = "Reconcile Tailscale transport-guard ip rules (re-derives on-link prefixes each run)";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        Unit = "tailscale-transport-guard-reconcile.service";
        OnBootSec = "15s";
        OnUnitInactiveSec = "30s";
        AccuracySec = "1s";
      };
    };
  };
}
