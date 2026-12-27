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
  wan21 = "${hf}/Comfy-Org/Wan_2.1_ComfyUI_repackaged/resolve/main/split_files";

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

    # 3D worlds (comfyui-splatkit.nix). Workflow 1 (panorama → COLMAP dataset): the files
    # its loaders name (Kijai's Wan I2V 720p fp8 + LightX2V, Comfy-Org text encoder/VAE/
    # CLIP vision), mickmumpitz's ComfyUI-key conversion of the Matrix-3D pano LoRA, and
    # MoGe as models/MoGe/model.pt (what the "auto (download)" choice expects). The
    # workflow stores Windows subfolder paths (wan\...): reselect the files in the loaders.
    { dir = "diffusion_models"; file = "Wan2_1-I2V-14B-720P_fp8_e4m3fn.safetensors"; url = "${hf}/Kijai/WanVideo_comfy/resolve/main/Wan2_1-I2V-14B-720P_fp8_e4m3fn.safetensors"; }
    { dir = "loras"; file = "lightx2v_T2V_14B_cfg_step_distill_v2_lora_rank64_bf16.safetensors"; url = "${hf}/Kijai/WanVideo_comfy/resolve/main/Lightx2v/lightx2v_T2V_14B_cfg_step_distill_v2_lora_rank64_bf16.safetensors"; }
    { dir = "loras"; file = "pano_video_gen_720p_comfy.safetensors"; url = "${hf}/mickmumpitz/Wan2.1-Pano360-LoRA/resolve/main/pano_video_gen_720p_comfy.safetensors"; }
    { dir = "text_encoders"; file = "umt5_xxl_fp8_e4m3fn_scaled.safetensors"; url = "${wan21}/text_encoders/umt5_xxl_fp8_e4m3fn_scaled.safetensors"; }
    { dir = "vae"; file = "wan_2.1_vae.safetensors"; url = "${wan21}/vae/wan_2.1_vae.safetensors"; }
    { dir = "clip_vision"; file = "clip_vision_h.safetensors"; url = "${wan21}/clip_vision/clip_vision_h.safetensors"; }
    { dir = "upscale_models"; file = "4x-UltraSharp.pth"; url = "${hf}/Kim2091/UltraSharp/resolve/main/4x-UltraSharp.pth"; }
    { dir = "MoGe"; file = "model.pt"; url = "${hf}/Ruicheng/moge-vitl/resolve/main/model.pt"; }
    # Workflow 0, text → 360 panorama branch (Krea 2 Turbo + mickmumpitz's 360 ERP LoRA,
    # trigger word img-txt-2-360). The image → panorama branch needs a Qwen-Edit 360 LoRA
    # that isn't published, so it's left out.
    { dir = "diffusion_models"; file = "krea2_turbo_fp8_scaled.safetensors"; url = "${hf}/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_turbo_fp8_scaled.safetensors"; }
    { dir = "text_encoders"; file = "qwen3vl_4b_fp8_scaled.safetensors"; url = "${hf}/Comfy-Org/Krea-2/resolve/main/text_encoders/qwen3vl_4b_fp8_scaled.safetensors"; }
    { dir = "loras"; file = "krea2_t2i_360_erp_lora_v1.safetensors"; url = "${hf}/mickmumpitz/Krea2-360-ERP-LoRAs/resolve/main/krea2_t2i_360_erp_lora_v1.safetensors"; }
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
