{ inputs, ... }: {
  flake.nixosModules.ccduo = { config, lib, ... }: {
    imports = [ inputs.ccduo.nixosModules.default ];

    config = lib.mkIf config.dotfiles.programs.ccduo.enable {
      # input + uinput groups (grab mice, inject keys/wheel), user service
      # bound to graphical-session.target. Re-login after first switch.
      programs.ccduo = {
        enable = true;
        users = [ config.dotfiles.user.name ];
      };

      # Full reference: `ccduo default-config`. Hot-reloaded by the daemon.
      home-manager.users.${config.dotfiles.user.name} = { pkgs, ... }: {
        xdg.configFile."ccduo/config.toml".source = (pkgs.formats.toml { }).generate "ccduo.toml" {
          devices = {
            # Two CharaChorder CCB S2 trackballs (identical names → by-id
            # paths). Swap if hands are reversed; `ccduo list-devices`.
            # Other mice (Naga, tightarc) stay usable, driving the primary cursor.
            primary = "/dev/input/by-id/usb-CharaChorder_CharaChorder_CCB_S2_DCB4D9A6563A-if01-event-mouse";
            secondary = "/dev/input/by-id/usb-CharaChorder_CharaChorder_CCB_S2_DCB4D9A65EC2-if01-event-mouse";
          };
          # No volume gestures (east-north / east-south).
          profiles = lib.genAttrs [ "merged" "merged-shift" ] (_: {
            gestures = {
              east-north = "none";
              east-south = "none";
            };
          });
        };
      };
    };
  };
}
