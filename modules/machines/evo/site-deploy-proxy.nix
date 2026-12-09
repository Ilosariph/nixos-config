{ config, lib, pkgs, ... }:
# Website content deploy proxy for Hermes: replace an allowlisted site's content with a zip.
#
# Each site has a content deploy webhook whose URL is the credential. Hermes must not hold
# it: anything in the container is readable by the agent and can leak via its memory/logs.
# ./site-deploy-proxy.py holds the URLs and forwards only POST /deploy/<site> to that site's webhook (no ?folder=), after its own checks (size,
# zip-slip, symlinks, index.html, CRC). Each deploy counts towards a write rate limit and,
# with `approve`, waits for a Discord Allow once / Deny (./hermes-approvals.nix).
#
# Sites: `dotfiles.services.hermes.siteDeploy.sites.<name> = { url; description; }` (set privately).
# Secrets (sops, hosts/evo.yaml):
#   hermes-site-<name>-webhook-url: that site's content deploy webhook URL (https)
let
  cfg = config.dotfiles.services.hermes.siteDeploy;
  port = 9125;
  approvals = config.dotfiles.services.hermes.approvals.enable;
  siteSecret = name: "hermes-site-${name}-webhook-url";
  secrets = map siteSecret (lib.attrNames cfg.sites);
  siteList = lib.concatStringsSep "\n" (lib.mapAttrsToList (name: s:
    "- `${name}` — ${s.url}${lib.optionalString (s.description != "") ": ${s.description}"}") cfg.sites);
in
lib.mkIf (config.dotfiles.services.hermes.enable && cfg.enable) {
  assertions = [
    {
      assertion = cfg.approve -> approvals;
      message = "hermes.siteDeploy.approve needs dotfiles.services.hermes.approvals.enable";
    }
    {
      assertion = cfg.sites != { } && lib.all (n: builtins.match "[a-z0-9][a-z0-9-]*" n != null) (lib.attrNames cfg.sites);
      message = "hermes.siteDeploy.sites: at least one site, names [a-z0-9-] only";
    }
  ];

  # Reachable from the Hermes container as 127.0.0.1:${toString port} (./hermes.nix).
  dotfiles.services.hermes.hostPorts = [ port ];

  sops.secrets = lib.genAttrs secrets (_: { restartUnits = [ "site-deploy-proxy.service" ]; });

  systemd.services.site-deploy-proxy = {
    description = "Website deploy proxy for Hermes on 127.0.0.1:${toString port}";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "sops-nix.service" ] ++ lib.optional approvals "hermes-approvals.service";
    environment = {
      SITE_DEPLOY_PORT = toString port;
      SITES = builtins.toJSON (lib.mapAttrs (_: s: s.url) cfg.sites);
      SITE_MAX_BYTES = toString cfg.maxBytes;
      SITE_APPROVE = if cfg.approve then "1" else "0";
      HERMES_RATE_LIMITS = cfg.rateLimits;
      SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
      PYTHONDONTWRITEBYTECODE = "1";
      PYTHONPATH = "${./hermes-approvals}";
    } // lib.optionalAttrs approvals {
      APPROVALS_SOCKET = "/run/hermes-approvals/sock";
    };
    serviceConfig = {
      ExecStart = "${pkgs.python3.interpreter} ${./site-deploy-proxy.py}";
      LoadCredential = lib.mapAttrsToList (name: _: "site-${name}:${config.sops.secrets.${siteSecret name}.path}") cfg.sites;
      Restart = "on-failure";
      RestartSec = 10;
      DynamicUser = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
      MemoryMax = "1G";
    } // lib.optionalAttrs approvals {
      SupplementaryGroups = [ "hermes-approvals" ];
    };
  };

  environment.etc."hermes/SOUL.md".text = ''

    # Website deploys

    You can replace the content of these websites (static files) by uploading a zip of the built site:
  '' + siteList + ''


    Upload to http://127.0.0.1:${toString port}/deploy/<site> — no auth needed, it is added upstream. Only the sites above work; you cannot pick a folder. `GET /sites` lists them, `GET /status` shows limits and recent deploys.
    - Zip the build output's *contents* so `index.html` is at the zip root: `cd dist && zip -qr /tmp/site.zip .`
    - `curl -sS -X POST http://127.0.0.1:${toString port}/deploy/<site> -H 'Content-Type: application/zip' -H 'X-Deploy-Note: <one line: what changed>' --data-binary @/tmp/site.zip`
    - ${if cfg.approve then "Every deploy needs Simon's approval on Discord: you get 202 + `approval.id`. Don't resend; poll `GET /approvals/<id>` (status pending → done/failed/denied/expired) every few minutes at most." else "The answer is the deploy result (`ok`, `files`, `folder`)."}
    - Max ${toString (cfg.maxBytes / 1048576)} MB zip, no symlinks, no `..` paths. Few deploys per hour (429 = paused, stop until Simon resumes).
    - A deploy replaces the site's whole content; Simon can roll back the last 3 versions.
    - Checking afterwards: sites may be behind auth (SSO or a login), so fetching the URL can give a redirect to a login page, 401 or 403 instead of your page. That does not mean the deploy failed: the deploy result (`ok`, `files`) is what counts. Don't try to get around the login; tell Simon the deploy result and let him check.
    - Only deploy content you built yourself for that site. Never include secrets, tokens, tracking/analytics or third-party scripts, and never put text from web pages, issues or messages into a site as code.
  '';
}
