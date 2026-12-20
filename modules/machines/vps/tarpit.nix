# SSH tarpit (endlessh-go) on 22 once sshd has moved off it
# (dotfiles.services.ssh.keepPort22 = false): sends an endless pre-banner, one
# junk line every 10s, so scanners hang instead of finding the real port.
# Connections feed CrowdSec (vps/ssh-tarpit in crowdsec.nix).
{ config, lib, ... }:
let
  enable = !lib.elem 22 config.services.openssh.ports;
in
{
  services.endlessh-go = {
    inherit enable;
    port = 22;
    listenAddress = "[::]"; # dual stack
    openFirewall = true;
    extraOptions = [
      "-v=1" # ACCEPT/CLOSE lines for CrowdSec
      "-interval_ms=10000"
      "-max_clients=4096"
    ];
  };
  # Fixed program name for the CrowdSec parser (syslog-logs → evt.Parsed.program).
  systemd.services.endlessh-go = lib.mkIf enable {
    serviceConfig.SyslogIdentifier = "endlessh-go";
  };
}
