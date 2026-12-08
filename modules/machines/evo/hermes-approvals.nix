{ config, lib, pkgs, ... }:
# Discord approvals for Hermes writes the proxies would refuse (./hermes-approvals/bot.py).
#
# vikunja-proxy / calendar-proxy refuse writes to items Hermes doesn't own. With this on,
# such a write instead posts the item + proposed change to a Discord channel with
# buttons Allow once / Always allow / Deny (only discordAllowedUsers may click). The proxy
# then runs exactly the shown request itself; "always" first grants the item to Hermes
# (Vikunja label / calendar tag), so later writes need no approval.
#   - own Discord application + bot (not Hermes' token, which Hermes can read): Hermes
#     can neither click nor acknowledge the buttons
#   - proxies talk to the bot over a unix socket in /run (group-restricted); the hermes
#     container has no access to it
#
# Secret (sops, hosts/evo.yaml): hermes-approvals-discord-token (bot token).
# Channel: private.hermes.approvalsDiscordChannel (falls back to Hermes' discordChannel).
# The bot needs View Channel, Send Messages, Embed Links there;
# no privileged intents.
let
  cfg = config.dotfiles.services.hermes;
  private = config.dotfiles.private.hermes;
  python = pkgs.python3.withPackages (ps: [ ps.discordpy ps.aiohttp ]);
  socket = "/run/hermes-approvals/sock";
in
lib.mkIf (cfg.enable && cfg.approvals.enable) {
  sops.secrets."hermes-approvals-discord-token" = { restartUnits = [ "hermes-approvals.service" ]; };

  # Static user + group: the proxies join the group to reach the socket. (DynamicUser with a
  # static group of the unit's name fails: "User or group with specified name already exists".)
  users.users.hermes-approvals = { isSystemUser = true; group = "hermes-approvals"; };
  users.groups.hermes-approvals = { };

  environment.etc."hermes/SOUL.md".text = lib.mkAfter ''

    # Permission requests (Vikunja + Calendar)

    A write to a task/event you may not change returns 403 with `"approval": {"id": ..., "status": "pending"}`: Simon got a Discord prompt with the item and your exact change. Tell him briefly what you asked for, then stop: don't retry or rephrase the write — if he allows it, the proxy runs that exact request itself. Check the outcome with `GET /approvals/<id>` on the same proxy (status pending | done | failed | denied | expired; `result` holds the upstream status). "Always allow" makes that item yours, so later writes to it go through directly. Ask only for writes Simon actually wanted; never to probe.

    Both proxies rate-limit writes (default: 10/min, 3 deletes/min, 60/hour, approval requests included). Over the limit, every write returns 429 "writes paused" until Simon resumes them on Discord: stop writing, tell him what you were doing, and batch less next time.
  '';

  systemd.services.hermes-approvals = {
    description = "Discord approvals for Hermes proxy writes";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "sops-nix.service" ];
    environment = {
      APPROVALS_SOCKET = socket;
      DISCORD_CHANNEL = private.approvalsDiscordChannel or private.discordChannel;
      DISCORD_ALLOWED_USERS = private.discordAllowedUsers;
      SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
      PYTHONDONTWRITEBYTECODE = "1";
    };
    serviceConfig = {
      ExecStart = "${python.interpreter} ${./hermes-approvals/bot.py}";
      LoadCredential = "token:${config.sops.secrets."hermes-approvals-discord-token".path}";
      Restart = "on-failure";
      RestartSec = 10;
      User = "hermes-approvals";
      Group = "hermes-approvals";
      RuntimeDirectory = "hermes-approvals";
      RuntimeDirectoryMode = "0750";
      UMask = "0007";
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };
}
