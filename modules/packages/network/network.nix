{ ... }: {
  flake.nixosModules.network = { config, lib, options, pkgs, ... }:
    let
      cfg = config.dotfiles.network;
      hasStaticIP = cfg.staticIP != null && cfg.interface != null;
      hasInterface = cfg.interface != null;
      addrParts = if hasStaticIP then lib.splitString "/" cfg.staticIP else [];
    in {
      networking = {
        hostName = if cfg.hostname != null then cfg.hostname else "nixos";
        networkmanager.enable = true;
        # Also with resolved: only `nameservers` (NAS first), no DHCP/router DNS.
        networkmanager.dns = lib.mkForce "none";
        nameservers = cfg.nameservers;
        hosts = lib.listToAttrs (map (h: lib.nameValuePair config.dotfiles.private.hosts.${h} [ h ]) cfg.lanHosts);
        useDHCP = lib.mkDefault (!hasStaticIP);
        defaultGateway = lib.mkIf hasStaticIP cfg.gateway;
        interfaces = lib.mkIf hasInterface {
          ${cfg.interface} = {
            ipv4.addresses = lib.mkIf hasStaticIP [{
              address = lib.elemAt addrParts 0;
              prefixLength = lib.toInt (lib.elemAt addrParts 1);
            }];
            wakeOnLan.enable = cfg.wakeOnLan;
          };
        };
      };
      # Primary (NTP=), not first fallback: timesyncd sticks to whatever fallback
      # answered, so after a network change it never returned to the Pi. IP, not
      # hostname: works without /etc/hosts or DNS. Pool stays as FallbackNTP=.
      services.timesyncd.servers = lib.mkIf (cfg.ntpServer != null) [ cfg.ntpServer ];
      services.dnsmasq.resolveLocalQueries = false;
      services.resolved.enable = cfg.resolved;
      # resolved sticks to whichever server last worked: after roaming it would keep
      # using 1.1.1.1 at home and bypass pihole. Restart on connect so every network
      # starts again at the first nameserver (NAS).
      networking.networkmanager.dispatcherScripts = lib.mkIf cfg.resolved [{
        type = "basic";
        source = pkgs.writeShellScript "resolved-reset-on-up" ''
          case "$2" in
            up|vpn-up|dhcp4-change|dhcp6-change) systemctl restart systemd-resolved.service ;;
          esac
        '';
      }];
    };
}
