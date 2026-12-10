{ ... }: {
  flake.nixosModules.virtualisation = { config, pkgs, lib, ... }:
    let
      isEnabled = config.dotfiles.programs.virtualisation.enable;
    in lib.mkIf isEnabled {
      virtualisation.libvirtd = {
        enable = true;
        qemu.swtpm.enable = true;
      };
      users.groups.libvirtd.members = [ config.dotfiles.user.name ];
      users.groups.kvm.members = [ config.dotfiles.user.name ];

      home-manager.users.${config.dotfiles.user.name} = {
        home.packages = with pkgs; [ virt-manager virt-viewer ];
      };
    };
}
