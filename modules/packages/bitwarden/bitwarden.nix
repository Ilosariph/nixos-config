{ ... }: {
  flake.nixosModules.bitwarden = { config, lib, pkgs, ... }:
    lib.mkIf config.dotfiles.programs.bitwarden.enable {
      # Desktop app; its SSH agent (Settings → Enable SSH agent) listens on
      # ~/.bitwarden-ssh-agent.sock, wired up in git.nix via dotfiles.programs.sshAgent.
      environment.systemPackages = [ pkgs.bitwarden-desktop ];
    };
}
