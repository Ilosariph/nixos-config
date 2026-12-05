{ ... }: {
  flake.nixosModules.wallpapers = { config, pkgs, lib, ... }:
    lib.mkIf config.dotfiles.desktop.enable {
      home-manager.users.${config.dotfiles.user.name} = { ... }:
        let
          wallpaperStore = pkgs.runCommand "wallpapers" { } ''
            mkdir -p $out
            cp -r ${config.dotfiles.wallpapers.directory}/. $out/
          '';
          # Muted loop, cropped to fill; -p pauses while the wallpaper is covered.
          mpvOpts = lib.concatStringsSep " " [
            "no-audio"
            "loop-file=inf"
            "hwdec=auto-safe"
            "panscan=1.0"
            "keepaspect=yes"
            "osc=no"
          ];
          videoService = output: file: {
            name = "mpvpaper-${output}";
            value = {
              Unit = {
                Description = "Video wallpaper on ${output}";
                After = [ "graphical-session.target" ];
                PartOf = [ "graphical-session.target" ];
              };
              Service = {
                ExecStart = "${lib.getExe pkgs.mpvpaper} -p -o ${lib.escapeShellArg mpvOpts} ${output} ${file}";
                Restart = "on-failure";
                RestartSec = 5;
              };
              Install.WantedBy = [ "graphical-session.target" ];
            };
          };
        in {
          home.sessionVariables.WALLPAPER_DIR = "${wallpaperStore}";
          systemd.user.services = lib.mapAttrs' videoService config.dotfiles.wallpapers.videos;
        };
    };
}
