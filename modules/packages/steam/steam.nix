{ ... }: {
  flake.nixosModules.steam = { config, lib, pkgs, ... }:
    lib.mkIf config.dotfiles.programs.steam.enable {
      programs.steam = {
        enable = true;
        remotePlay.openFirewall = true;
        dedicatedServer.openFirewall = true;
        localNetworkGameTransfers.openFirewall = true;
        gamescopeSession.enable = true;
      };
      programs.gamescope = {
        enable = true;
        # gamescope's wlroots keyboard ignores the compositor's keymap and falls back to us
        # unless XKB_DEFAULT_* is set. Custom ch-nodead-cflex only lives in the patched xkb dir.
        env = let locale = config.dotfiles.locale; in {
          XKB_DEFAULT_LAYOUT = if locale.xkbLayout == "ch-nodead-cflex" then "ch" else locale.xkbLayout;
        } // lib.optionalAttrs (locale.xkbVariant != "") {
          XKB_DEFAULT_VARIANT = locale.xkbVariant;
        };
      };
      hardware.graphics.enable32Bit = true;
      environment.systemPackages = [ pkgs.protonup-qt ];

      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        xdg.desktopEntries.steam = {
          name = "Steam";
          exec = "steam %U";
          icon = "steam";
          terminal = false;
          type = "Application";
          categories = [ "Network" "FileTransfer" "Game" ];
          mimeType = [ "x-scheme-handler/steam" "x-scheme-handler/steamlink" ];
        };
      };
    };
}
