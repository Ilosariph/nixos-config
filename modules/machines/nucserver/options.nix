{ config, pkgs, ... }:
let
  smb = name: config.sops.secrets."smb-${name}".path;
in
{
  dotfiles.sops.enable = true;
  dotfiles.sops.host = "nucserver";
  dotfiles.deploy.target.enable = true;
  dotfiles.deploy.target.trustedPublicKeys = [ config.dotfiles.private.nix.mainpcSigningPublicKey ];
  # deploy user only from mainpc (deploys run there).
  dotfiles.deploy.target.from = [ config.dotfiles.private.hosts.mainpc ];
  dotfiles.kernel = "stable";
  dotfiles.bootloader.type = "grub";
  dotfiles.bootloader.grubDevice = "/dev/nvme0n1";
  dotfiles.programs.sshAgent = "none";
  dotfiles.services.ssh.enable = true;
  dotfiles.services.heartbeat = {
    enable = true;
    priority = 10;
    peers = { evo.wol = true; vps = { }; };
  };
  dotfiles.services.ssh.authorizedKeys = config.dotfiles.private.ssh.authorizedKeys;
  # sshd is covered by CrowdSec (crowdsec.nix).
  dotfiles.services.fail2ban.enable = false;
  dotfiles.services.pullSwitch.enable = true;
  dotfiles.services.pullSwitch.extraDeployKeys.nix-private = "nix-private-deploy-key";
  dotfiles.services.pangolinNewt = {
    enable = true;
    endpoint = "https://${config.dotfiles.private.domains.pangolin}";
    idSecret = "nucserver-newt-id";
    secretSecret = "nucserver-newt-secret";
  };
  dotfiles.services.backup.enable = true;
  dotfiles.services.backup.jobs = [
    {
      # Same mirror as the old docker-backup.sh cron job. Root: some stack dirs
      # are root- or container-owned.
      name = "docker-configs";
      source = "/home/simon/docker/";
      destination = "/mnt/docker-backup/nucserver";
      calendar = "*-*-* 03:00:00";
      mode = "sync";
      user = "root";
      sqlite = true;
    }
  ];
  # Services bind-mount these: idle-timeout=0 (last value wins over the shares
  # module's 60s) so the mount under a running service never expires.
  # gid 1000 is the media group the services run as.
  dotfiles.shares = [
    {
      mountPoint = "/mnt/arr";
      share = "arr";
      credentials = smb "arr";
      gid = 1000;
      extraOptions = [ "x-systemd.idle-timeout=0" ];
    }
    {
      mountPoint = "/mnt/docker-backup";
      share = "docker-backup";
      credentials = smb "docker-backup";
      gid = 1000;
      # Server rejects native symlinks (rsync code 23); store them as MF symlink files.
      extraOptions = [ "mfsymlinks" "x-systemd.idle-timeout=0" ];
    }
  ];
  dotfiles.network = {
    hostname = "nucserver";
    interface = "eno1";
    staticIP = "${config.dotfiles.private.hosts.nucserver}/24";
    gateway = config.dotfiles.private.lan.gateway;
    wakeOnLan = true;
    lanHosts = [ "evo" "vps" "ntpi" ];
  };
}
