# Apprise API for Immich notifications (Administration -> Notification settings
# -> Apprise: URL http://apprise:8000, Config ID immich; users pick "Send to" tag
# discord). Joins the docker `proxy` network Immich is on; no host port (8000 is
# taken on the host). Config is stateful "simple" mode: /config/immich.cfg,
# rendered from sops, locked against changes through the API/UI.
# Update = bump the tag + deploy.
{ config, ... }:
let
  user = config.dotfiles.user.name;
  docker = "${config.virtualisation.docker.package}/bin/docker";
  stateDir = "/var/lib/apprise";
in
{
  virtualisation.oci-containers.backend = "docker";
  virtualisation.oci-containers.containers.apprise = {
    image = "docker.io/caronc/apprise:2.4.0";
    environment = {
      APPRISE_STATEFUL_MODE = "simple";
      APPRISE_CONFIG_LOCK = "yes";
      APPRISE_DEFAULT_CONFIG_ID = "immich";
      PUID = "1000";
      PGID = "100";
    };
    volumes = [
      "${stateDir}:/config"
      "${config.sops.templates."apprise-immich.cfg".path}:/config/immich.cfg:ro"
    ];
    networks = [ "proxy" ];
  };

  # `proxy` is external to the compose stacks; create it if missing so this
  # container doesn't depend on a stack having run first.
  systemd.services.docker-apprise.preStart = ''
    ${docker} network inspect proxy >/dev/null 2>&1 || ${docker} network create proxy
  '';

  # Store dir must be writable by PUID 1000.
  systemd.tmpfiles.rules = [ "d ${stateDir} 0750 ${user} users -" ];

  sops.secrets.apprise-discord-webhook = { };
  sops.templates."apprise-immich.cfg" = {
    owner = user;
    content = ''
      discord=${config.sops.placeholder.apprise-discord-webhook}
    '';
    restartUnits = [ "docker-apprise.service" ];
  };
}
