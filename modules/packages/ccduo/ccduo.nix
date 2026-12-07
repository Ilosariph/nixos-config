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
            # Other mice (Naga, tightarc) aren't grabbed: niri moves the cursor
            # (keeps yeetmouse accel; a grab bypasses it), ccduo follows along.
            # Needs niri's flat accel at speed 0 to stay in sync.
            grab_other_mice = false;
            primary ="/dev/input/by-id/usb-CharaChorder_CharaChorder_CCB_S2_DCB4D9A6563A-if01-event-mouse";
            secondary = "/dev/input/by-id/usb-CharaChorder_CharaChorder_CCB_S2_DCB4D9A65EC2-if01-event-mouse";
          };
          # Left ball scrolls; hold its physical middle button (reports as
          # left click) 400 ms to switch to moving and back. Rewrites keymap
          # slots over serial, RAM only.
          ball_mode = {
            enabled = true;
            default = "scroll";
            toggle_button = "left";
          };
          # Same curve as yeetmouse (shared values), for the grabbed trackballs.
          accel = let a = import ../yeetmouse/_accel.nix; in {
            mode = "jump";
            inherit (a) sensitivity acceleration midpoint smoothness;
            pre_scale = a.preScale;
            smoothing = a.useSmoothing;
          };
          profiles = lib.genAttrs [ "merged" "merged-shift" ] (_: {
            gestures = {
              # No volume gestures.
              east-north = "none";
              east-south = "none";
              # Both mice same direction: Super+scroll vertically,
              # Super+I / Super+N horizontally (repeats while moving).
              north-north = "super+scroll-north";
              south-south = "super+scroll-south";
              east-east = "keys:super+i";
              west-west = "keys:super+n";
            };
          }) // {
            split = {
              # Per report each mouse needs >= aim/100 counts on the axis →
              # higher = only fast flicks merge (default 600).
              gesture_aim_pct = 1200;
              # Merge only via north-south (no warp gestures).
              gestures = {
                east-east = "none";
                west-west = "none";
              };
            };
          };
        };
      };
    };
  };
}
