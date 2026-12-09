{ config, lib, ... }:
# LAN access to web servers Hermes starts inside its container.
#
# LAN :N (N in web.from..web.to) -> nginx -> 127.0.0.1:N+offset (pasta, owner hermes-net)
# -> container :N. web.noAuthFrom gets in directly, everyone else needs basic auth.
# The loopback side (N+offset) is only reachable for nginx, so the auth can't be skipped
# locally. IPv4 only (pasta runs with -4).
let
  hermes = config.dotfiles.services.hermes;
  cfg = hermes.web;
  offset = 10000;
  ports = lib.range cfg.from cfg.to;
  inFrom = toString (cfg.from + offset);
  inTo = toString (cfg.to + offset);
in
lib.mkIf (hermes.enable && cfg.enable) {
  assertions = [{
    assertion = cfg.from <= cfg.to && cfg.to + offset <= 65535;
    message = "dotfiles.services.hermes.web: need from <= to and to <= ${toString (65535 - offset)}.";
  }];

  dotfiles.services.hermes.pastaExtraArgs = [
    "-t" "127.0.0.1/${inFrom}-${inTo}:${toString cfg.from}-${toString cfg.to}"
  ];

  sops.secrets.${cfg.htpasswdSecret} = {
    owner = "nginx";
    group = "nginx";
    mode = "0400";
  };

  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    virtualHosts = lib.listToAttrs (map (p: lib.nameValuePair "hermes-web-${toString p}" {
      listen = [{ addr = "0.0.0.0"; port = p; }];
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString (p + offset)}";
        proxyWebsockets = true;
        basicAuthFile = config.sops.secrets.${cfg.htpasswdSecret}.path;
        extraConfig = ''
          satisfy any;
          ${lib.concatMapStrings (a: "allow ${a};\n") cfg.noAuthFrom}deny all;
          client_max_body_size 100m;
          proxy_read_timeout 3600s;
        '';
      };
    }) ports);
  };

  networking.firewall.allowedTCPPortRanges = [{ inherit (cfg) from to; }];

  # Unauthenticated side: nginx only.
  networking.firewall.extraCommands = ''
    iptables -N hermes-web-local 2>/dev/null || true
    iptables -F hermes-web-local
    iptables -A hermes-web-local -m owner --uid-owner nginx -j RETURN
    iptables -A hermes-web-local -p tcp -j REJECT --reject-with tcp-reset
    iptables -C OUTPUT -o lo -p tcp --dport ${inFrom}:${inTo} -j hermes-web-local 2>/dev/null \
      || iptables -I OUTPUT -o lo -p tcp --dport ${inFrom}:${inTo} -j hermes-web-local
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D OUTPUT -o lo -p tcp --dport ${inFrom}:${inTo} -j hermes-web-local 2>/dev/null || true
    iptables -F hermes-web-local 2>/dev/null || true
    iptables -X hermes-web-local 2>/dev/null || true
  '';

  environment.etc."hermes/SOUL.md".text = lib.mkAfter ''

    # Hosting web servers

    Ports ${toString cfg.from}-${toString cfg.to} in this container are published on evo's LAN address (http://evo:<port>, IPv4). Start a web server there to show Simon a page/app: bind 0.0.0.0 (127.0.0.1 also works), plain HTTP. evo's nginx sits in front: Simon's mainpc gets in without login, other LAN devices need basic auth (handled by nginx, not by you). Not reachable from the internet. Other container ports stay closed to the LAN. You cannot reach these URLs yourself via evo's address (egress to evo is blocked): test with curl 127.0.0.1:<port>. Run servers in the background, tell Simon the URL, stop them when no longer needed.
  '';
}
