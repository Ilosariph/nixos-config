{ ... }: {
  flake.nixosModules.ssh = { config, lib, ... }:
    let
      cfg = config.dotfiles.services.ssh;
    in
    {
      services.openssh.enable = cfg.enable;
      # openFirewall (default) opens these; fail2ban's sshd jail follows them.
      services.openssh.ports = lib.unique ([ cfg.port ] ++ lib.optional cfg.keepPort22 22);
      # Keys only, no root.
      services.openssh.settings = {
        PermitRootLogin = "no";
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
      };

      users.users.${config.dotfiles.user.name}.openssh.authorizedKeys.keys =
        cfg.authorizedKeys;
    };
}
