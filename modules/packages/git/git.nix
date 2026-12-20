{ ... }: {
  flake.nixosModules.git = { config, lib, pkgs, ... }: {
    # gnome-keyring pulls in gcr-ssh-agent, whose socket unit sets SSH_AUTH_SOCK in
    # the systemd user env and so overrides the bitwarden/1password socket.
    services.gnome.gcr-ssh-agent.enable = lib.mkIf (config.dotfiles.programs.sshAgent != "none") false;

    home-manager.users.${config.dotfiles.user.name} = { lib, pkgs, osConfig, ... }:
      let
        agent = osConfig.dotfiles.programs.sshAgent;
        agentSock = {
          bitwarden = ".bitwarden-ssh-agent.sock";
          "1password" = ".1password/agent.sock";
        }.${agent} or null;
        identityAgent = lib.mkIf (agentSock != null) "~/${agentSock}";
        # ssh-keygen signs via the agent (git passes -U for literal keys); pin the
        # socket so signing works even where SSH_AUTH_SOCK points elsewhere.
        bwSshSign = pkgs.writeShellScript "bw-ssh-sign" ''
          SSH_AUTH_SOCK="$HOME/${agentSock}" exec ${pkgs.openssh}/bin/ssh-keygen "$@"
        '';
        signProgram = {
          bitwarden = "${bwSshSign}";
          "1password" = lib.getExe' pkgs._1password-gui "op-ssh-sign";
        }.${agent} or null;
        priv = osConfig.dotfiles.private;
        # Host alias -> public keys ssh may offer there (IdentitiesOnly). Servers
        # default to the keys they authorize; private.nix ssh.pinnedKeys adds/overrides
        # (e.g. github.com). Hosts not listed stay unpinned (agent offers all keys).
        serverKeys = priv.ssh.authorizedKeys or [ ];
        pinnedKeys = {
          nucserver = serverKeys;
          evo = serverKeys;
          laptopserver = serverKeys;
          vps = priv.vps.authorizedKeys or [ ];
        } // lib.mapAttrs (_: lib.toList) (priv.ssh.pinnedKeys or { });
        pinned = lib.filterAttrs (_: ks: ks != [ ]) pinnedKeys;
        # Servers listen on private.nix ssh.port. Also match their IPs (deploy-rs
        # connects by IP). HostKeyAlias keeps the known_hosts entries from port
        # 22 valid, so the new port doesn't ask to trust the host key again.
        sshPort = priv.ssh.port or 22;
        serverAddrs = lib.filterAttrs (_: a: a != null) {
          nucserver = priv.hosts.nucserver or null;
          evo = priv.hosts.evo or null;
          laptopserver = priv.hosts.laptopserver or null;
          vps = priv.vps.ipv4 or null;
        };
        serverHosts = [ "nucserver" "evo" "laptopserver" "vps" ] ++ lib.attrValues serverAddrs;
        portBlocks = lib.optionalAttrs (sshPort != 22) (lib.genAttrs (lib.unique serverHosts)
          (h: { Port = sshPort; HostKeyAlias = h; }));
        pubPath = host: i: ".ssh/pinned/${host}-${toString i}.pub";
        identityFiles = host: lib.imap0 (i: _: "~/${pubPath host i}") pinned.${host};
      in {
        home.sessionVariables = lib.mkIf (agentSock != null) { SSH_AUTH_SOCK = "$HOME/${agentSock}"; };
        systemd.user.sessionVariables = lib.mkIf (agentSock != null) { SSH_AUTH_SOCK = "%h/${agentSock}"; };

        home.file = lib.listToAttrs (lib.concatLists (lib.mapAttrsToList (host: ks:
          lib.imap0 (i: k: lib.nameValuePair (pubPath host i) { text = "${k}\n"; }) ks) pinned));

        programs.ssh = {
          enable = true;
          enableDefaultConfig = false;
          settings = lib.recursiveUpdate portBlocks (lib.mapAttrs (host: _: {
            IdentityFile = identityFiles host;
            IdentitiesOnly = true;
          }) pinned) // {
            "nucserver" = {
              ForwardAgent = true;
              ServerAliveInterval = 0;
              ServerAliveCountMax = 3;
              Compression = false;
              AddKeysToAgent = "no";
              HashKnownHosts = false;
              ControlMaster = "no";
              ControlPersist = "no";
              IdentityAgent = identityAgent;
            } // lib.optionalAttrs (pinned ? nucserver) {
              IdentityFile = identityFiles "nucserver";
              IdentitiesOnly = true;
            } // portBlocks.nucserver or { };
            "*" = lib.hm.dag.entryAfter ([ "nucserver" ] ++ lib.attrNames pinned ++ lib.attrNames portBlocks) {
              ForwardAgent = false;
              ServerAliveInterval = 0;
              ServerAliveCountMax = 3;
              Compression = false;
              AddKeysToAgent = "no";
              HashKnownHosts = false;
              ControlMaster = "no";
              ControlPersist = "no";
              IdentityAgent = identityAgent;
            };
          };
        };

        programs.git = {
          enable = true;
          signing.format = "openpgp";
          settings = {
            gpg = {
              format = "ssh";
            };
            # "none" (servers): git's default ssh-keygen + forwarded agent
            "gpg \"ssh\"" = lib.mkIf (signProgram != null) {
              program = signProgram;
            };
            commit = {
              gpgsign = true;
            };
            user = {
              name = "Ilosariph";
              email = "71074737+Ilosariph@users.noreply.github.com";
              signingKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDk/LW0RX25BW64tJrsU7VFMqlSPR6zto9lAYghBLvie";
            };
            init = {
              defaultBranch = "main";
            };
          };
        };
      };
  };
}
