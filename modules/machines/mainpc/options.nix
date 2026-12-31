{ lib, pkgs, config, ... }:
{
  dotfiles.sops.enable = true;
  dotfiles.sops.host = "mainpc";
  dotfiles.deploy.deployer.installTool = true;
  dotfiles.deploy.deployer.signingKeySecret = "mainpc-nix-signing-key";
  dotfiles.desktop.enable = true;
  dotfiles.programs.vr.enable = true;
  dotfiles.kernel = "gaming";
  dotfiles.programs.steam.enable = true;
  dotfiles.programs.arma.enable = true;
  dotfiles.programs.arma.teamspeak.sink = "sink-comms";
  dotfiles.programs.arma.teamspeak.source = "source-mic";
  dotfiles.programs.opendeck.enable = true;
  dotfiles.audio.routing = "pipewire-virtual";
  dotfiles.audio.outputSink = "alsa_output.usb-Focusrite_Scarlett_2i2_USB_Y8PC38G1576D2F-00.Direct__Direct__sink";
  dotfiles.audio.inputSource = "alsa_input.usb-Focusrite_Scarlett_2i2_USB_Y8PC38G1576D2F-00.Direct__Direct__source";
  dotfiles.audio.quantum = 256;
  dotfiles.audio.sinks = [
    # Default catch-all sink, routed through the compressor+limiter effects bus.
    { name = "apps"; description = "Apps"; effects = true; default = true; }
    # Music goes straight to the Scarlett (uncompressed). Spotify lands here.
    {
      name = "music";
      description = "Music";
      effects = false;
      apps = [
        # Regex (~ prefix) so it matches regardless of case or Nix binary wrapping
        # (e.g. ".spotify-wrapped"). Either matcher routes the stream to music.
        { "application.name" = "~[Ss]potify"; }
        { "application.process.binary" = "~[Ss]potify"; }
      ];
    }
    # Comms through the effects bus; Discord etc. select this sink in-app (no rule).
    { name = "comms"; description = "Comms"; effects = true; }
  ];
  dotfiles.programs.cad.kicad.enable = true;
  dotfiles.programs.cad.freecad.enable = true;
  dotfiles.programs.cad.openscad.enable = true;
  dotfiles.programs.cad.prusa-slicer.enable = true;
  dotfiles.programs.cad.build123d.enable = true;
  dotfiles.programs.thonny.enable = true;
  dotfiles.programs.blog.enable = true;
  dotfiles.programs.yeetmouse.enable = true;
  dotfiles.programs.motorizedFaders.enable = true;
  dotfiles.programs.wol.enable = true;
  dotfiles.programs.agentDeck.enable = true;
  dotfiles.programs.digikeyMcp.enable = true;
  dotfiles.bluetooth.enable = true;
  dotfiles.security.yubikey.enable = true;
  dotfiles.security.yubikey.sudo.enable = true;
  dotfiles.security.yubikey.systemAuth.enable = true;
  dotfiles.windowManager.mainMonitor = "DP-3";
	dotfiles.windowManager.statusbar = "noctalia";
  dotfiles.windowManager.settings = {
    monitors = [
      "DP-3, 3440x1440@120, 0x0, 1"
      "DP-2, 1920x1080@144, -1920x0, 1"
      "HDMI-A-1, 1920x1200@59.95, 3440x0, 1"
    ];
  };
  dotfiles.windowManager.keyboardLayout = "colemak";
  dotfiles.windowManager.settings.execOnce = [
    "opendeck --hide"
    "xrandr --output DP-3 --primary"
    "firefoxpwa site launch 0A780691B320CFD3145B39323E" # Projects Board PWA
  ];
  dotfiles.windowManager.settings.sideMonitorApps = [ "^FFPWA-0A780691B320CFD3145B39323E$" ];
  dotfiles.direnv.shells = let
    shellsDir = config.dotfiles.direnv.shellsDir;
  in [
    {
      dir = "Projects";
      shellFile = shellsDir + "/python312.nix";
    }
    {
      dir = "Projects/motorized-faders";
      shellFile = shellsDir + "/motorized-faders.nix";
    }
    {
      dir = "Projects/nonogram";
      shellFile = shellsDir + "/nonogram.nix";
    }
    {
      dir = "Projects/rate";
      shellFile = shellsDir + "/rate.nix";
    }
    {
      dir = "Projects/sortvids";
      shellFile = shellsDir + "/sortvids.nix";
    }
    {
      dir = "Projects/Website";
      shellFile = shellsDir + "/website.nix";
    }
    {
      dir = "Projects/Website-Admin";
      shellFile = shellsDir + "/website-admin.nix";
    }
    {
      dir = "Projects/proton-drive-sync";
      shellFile = shellsDir + "/node24.nix";
    }
    {
      dir = "Projects/vps-manager";
      shellFile = shellsDir + "/node24.nix";
    }
    {
      dir = "Projects/games-landingpage";
      shellFile = shellsDir + "/games-landingpage.nix";
    }
    {
      dir = "Projects/monkeytype";
      shellFile = shellsDir + "/monkeytype.nix";
    }
    {
      dir = "Projects/sudoku";
      shellFile = shellsDir + "/sudoku.nix";
    }
    {
      dir = "Projects/vid-finder";
      shellFile = shellsDir + "/vid-finder.nix";
    }
    {
      dir = "Projects/vid-viewer";
      shellFile = shellsDir + "/vid-viewer.nix";
    }
    {
      dir = "Projects/comfyui-img-finder";
      shellFile = shellsDir + "/comfyui-img-finder.nix";
    }
    {
      dir = "Projects/desk-pc";
      shellFile = shellsDir + "/build123d.nix";
    }
    {
      dir = "Projects/lora-trainer";
      shellFile = shellsDir + "/lora-trainer.nix";
    }
  ];

  dotfiles.network = {
    hostname = "simon-mainpc";
    interface = "eno1";
    lanHosts = [ "nucserver" "evo" "vps" "ntpi" ];
  };

  # smb-p: groups/smb-p.yaml (evo + mainpc + macbook). smb-scan: hosts/mainpc.yaml.
  # simon_data stays a local file (/etc/nixos/smb-s).
  sops.secrets.smb-p.sopsFile = "${config.dotfiles.sops.groupSecretsDir}/smb-p.yaml";
  sops.secrets.smb-scan = { };

  dotfiles.shares = [
    {
      mountPoint = "/mnt/projects";
      share = "p";
      credentials = config.sops.secrets.smb-p.path;
    }
    {
      mountPoint = "/mnt/simon";
      share = "simon_data";
      credentials = "/etc/nixos/smb-s";
    }
    {
      mountPoint = "/mnt/scan";
      share = "ScansLaserjet";
      server = config.dotfiles.private.lan.scanner;
      credentials = config.sops.secrets.smb-scan.path;
    }
  ];
}
