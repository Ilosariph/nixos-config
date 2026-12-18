{ config, lib, pkgs, ... }:
# Model weights for evo's ComfyUI, fetched once into the writable model dirs under
# dataDir (not the nix store: HF isn't reachable from where this was written, so no
# hashes are pinned). Delete a file to re-download it. Refresh the model list (r) in
# the UI once a download lands.
let
  cfg = config.services.comfyui;

  aceStep = "https://huggingface.co/Comfy-Org/ace_step_1.5_ComfyUI_files/resolve/main";
  qwen21 = "https://huggingface.co/Comfy-Org/Qwen-Image-2.1/resolve/main";
  hf = "https://huggingface.co";

  models = [
    # Music: ACE-Step 1.5 Turbo AIO (DiT + Qwen text encoders + VAE in one file).
    # Template: "ACE-Step 1.5 Music Generation AIO".
    { dir = "checkpoints"; file = "ace_step_1.5_turbo_aio.safetensors"; url = "${aceStep}/checkpoints/ace_step_1.5_turbo_aio.safetensors"; }

    # Qwen-Image 2.1: one checkpoint for text-to-image and editing with up to 16
    # reference images (templates wire 10). The int8_convrot files are what the
    # templates load; comfy-kitchen has eager (non-CUDA) kernels for them, so they
    # run on ROCm. Templates: image_qwen_image_2_1_image_edit / _t2i.
    { dir = "diffusion_models"; file = "qwen_image_2.1_int8_convrot.safetensors"; url = "${qwen21}/diffusion_models/qwen_image_2.1_int8_convrot.safetensors"; }
    { dir = "text_encoders"; file = "qwen3vl_8b_int8_convrot.safetensors"; url = "${qwen21}/text_encoders/qwen3vl_8b_int8_convrot.safetensors"; }
    # Prompt enhancers wired into the edit (i2i) and text-to-image (t2i) templates.
    { dir = "text_encoders"; file = "qwen3.5_9b_qwen_image_2.1_pe_i2i.int8_convrot.safetensors"; url = "${qwen21}/text_encoders/qwen3.5_9b_qwen_image_2.1_pe_i2i.int8_convrot.safetensors"; }
    { dir = "text_encoders"; file = "qwen3.5_9b_qwen_image_2.1_pe_t2i.int8_convrot.safetensors"; url = "${qwen21}/text_encoders/qwen3.5_9b_qwen_image_2.1_pe_t2i.int8_convrot.safetensors"; }
    { dir = "vae"; file = "qwen_image_2.1_vae_bf16.safetensors"; url = "${qwen21}/vae/qwen_image_2.1_vae_bf16.safetensors"; }
    # Turbo LoRA on the base checkpoint: 8 steps, cfg 1 (LoraLoaderModelOnly). Used
    # instead of the separate turbo checkpoint so character LoRAs (trained on base)
    # stack on it.
    { dir = "loras"; file = "qwen_image_2.1_turbo_lora_avg_rank_178_bf16.safetensors"; url = "${qwen21}/loras/qwen_image_2.1_turbo_lora_avg_rank_178_bf16.safetensors"; }

    # Character LoRA datasets: template "1-Click Multiple Character Angles"
    # (templates-1_click_multiple_character_angles-v1.0) renders one photo from many
    # camera angles on Qwen-Image-Edit-2511 + fal's Multiple-Angles LoRA, 4-step
    # Lightning. Files that template loads, except the diffusion model: fp8mixed
    # (20 GB) instead of the template's bf16 (41 GB), which doesn't fit evo's ~31 GB
    # system RAM while loading and swaps ComfyUI into a hang. Pick it in the
    # template's Load Diffusion Model node.
    { dir = "diffusion_models"; file = "qwen_image_edit_2511_fp8mixed.safetensors"; url = "${hf}/Comfy-Org/Qwen-Image-Edit/resolve/main/split_files/diffusion_models/qwen_image_edit_2511_fp8mixed.safetensors"; }
    { dir = "text_encoders"; file = "qwen_2.5_vl_7b_fp8_scaled.safetensors"; url = "${hf}/Comfy-Org/HunyuanVideo_1.5_repackaged/resolve/main/split_files/text_encoders/qwen_2.5_vl_7b_fp8_scaled.safetensors"; }
    { dir = "vae"; file = "qwen_image_vae.safetensors"; url = "${hf}/Comfy-Org/Qwen-Image_ComfyUI/resolve/main/split_files/vae/qwen_image_vae.safetensors"; }
    { dir = "loras"; file = "qwen-image-edit-2511-multiple-angles-lora.safetensors"; url = "${hf}/fal/Qwen-Image-Edit-2511-Multiple-Angles-LoRA/resolve/main/qwen-image-edit-2511-multiple-angles-lora.safetensors"; }
    { dir = "loras"; file = "Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors"; url = "${hf}/lightx2v/Qwen-Image-Edit-2511-Lightning/resolve/main/Qwen-Image-Edit-2511-Lightning-4steps-V1.0-bf16.safetensors"; }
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
  systemd.services.comfyui-models = {
    description = "Fetch ComfyUI model weights";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.curl pkgs.coreutils ];
    # Type=simple: multi-GB downloads must not block switch-to-configuration (oneshot
    # would) nor ComfyUI's start.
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
