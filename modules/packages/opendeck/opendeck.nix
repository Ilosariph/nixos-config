{ ... }: {
  flake.nixosModules.opendeck = { config, lib, pkgs, ... }:
    let
      opendeck = pkgs.callPackage ./_package.nix { };
    in
    lib.mkIf config.dotfiles.programs.opendeck.enable {
      # uaccess rules for Elgato Stream Decks (USB + hidraw)
      services.udev.packages = [ opendeck ];
      home-manager.users.${config.dotfiles.user.name} = { ... }: {
        home.packages = [ opendeck ];
      };
    };
}
