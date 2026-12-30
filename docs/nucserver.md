# nucserver

Home server: docker compose stacks, media and backups on the NAS. Config in
`modules/machines/nucserver/`; service-specific modules and the full doc
(day to day, Ubuntu → NixOS migration) are in nix-private (`docs/nucserver.md`).
IP from `private.nix` (`hosts.nucserver`).

| File | What |
|---|---|
| `options.nix` | dotfiles options: network, shares, newt, backup jobs, deploy |
| `configuration.nix` | firewall, docker, user password, secrets, cold reboot |
| `crowdsec.nix` | CrowdSec + firewall bouncer: sshd (no fail2ban here) |
| `disko.nix` | GPT: BIOS boot + ESP + LUKS/ext4 root, boots BIOS or UEFI |
