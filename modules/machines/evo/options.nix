{ config, ... }:
let
  home = config.users.users.${config.dotfiles.user.name}.home;
  smb = name: config.sops.secrets."smb-${name}".path;
in
{
  dotfiles.sops.enable = true;
  dotfiles.sops.host = "evo";
  dotfiles.deploy.target.enable = true;
  dotfiles.deploy.target.trustedPublicKeys = [ config.dotfiles.private.nix.mainpcSigningPublicKey ];
  # deploy user only from mainpc (deploys run there).
  dotfiles.deploy.target.from = [ config.dotfiles.private.hosts.mainpc ];
  dotfiles.kernel = "default";
  dotfiles.bootloader.type = "systemd";
  dotfiles.programs.sshAgent = "none";
  dotfiles.services.ssh.enable = true;
  dotfiles.services.heartbeat = {
    enable = true;
    priority = 20;
    peers = { nucserver.wol = true; vps = { }; };
  };
  dotfiles.services.ssh.authorizedKeys = config.dotfiles.private.ssh.authorizedKeys;
  dotfiles.services.fail2ban.enable = true;
  dotfiles.services.hermes.enable = true;
  dotfiles.services.hermes.githubProxy.enable = true;
  dotfiles.services.hermes.userns.enable = true;
  dotfiles.services.hermes.calendar.enable = true;
  dotfiles.services.hermes.approvals.enable = true;
  # LAN web servers from the Hermes container: mainpc without login, rest basic auth.
  dotfiles.services.hermes.web = {
    enable = true;
    noAuthFrom = [ config.dotfiles.private.hosts.mainpc ];
  };
  dotfiles.services.nixEval.enable = true;
  dotfiles.services.pullSwitch.enable = true;
  dotfiles.services.pullSwitch.extraDeployKeys.nix-private = "nix-private-deploy-key";
  dotfiles.services.backup.enable = true;
  dotfiles.services.backup.jobs = [
    {
      name = "docker-configs";
      source = "${home}/docker/";
      destination = "/mnt/docker-backup/evo";
      calendar = "*-*-* 03:00:00";
      mode = "snapshot";
      keep = 3;
    }
    {
      # Container writes as uid 10000 with 0700 dirs (memories, sessions, skills) -> root.
      # projects/ is the CIFS hermes share (not on evo's disk); caches are rebuildable.
      name = "hermes";
      source = "${home}/.hermes/";
      destination = "/mnt/docker-backup/evo-hermes";
      calendar = "*-*-* 03:15:00";
      mode = "snapshot";
      keep = 7;
      user = "root";
      sqlite = true;
      excludes = [ "/projects/" "/cache/" "/.cache/" "/image_cache/" "/audio_cache/" "/lazy-packages/" "/home/.cache/" ];
    }
    {
      # DynamicUser StateDirectory (private/, 0700) -> root. data/cache holds downloaded
      # embedding models, static/ is regenerated on start.
      name = "open-webui";
      source = "/var/lib/private/open-webui/";
      destination = "/mnt/docker-backup/evo-open-webui";
      calendar = "*-*-* 03:30:00";
      mode = "snapshot";
      keep = 7;
      user = "root";
      sqlite = true;
      excludes = [ "/data/cache/" "/static/" ];
    }
  ];
  dotfiles.services.pangolinNewt = {
    enable = true;
    endpoint = "https://${config.dotfiles.private.domains.pangolin}";
    idSecret = "evo-newt-id";
    secretSecret = "evo-newt-secret";
  };
  dotfiles.shares = [
    {
      mountPoint = "/mnt/projects";
      share = "p";
      credentials = smb "p";
      # vid-finder and sortvids keep it busy: expiring would fail every minute.
      extraOptions = [ "x-systemd.idle-timeout=0" ];
    }
    {
      mountPoint = "/mnt/arr";
      share = "arr";
      credentials = smb "arr";
      # Bind-mounted into long-running containers: never expire the mount under them.
      extraOptions = [ "x-systemd.idle-timeout=0" ];
    }
    {
      mountPoint = "/mnt/docker-backup";
      share = "docker-backup";
      credentials = smb "docker-backup";
      # Server rejects native symlinks (rsync code 23); store them as MF symlink files.
      extraOptions = [ "mfsymlinks" ];
    }
  ];
  dotfiles.direnv.shells = [{
    dir = "comfyui";
    shellFile = ../../../shells/comfyui-rocm-gfx1151.nix;
  } {
    dir = "magenta-rt";
    shellFile = ../../../shells/magenta-rt.nix;
  } {
    dir = "ai-toolkit";
    shellFile = ../../../shells/ai-toolkit-rocm-gfx1151.nix;
  }];
	dotfiles.network = {
		hostname = "evo";
		interface = "eno1";
		staticIP = "${config.dotfiles.private.hosts.evo}/24";
		gateway = config.dotfiles.private.lan.gateway;
		wakeOnLan = true;
		lanHosts = [ "nucserver" "vps" "ntpi" ];
	};
}
