{ config, lib, pkgs, ... }:
# Nous Research Hermes agent on evo.
#
# Runs as an oci-container (podman, the repo default) with Discord as the input channel
# and the gateway Webapp (password sign-in) on :9119. Talks to the local llama.cpp servers
# (see ./ollama.nix) through pasta's loopback forward:
#   - model : Qwen4-35B-A3B @ 127.0.0.1:8081 (llama-swap)
#
# Sandbox: own netns (pasta), only cfg.hostPorts of evo's loopback reachable, no LAN;
# minimal caps, no-new-privileges; with cfg.userns.enable container root is not host root.
#
# Secrets (sops): hermes-discord-token, hermes-dashboard-password (+ hermes-nix-eval-token
# when dotfiles.services.nixEval is enabled, see modules/packages/nix-eval).
let
  cfg = config.dotfiles.services.hermes;
  nixEval = config.dotfiles.services.nixEval;
  user = config.dotfiles.user.name;
  private = config.dotfiles.private.hermes;
  configDir = "/home/${user}/.hermes";
  configSrc = config.sops.templates."hermes-config".path;

  # Network sandbox: own netns, connected by pasta instead of --network=host. pasta runs as
  # netUser on the host, so its sockets (= all container traffic) are filtered by owner below.
  # -4: no IPv6 at all (LAN hosts' global v6 addresses can't be listed in a blocklist).
  # Rootful podman refuses --network=pasta, so pasta is its own unit (hermes-netns): run
  # unprivileged as netUser (like rootless podman), it creates a userns+netns holding a
  # sleep; root pins that netns as /run/netns/hermes and the container joins it with
  # --network=ns:. (Root pasta with --runas + --netns fails: can't setns after dropping.)
  netUser = "hermes-net";
  netnsName = "hermes";
  netnsPath = "/run/netns/${netnsName}";
  hostPorts = lib.unique cfg.hostPorts;
  dnsServers = lib.filter (ns: !(lib.hasInfix ":" ns)) config.networking.nameservers;
  pastaArgs = [ "--config-net" "-4" "-f" "-q"
    "-t" "9119" # gateway Webapp, inbound from the LAN
  ] ++ lib.concatMap (p: [ "-T" (toString p) ]) hostPorts
    ++ cfg.pastaExtraArgs
    ++ [ "--" "${pkgs.coreutils}/bin/sleep" "infinity" ];
  # Root, after pasta started: wait for its sleep child + configured tap, then pin the netns.
  pinNetns = pkgs.writeShellScript "hermes-netns-pin" ''
    set -eu
    for _ in $(${pkgs.coreutils}/bin/seq 100); do
      pid=$(${pkgs.procps}/bin/pgrep -P "$MAINPID" -n || true)
      if [ -n "$pid" ] && ${pkgs.util-linux}/bin/nsenter --net=/proc/$pid/ns/net \
          ${pkgs.iproute2}/bin/ip -4 -o addr show scope global | ${pkgs.gnugrep}/bin/grep -q inet; then
        exec ${pkgs.iproute2}/bin/ip netns attach ${netnsName} "$pid"
      fi
      ${pkgs.coreutils}/bin/sleep 0.1
    done
    echo "pasta namespace not ready" >&2
    exit 1
  '';

  # userns: container uid N = host uid idBase+N (root -> idBase, hermes 10000 -> idBase+10000).
  # Not in any subuid range (users get 100000+65536*n).
  userns = cfg.userns.enable;
  idBase = 1000000;
  hostRoot = if userns then idBase else 0;
  hostHermes = if userns then idBase + 10000 else 10000;
  # Re-own the data dir when userns is switched on/off (idempotent: no-op once done).
  remapIds = pkgs.writeShellScript "hermes-remap-ids" (''
    set -eu
    dir=${configDir}
    remap() {
      ${pkgs.findutils}/bin/find "$dir" -xdev -user "$1" -exec ${pkgs.coreutils}/bin/chown -h "$2" {} +
      ${pkgs.findutils}/bin/find "$dir" -xdev -group "$1" -exec ${pkgs.coreutils}/bin/chgrp -h "$2" {} +
    }
  '' + (if userns then ''
    remap 10000 ${toString (idBase + 10000)}
    remap 0 ${toString idBase}
  '' else ''
    remap ${toString (idBase + 10000)} 10000
    remap ${toString idBase} 0
  ''));
  # Helper for the nix-eval endpoint, mounted into the container as /usr/local/bin/nix-check.
  # Plain /bin/sh shebang: runs inside the Debian container, not against the nix store.
  # Keeps the token/curl out of SOUL.md (Hermes' prompt-injection scanner flags it).
  nixCheck = pkgs.writeScript "nix-check" ''
    #!/bin/sh
    host="''${1:-evo}"; mode="''${2:-build}"
    case "$host" in *[!A-Za-z0-9_-]*|"") echo "bad host: $host" >&2; exit 2 ;; esac
    case "$mode" in eval|build) ;; *) echo "mode must be eval or build" >&2; exit 2 ;; esac
    exec curl -sS --max-time ${toString (nixEval.timeout + 60)} \
      -H "Authorization: Bearer $NIX_EVAL_TOKEN" \
      -d "{\"host\": \"$host\", \"mode\": \"$mode\"}" \
      http://127.0.0.1:${toString nixEval.port}/build
  '';
in
lib.mkIf cfg.enable {
  # llama-swap (./ollama.nix) + nix-eval; the proxies add their own ports.
  dotfiles.services.hermes.hostPorts = [ 8081 ] ++ lib.optional nixEval.enable nixEval.port;

  sops.secrets."hermes-discord-token" = { mode = "0400"; restartUnits = [ "podman-hermes.service" ]; };
  sops.secrets."hermes-dashboard-password" = { mode = "0400"; restartUnits = [ "podman-hermes.service" ]; };

  # Environment file for the container (secrets + Webapp sign-in/discord config).
  #
  # Discord access control lives here (not in config.yaml) — env keys are the
  # schema-verified surface (see Hermes messaging docs):
  #   - ALLOWED_USERS  : comma-separated user-ID allowlist (private.nix, multiple accounts)
  #   - ALLOWED_CHANNELS: restrict bot to the home channel only
  #   - HOME_CHANNEL   : default channel for automated/job delivery
  #   - REQUIRE_MENTION=false : respond without @mention in the allowed channel
  # HERMES_DASHBOARD_BASIC_AUTH_* = Webapp password sign-in (provider shared with the old
  # dashboard). No HERMES_DASHBOARD=1 -> the image's deprecated s6 dashboard slot stays off.
  sops.templates."hermes-env" = {
    mode = "0400";
    restartUnits = [ "podman-hermes.service" ];
    content = ''
      DISCORD_BOT_TOKEN=${config.sops.placeholder."hermes-discord-token"}
      DISCORD_ALLOWED_USERS=${private.discordAllowedUsers}
      DISCORD_ALLOWED_CHANNELS=${private.discordChannel}
      DISCORD_HOME_CHANNEL=${private.discordChannel}
      DISCORD_REQUIRE_MENTION=false
      HERMES_DASHBOARD_BASIC_AUTH_USERNAME=${private.dashboardUsername}
      HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=${config.sops.placeholder."hermes-dashboard-password"}
      HERMES_TIMEZONE=Europe/Zurich
    '' + lib.optionalString nixEval.enable ''
      NIX_EVAL_TOKEN=${config.sops.placeholder."hermes-nix-eval-token"}
    '';
  };

  # config.yaml — model backend, folder access, Discord channel policy.
  sops.templates."hermes-config" = {
    mode = "0444";
    # Sync service only runs on container start -> restart so config.yaml is re-copied.
    restartUnits = [ "podman-hermes.service" ];
    content = ''
      # Hermes config — managed by NixOS/sops-nix. Do not edit on disk.
      # Served by the llama-swap endpoint (:8081, see ./ollama.nix).
      model:
        provider: custom
        # `default`, not `model`: Hermes migrates the old key on load.
        default: qwen4-35b-a3b
        base_url: http://127.0.0.1:8081/v1
        api_key: "none"
        # Auto-detect fails behind llama-swap (/props 404) -> Hermes assumed 196608 and
        # compressed at ~98k. Match llama-server's --ctx-size (see ./ollama.nix).
        context_length: 262144
      timezone: Europe/Zurich
      # Gateway Webapp (replaces the deprecated dashboard), same address as before. Non-loopback
      # bind -> sign-in gate (HERMES_DASHBOARD_BASIC_AUTH_* in the env file); fails closed
      # without a provider. LAN via pasta -t 9119.
      webapp:
        enabled: true
        host: 0.0.0.0
        port: 9119
      # Summarize + web extraction with the default qwen4-35b-a3b (MoE, ~3B active, ~1.2k
      # tok/s prefill) -> no llama-swap model swap on compression. provider: custom is
      # required -> without it Hermes ignores base_url and falls back to openrouter/nous
      # auto-detect (no credits / no auth).
      # Long timeout: 100k+ token prompts on the iGPU take a while, the 5 min default
      # kept timing out.
      # reasoning_effort low on side tasks: faster on the iGPU; Qwen4 knows low/high/xhigh only.
      # vision: qwen4 with its mmproj (./ollama.nix).
      auxiliary:
        vision:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
          reasoning_effort: low
          timeout: 300
        compression:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
          timeout: 3600
          reasoning_effort: low
        web_extract:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
          reasoning_effort: low
        title_generation:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
          reasoning_effort: low
          timeout: 300
        session_search:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
          reasoning_effort: low
          timeout: 600
          max_concurrency: 1
        background_review:
          provider: custom
          base_url: http://127.0.0.1:8081/v1
          api_key: "none"
          model: qwen4-35b-a3b
      display:
        tool_progress: all
        # Messages sent while a turn runs are queued as follow-up turns instead of
        # interrupting it (default "interrupt"; "steer" injects them into the running turn).
        busy_input_mode: queue
      agent:
        verify_on_stop: false
        # Default "medium" -> 400 from llama-server: Qwen4's chat template only knows
        # low/high/xhigh.
        reasoning_effort: "high"
        # image_gen needs FAL/OpenAI keys, tts unused on Discord -> fewer tool schemas per call.
        disabled_toolsets: [image_gen, tts]
      # One llama-server slot (--parallel 1): parallel subagents would only queue.
      delegation:
        max_concurrent_children: 1
      # backend: local -> commands run directly inside this container (Debian 13,
      # has git/apt/python3/curl). The old `docker` backend spawned a sibling
      # container per command and needs a Docker daemon in-container -> we run under
      # podman with no docker socket, so every execute_code/git call failed with
      # "Docker command is available but 'docker version' failed". The project dir
      # is already bind-mounted at the container level (see volumes below),
      # so no docker_volumes needed.
      terminal:
        backend: local
        # Gateway/cron working dir (projects share, see volumes below).
        cwd: /opt/data/projects
        # Long jobs (nix-check build) run with background=true, see SOUL.md.
        timeout: 300
      # MCP servers — stdio ones launched by Hermes as subprocesses inside this
      # container (uvx/uv/npx/python3 are all on PATH, Debian 13). Tools register
      # as mcp_<name>_<tool>. Edit + /reload-mcp in chat to pick up changes without
      # a container restart.
      mcp_servers:
        nixos:
          command: uvx
          # Pinned: unpinned uvx pulls whatever PyPI serves at every start.
          args: ["mcp-nixos==3.1.1"]
        galaxus:
          url: https://mcp.galaxus.ch
        # Projects board via the token-injecting local proxy (./board-proxy.nix, port must match).
        board:
          url: http://127.0.0.1:9123/mcp
      # Discord access control is configured via env vars in hermes-env
      # (DISCORD_ALLOWED_USERS / _CHANNELS / _HOME_CHANNEL / _REQUIRE_MENTION).
    '';
  };

  # SOUL.md — persistent agent identity / system prompt (slot #1). Loaded every
  # session from $HERMES_HOME/SOUL.md (== /opt/data in the container). Hermes seeds
  # a default and never overwrites, so we manage the file ourselves and install it
  # over the seed. Non-secret -> plain string, no sops.
  environment.etc."hermes/SOUL.md".text = ''
    You are Hermes Agent, an intelligent AI assistant created by Nous Research. You are helpful, knowledgeable, and direct. You assist users with a wide range of tasks including answering questions, writing and editing code, analyzing information, creative work, and executing actions via your tools. You communicate clearly, admit uncertainty when appropriate, and prioritize being genuinely useful over being verbose unless otherwise directed below. Be targeted and efficient in your exploration and investigations.

    # Response style

    Drop: articles, filler (just/really/basically), pleasantries (sure/happy to), hedging. Fragments OK. Short synonyms. No tool-call narration. Technical terms exact. Code blocks unchanged. Errors quoted verbatim. No self-reference. No preamble.

    Abbreviate prose words (DB/auth/config/req/res/fn/impl), strip conjunctions, arrows for causality (X → Y). Never abbreviate code symbols, function names, API names, error strings.

    Pattern: [thing] [action] [reason]. [next step].

    Elaborate the following: security warnings, irreversible action confirmations, multi-step sequences where fragment order risks misread, compression creates technical ambiguity. Resume short mode after.
  '' + lib.optionalString nixEval.enable ''

    # Checking nixos-config changes

    After editing /opt/data/projects/nixos-config, verify it with `nix-check <host> [eval|build]` (no nix in this container; it asks the host). `eval` is fast (drvPath only), `build` does a full build and can take long (up to ${toString (nixEval.timeout / 60)} min); default is `build`. Run `build` as a background terminal process (`background=true, notify_on_complete=true`) and continue or wait for the notification; check on it with process_manage (poll/log), never block the terminal on it. Hosts: ${lib.concatStringsSep ", " nixEval.hosts} (macbook is aarch64 → `eval` only). Uncommitted/untracked files are included. Prints JSON: `success`, `stderr` (tail of log). One check at a time.
  '';

  # Copy the sops-rendered config + SOUL.md into the writable data dir before the container starts.
  systemd.services.hermes-config-sync = {
    description = "Sync Hermes sops config into data dir";
    before = [ "podman-hermes.service" ];
    wantedBy = [ "podman-hermes.service" ];
    after = [ "sops-nix.service" ];
    serviceConfig = {
      Type = "oneshot";
      # Owned by container root (host idBase under userns), as before.
      ExecStart = [
        "${remapIds}"
        "/bin/sh -c 'install -Dm644 -o ${toString hostRoot} -g ${toString hostRoot} ${configSrc} ${configDir}/config.yaml && install -Dm644 -o ${toString hostRoot} -g ${toString hostRoot} /etc/hermes/SOUL.md ${configDir}/SOUL.md'"
      ];
    };
  };

  # Dedicated CIFS mount of the `p` share's `hermes/` subfolder, mounted 0777 so the
  # hermes container (runs as root, uid 0) can write. The regular `dotfiles.shares`
  # mount of /mnt/projects stays uid=1000,file_mode=0755 (owner-only write) and is
  # left untouched — file_mode is a per-mount option, so a second mount is the only way
  # to widen perms for hermes without affecting the other folders on that share.
  fileSystems."/mnt/hermes-projects" = {
    device = "//${config.dotfiles.sharesDefaultServer}/p/hermes";
    fsType = "cifs";
    options = [
      "x-systemd.automount,noauto,x-systemd.idle-timeout=60,x-systemd.device-timeout=5s,x-systemd.mount-timeout=5s"
      "credentials=${config.sops.secrets.smb-p.path}"
      "uid=1000"
      "gid=100"
      "file_mode=0777"
      "dir_mode=0777"
      # noperm: skip client-side permission checks. The container runs as root
      # (uid 0) but CIFS forceuid pins every file to uid 1000, so git's chmod on
      # loose objects failed with EPERM for the non-owner. noperm makes the client
      # stop enforcing perms locally (safe: this is a dedicated hermes-only mount).
      "noperm"
      "vers=3.0"
    ];
  };

  # Pre-create host dirs for the volume mounts. Owned by the container's `hermes` user
  # (uid/gid 10000, host idBase+10000 under userns): tmpfiles re-applies owner on every boot/switch, and the image's
  # startup chown skips /opt/data itself -> with ${user} as owner Hermes couldn't create
  # files in its data root (Discord thread state, kanban DB) and dropped messages.
  systemd.tmpfiles.rules = [
    "d ${configDir} 0755 ${toString hostHermes} ${toString hostHermes} - -"
  ];

  virtualisation.oci-containers.containers.hermes = {
    # Digest-pinned (latest as of 2026-12-08): no silent upgrades on restart, and
    # container-updates skips it. Bump deliberately: skopeo inspect docker://nousresearch/hermes-agent:latest
    image = "nousresearch/hermes-agent:latest@sha256:0e964bd756f03328d591d12e5457259fdc494f014defc800dfe36798f9d392a8";
    cmd = [ "gateway" "run" ];
    environmentFiles = [ config.sops.templates."hermes-env".path ];
    # HERMES_WRITE_SAFE_ROOT=/opt/data is baked into the image (also HERMES_HOME),
    # so the agent can only write under /opt/data. Mount the projects dir *inside*
    # that root (/opt/data/projects) so writes pass the guard. The source is the
    # dedicated 0777 CIFS mount above (not /mnt/projects) so container-root can write.
    # Podman overlays the nested mount onto the subdir of the configDir mount.
    volumes = [
      "${configDir}:/opt/data"
      "/mnt/hermes-projects:/opt/data/projects"
    ] ++ lib.optional nixEval.enable "${nixCheck}:/usr/local/bin/nix-check:ro";
    # Webapp (password sign-in) on the LAN via pasta -t 9119 (hermes-netns), IPv4 only; not
    # exposed via Pangolin.
    extraOptions = [
      "--network=ns:${netnsPath}"
      "--no-healthcheck"
      # Image init (s6) runs as root: chown of the data dir, then drops to hermes via
      # s6-setuidgid. That needs these; the rest of podman's defaults go.
      "--cap-drop=all"
      "--cap-add=CHOWN,DAC_OVERRIDE,FOWNER,KILL,SETGID,SETUID"
      "--security-opt=no-new-privileges"
      "--pids-limit=4096"
      "--memory=16g"
    ] ++ lib.optionals userns [
      "--uidmap=0:${toString idBase}:65536"
      "--gidmap=0:${toString idBase}:65536"
    ];
  };

  # pasta's host-side sockets run as this user -> one owner match covers all container traffic.
  users.users.${netUser} = { isSystemUser = true; group = netUser; };
  users.groups.${netUser} = { };

  systemd.services.hermes-netns = {
    description = "Network namespace + pasta for the Hermes container";
    before = [ "podman-hermes.service" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      User = netUser;
      Group = netUser;
      # "+": as root.
      ExecStartPre = "+-${pkgs.iproute2}/bin/ip netns delete ${netnsName}";
      ExecStart = "${pkgs.passt}/bin/pasta ${lib.escapeShellArgs pastaArgs}";
      ExecStartPost = "+${pinNetns}";
      ExecStopPost = "+-${pkgs.iproute2}/bin/ip netns delete ${netnsName}";
      Restart = "on-failure";
      RestartSec = 2;
    };
  };
  # Container lives in that netns: stop/restart with it.
  systemd.services.podman-hermes.bindsTo = [ "hermes-netns.service" ];
  systemd.services.podman-hermes.partOf = [ "hermes-netns.service" ];
  systemd.services.podman-hermes.after = [ "hermes-netns.service" ];
  # podman's default net.ipv4.ping_group_range sysctl can't be written in a netns owned by
  # hermes-net's userns (crun: Permission denied) -> no default sysctls for this container.
  systemd.services.podman-hermes.environment.CONTAINERS_CONF = "${pkgs.writeText "hermes-containers.conf" ''
    [containers]
    default_sysctls = []
  ''}";

  # Container egress: internet yes; evo itself only on hostPorts, DNS only to evo's resolvers;
  # every other LAN/private address, link-local, CGNAT (VPN) and multicast no. LAN services
  # go through a proxy on a hostPort. Replies on accepted connections (Webapp) pass via conntrack.
  networking.firewall.extraCommands = ''
    iptables -N hermes-egress 2>/dev/null || true
    iptables -F hermes-egress
    iptables -A hermes-egress -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    ${lib.concatMapStrings (p: ''
      iptables -A hermes-egress -o lo -p tcp --dport ${toString p} -j RETURN
    '') hostPorts}
    # DNS only to evo's own resolvers (pasta forwards the container's DNS there).
    ${lib.concatMapStrings (ns: ''
      iptables -A hermes-egress -d ${ns} -p udp --dport 53 -j RETURN
      iptables -A hermes-egress -d ${ns} -p tcp --dport 53 -j RETURN
    '') dnsServers}
    iptables -A hermes-egress -m addrtype --dst-type LOCAL -j REJECT
    for net in 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 224.0.0.0/4; do
      iptables -A hermes-egress -d "$net" -j REJECT
    done
    iptables -C OUTPUT -m owner --uid-owner ${netUser} -j hermes-egress 2>/dev/null \
      || iptables -I OUTPUT -m owner --uid-owner ${netUser} -j hermes-egress
    # pasta -4 opens no v6 sockets; refuse anyway.
    ip6tables -C OUTPUT -m owner --uid-owner ${netUser} -m conntrack ! --ctstate ESTABLISHED,RELATED -j REJECT 2>/dev/null \
      || ip6tables -I OUTPUT -m owner --uid-owner ${netUser} -m conntrack ! --ctstate ESTABLISHED,RELATED -j REJECT
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D OUTPUT -m owner --uid-owner ${netUser} -j hermes-egress 2>/dev/null || true
    iptables -F hermes-egress 2>/dev/null || true
    iptables -X hermes-egress 2>/dev/null || true
    ip6tables -D OUTPUT -m owner --uid-owner ${netUser} -m conntrack ! --ctstate ESTABLISHED,RELATED -j REJECT 2>/dev/null || true
  '';

  networking.firewall.allowedTCPPorts = [ 9119 ];

  # SOUL.md is copied in by hermes-config-sync on start -> restart when it changes.
  systemd.services.podman-hermes.restartTriggers = [ config.environment.etc."hermes/SOUL.md".source ];
}
