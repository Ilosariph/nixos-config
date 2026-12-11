{ config, lib, pkgs, ... }:
# Music generation in ComfyUI: ACE-Step 1.5 Turbo (text + lyrics -> song, ~2x realtime on
# the 8060S per AMD). Native in ComfyUI; open the "ACE-Step 1.5 Music Generation AIO"
# template. The all-in-one checkpoint (DiT + Qwen text encoders + VAE) is fetched once
# into the writable checkpoints dir, not the nix store (no hash pinned: HF not reachable
# from where this was written). Delete the file to re-download.
let
  cfg = config.services.comfyui;
  repo = "https://huggingface.co/Comfy-Org/ace_step_1.5_ComfyUI_files/resolve/main";
  models = [
    { dir = "checkpoints"; file = "ace_step_1.5_turbo_aio.safetensors"; url = "${repo}/checkpoints/ace_step_1.5_turbo_aio.safetensors"; }
  ];
  fetch = m: ''
    dst="${cfg.dataDir}/models/${m.dir}/${m.file}"
    if [ ! -s "$dst" ]; then
      mkdir -p "$(dirname "$dst")"
      curl -fL --retry 5 -C - -o "$dst.part" "${m.url}"
      mv "$dst.part" "$dst"
    fi
  '';
in
{
  systemd.services.comfyui-audio-models = {
    description = "Fetch ComfyUI audio model weights";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.curl pkgs.coreutils ];
    # Type=simple: a ~10 GB download must not block switch-to-configuration (oneshot would)
    # nor ComfyUI's start. Refresh the model list (r) in the UI once it lands.
    serviceConfig = {
      Type = "simple";
      RemainAfterExit = true;
      User = cfg.user;
      Group = cfg.group;
      Restart = "on-failure";
      RestartSec = "5min";
    };
    script = lib.concatMapStrings fetch models;
  };
}
