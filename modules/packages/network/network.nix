{ ... }: {
  flake.nixosModules.network = { config, lib, options, ... }:
    let
      cfg = config.dotfiles.network;
      hasStaticIP = cfg.staticIP != null && cfg.interface != null;
      hasInterface = cfg.interface != null;
      addrParts = if hasStaticIP then lib.splitString "/" cfg.staticIP else [];
    in {
      networking = {
        hostName = if cfg.hostname != null then cfg.hostname else "nixos";
        networkmanager.enable = true;
        networkmanager.dns = "none";
        nameservers = cfg.nameservers;
        hosts = lib.listToAttrs (map (h: lib.nameValuePair config.dotfiles.private.hosts.${h} [ h ]) cfg.lanHosts);
        # IP, not hostname: works without /etc/hosts or DNS.
        timeServers = lib.mkIf (cfg.ntpServer != null)
          ([ cfg.ntpServer ] ++ options.networking.timeServers.default);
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
      services.dnsmasq.resolveLocalQueries = false;
    };
}
