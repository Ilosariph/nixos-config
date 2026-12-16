{ config, lib, pkgs, ... }:
# Projects board MCP proxy for Hermes (~/Projects/projects-board, runs on the VPS).
#
# Same idea as ./vikunja-proxy.nix: Hermes must never hold the board token (everything
# in the hermes container is readable by the agent), so ./board-proxy.py on evo holds it
# and injects it; Hermes uses http://127.0.0.1:${port}/mcp with no credentials
# (registered in ./hermes.nix mcp_servers → tools mcp_board_*).
#   - bound to 127.0.0.1, not opened in the firewall -> evo-local only (hermes is --network=host)
#   - delete tools pass through: the board holds every delete from MCP_TOKEN (= this proxy) until
#     Simon confirms it on the dashboard (/pending); BOARD_DENY_TOOLS can still hide tools
#
# Host: config.dotfiles.private.domains.projectsBoard (private.nix).
# Secret (sops, hosts/evo.yaml): projects-board-mcp-token (the board's MCP_TOKEN).
let
  port = 9123;
  deny = [ ];
in
lib.mkIf config.dotfiles.services.hermes.enable {
  # Reachable from the Hermes container as 127.0.0.1:${toString port} (./hermes.nix).
  dotfiles.services.hermes.hostPorts = [ port ];

  sops.secrets."projects-board-mcp-token" = {
    restartUnits = [ "board-proxy.service" ];
  };

  systemd.services.board-proxy = {
    description = "Projects board MCP proxy for Hermes on 127.0.0.1:${toString port}";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" "sops-nix.service" ];
    environment = {
      BOARD_URL = "https://${config.dotfiles.private.domains.projectsBoard}/mcp";
      BOARD_PROXY_PORT = toString port;
      BOARD_DENY_TOOLS = lib.concatStringsSep "," deny;
      SSL_CERT_FILE = "/etc/ssl/certs/ca-certificates.crt";
    };
    serviceConfig = {
      ExecStart = "${pkgs.python3.interpreter} ${./board-proxy.py}";
      # Root-only sops secret handed to the unprivileged unit as $CREDENTIALS_DIRECTORY/token.
      LoadCredential = "token:${config.sops.secrets."projects-board-mcp-token".path}";
      Restart = "on-failure";
      RestartSec = 5;
      DynamicUser = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };

  environment.etc."hermes/SOUL.md".text = ''

    # Projects board

    Simon's projects board (parallel hardware/software projects, shown on his phone) is available as MCP tools `mcp_board_*`. Model: projects (status, summary, current_work, progress) with items of kind todo (action for Simon), blocker (waiting on delivery/measurement/decision/person, with `meantime` work), next (planned step), idea; plus a dated log. Start with `overview`.
    - Ideas Simon adds from his phone without a project land in project `inbox`. When asked to sort them: move each to the matching project (`update_item` id=… project=<slug>), or if it is a new project idea, create the project with `upsert_project` status=idea and move it there. Leave it in inbox if unsure and say why.
    - Prefer closing items (`update_item` state=done or state=dropped) over deleting. `delete_item` / `delete_project` never delete right away: they answer "held for confirmation" and Simon confirms on the dashboard (/pending). Writes over the rate limit answer "held for approval" (not done, no result, no new ids). In both cases: don't retry, stop writing, tell Simon.
    - Keep titles short (phone view); details go in `detail`.
    - Free text (detail, meantime, summary, current_work, log) renders a markdown subset: `inline code`, fenced code blocks (``` on its own line; multi-line text is fine), **bold**, bare URLs. Put commands, paths, branch names and config in inline code, multi-line commands in a fenced block; plain numbered lines for steps.
  '';
}
