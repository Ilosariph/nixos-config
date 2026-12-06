{ config, pkgs, ... }:
{
  imports = [
    ./ollama.nix
  ];

  sops.secrets = {
    smb-p.sopsFile = "${config.dotfiles.sops.groupSecretsDir}/smb-p.yaml";
    smb-arr.sopsFile = config.dotfiles.sops.smbSecretsFile;
    smb-docker-backup.sopsFile = config.dotfiles.sops.smbSecretsFile;
  };

  environment.systemPackages = with pkgs; [
    nodejs_22
    rocmPackages.rocminfo
    rocmPackages.rocm-smi
  ];

  boot.kernel.sysctl = {
    "vm.max_map_count" = 1048576;
    "vm.swappiness" = 10;
  };

  hardware.graphics.enable = true;

	# Enable ROCm support for AMD GPUs
	systemd.tmpfiles.rules = [
	  "L+    /opt/rocm/hip   -    -    -     -    ${pkgs.rocmPackages.clr}"
	];

	hardware.graphics.extraPackages = with pkgs; [
	  rocmPackages.clr.icd
	];
}
