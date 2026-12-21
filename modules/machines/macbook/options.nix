{ lib, pkgs, config, ... }:
{
  dotfiles.kernel = "none";
  dotfiles.asahiFairydust.enable = false;
  # Aurora (Omarchy M) kernel + Touch ID, draft (replaces fairydust).
  dotfiles.aurora.enable = true;
  # J293 calibration comes from the Hardware volume's FSCl record, not the raw
  # iSC carve (local patch in aurora.nix).
  dotfiles.aurora.touchId.enable = true;
  dotfiles.sops.enable = true;
  dotfiles.sops.host = "macbook";
  dotfiles.desktop.enable = true;
  # Static /etc/hosts entries: off the home LAN these just fail to connect.
  dotfiles.network.lanHosts = [ "nucserver" "evo" "vps" "ntpi" ];
  # Off the home LAN the NAS (first nameserver) times out on every lookup.
  dotfiles.network.resolved = true;
  dotfiles.programs.tmux.enable = false;
  dotfiles.programs.gnirehtet.enable = true;
  dotfiles.programs.cad.kicad.enable = true;
  dotfiles.windowManager.type = "niri";
  dotfiles.bluetooth.enable = true;
  dotfiles.security.yubikey.enable = true;
  dotfiles.windowManager.mainMonitor = "eDP-1";
	dotfiles.windowManager.statusbar = "noctalia";
  dotfiles.vpn = {
    enable = true;
    accounts = [ "home" "proton" ];
  };
  dotfiles.programs.virtualisation.enable = false;
  dotfiles.windowManager.settings = {
    monitors = [
      "eDP-1, 2560x1600@60.00000, 0x0, 1.3333334"
    ];
  };
  # groups/smb-p.yaml (evo, mainpc, macbook). simon_data stays a local file.
  sops.secrets.smb-p.sopsFile = "${config.dotfiles.sops.groupSecretsDir}/smb-p.yaml";

  # The home VPN stalls for ~15 s at a time; 5 s mounts fail in the gaps.
  dotfiles.sharesMountTimeout = "30s";
  dotfiles.shares = [
    {
      mountPoint = "/mnt/simon";
      share = "simon_data";
      credentials = "/etc/nixos/smb-s";
    }
    {
      mountPoint = "/mnt/projects";
      share = "p";
      credentials = config.sops.secrets.smb-p.path;
    }
  ];
  dotfiles.direnv.shells = let
    shellsDir = config.dotfiles.direnv.shellsDir;
  in [
    {
      dir = "Projects";
      shellFile = shellsDir + "/python312.nix";
    }
    {
      dir = "Projects/touchbar";
      shellFile = shellsDir + "/touchbar.nix";
    }
    {
      dir = "Projects/nonogram";
      shellFile = shellsDir + "/nonogram.nix";
    }
    {
      dir = "Projects/sudoku";
      shellFile = shellsDir + "/sudoku.nix";
    }
  ];
}
