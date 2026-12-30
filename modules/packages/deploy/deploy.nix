{ inputs, config, ... }:
let
  lib = inputs.nixpkgs.lib;

  allConfigs = config.flake.nixosConfigurations;

  deployableConfigs = lib.filterAttrs
    (_: nixosCfg: nixosCfg.config.dotfiles.deploy.target.enable)
    allConfigs;

  resolveHostname = name: nixosCfg:
    let d = nixosCfg.config.dotfiles; in
      if d.deploy.target.hostname != null then d.deploy.target.hostname
      else if d.network.staticIP != null then lib.head (lib.splitString "/" d.network.staticIP)
      else if d.network.hostname != null then d.network.hostname
      else throw "deploy: ${name} has deploy.target.enable but no resolvable hostname";

  mkNode = name: nixosCfg:
    let
      d = nixosCfg.config.dotfiles;
      system = nixosCfg.pkgs.stdenv.hostPlatform.system;
      activationUser = d.deploy.target.user;
      sshUser = if d.deploy.target.sshUser != null then d.deploy.target.sshUser else activationUser;
    in {
      hostname = resolveHostname name nixosCfg;
      remoteBuild = d.deploy.target.remoteBuild;
      inherit sshUser;
      # The target's own sshd port. deploy.sh falls back to 22 while a host
      # still runs a config from before the port change.
      sshOpts = [ "-p" (toString d.services.ssh.port) ];
      profiles.system = {
        user = "root";
        path = inputs.deploy-rs.lib.${system}.activate.nixos nixosCfg;
      };
    };

  deployNodes = lib.mapAttrs mkNode deployableConfigs;
in {
  flake.nixosModules.deploy = { config, lib, pkgs, ... }:
    let
      t = config.dotfiles.deploy.target;
      dep = config.dotfiles.deploy.deployer;
    in
    lib.mkMerge [
      (lib.mkIf dep.installTool {
        environment.systemPackages = [ pkgs.deploy-rs ];

        # deploy.sh roots each host's last deployed toplevel here, so nh clean
        # (which only prunes gcroots/auto) can't force from-source rebuilds.
        systemd.tmpfiles.rules = [
          "d /nix/var/nix/gcroots/deploy 0755 ${config.dotfiles.user.name} users -"
        ];

        sops = lib.mkIf (dep.signingKeySecret != null) {
          secrets.${dep.signingKeySecret} = {
            path = "/etc/nix/signing-key.sec";
            owner = "root";
            mode = "0400";
          };
        };

        nix.settings.secret-key-files = lib.mkIf (dep.signingKeySecret != null)
          [ "/etc/nix/signing-key.sec" ];
      })

      (lib.mkIf t.enable {
        # deploy-rs logs in as its own user, so a process running as the main
        # user can't use these rules (any store path's switch-to-configuration
        # = root). The main user keeps password sudo.
        users.users.${t.user} = {
          isSystemUser = true;
          group = t.user;
          useDefaultShell = true;
          home = "/var/empty";
          openssh.authorizedKeys.keys = map
            (k: lib.optionalString (t.from != [ ]) ''from="${lib.concatStringsSep "," t.from}" '' + k)
            t.authorizedKeys;
        };
        users.groups.${t.user} = { };

        security.sudo.extraRules = [{
          users = [ t.user ];
          commands = [
            { command = "/nix/store/*/bin/switch-to-configuration *"; options = [ "NOPASSWD" ]; }
            { command = "/nix/store/*/activate-rs *"; options = [ "NOPASSWD" ]; }
            { command = "/nix/store/*/*/activate-rs *"; options = [ "NOPASSWD" ]; }
            { command = "/nix/store/*/deploy-rs-activate *"; options = [ "NOPASSWD" ]; }
            { command = "/nix/store/*/*/deploy-rs-activate *"; options = [ "NOPASSWD" ]; }
            { command = "/run/current-system/sw/bin/rm /tmp/deploy-rs*"; options = [ "NOPASSWD" ]; }
            { command = "/bin/rm /tmp/deploy-rs*"; options = [ "NOPASSWD" ]; }
          ];
        }];
      })

      (lib.mkIf (t.trustedPublicKeys != []) {
        # Setting the option drops its cache.nixos.org default, so re-add it.
        nix.settings.trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
        ] ++ t.trustedPublicKeys;
      })
    ];

  flake.deploy.nodes = deployNodes;

  # Only the flake's own systems (deploy-rs.lib also has darwin ones, which
  # nixpkgs no longer evaluates).
  flake.checks = lib.genAttrs config.systems
    (system: inputs.deploy-rs.lib.${system}.deployChecks { nodes = deployNodes; });
}
