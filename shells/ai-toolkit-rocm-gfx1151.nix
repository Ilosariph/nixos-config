# ai-toolkit (ostris) devshell for LoRA training on evo (gfx1151 / Strix Halo)
#
# Used for character LoRAs on Qwen-Image 2.1 (arch qwen_image_2): the one trainer that
# supports 2.1 (musubi-tuner stops at Edit-2511). The LoRA loads in ComfyUI with
# LoraLoaderModelOnly, for text-to-image and for edit workflows alike.
#
# ai-toolkit's own run_linux.sh installs ROCm 7.1 torch, which SEGVs on gfx1151
# (see modules/machines/evo/comfyui.nix), so the venv is built by hand with AMD's
# gfx1151 wheels.
#
# First-time setup (inside the shell):
#   git clone https://github.com/ostris/ai-toolkit && cd ai-toolkit
#   uv venv && source .venv/bin/activate
#   uv pip install torch torchvision torchaudio --index-url https://repo.amd.com/rocm/whl/gfx1151/
#   uv pip install -r requirements.txt
#   python -c 'import torch; print(torch.__version__, torch.cuda.is_available())'   # +rocm, True
#   (if requirements pulled a CUDA torch over it, re-run the torch line)
#
# Train a character LoRA:
#   mkdir -p datasets/<name>      # 15-30 images + same-name .txt captions, use [trigger] in them
#   cp qwen-image-2.1-character.yaml config/<name>.yaml   # set name, trigger_word, folder_path
#   cd ai-toolkit && python run.py ../config/<name>.yaml
#   → ai-toolkit/output/<name>/<name>.safetensors (+ samples/ every 250 steps)
#   sudo install -o comfyui -g comfyui -m 644 output/<name>/<name>.safetensors /var/lib/comfyui/models/loras/
# Weights download from HF on first run (~30 GB, ~/.cache/huggingface).
# CLI only: the web UI needs prisma engines, which don't run on NixOS unpatched.

{ pkgs ? import <nixpkgs> { config.allowUnfree = true; }, ... }:

let
  python = pkgs.python312;
  libraryPath = with pkgs; lib.makeLibraryPath [
    stdenv.cc.cc.lib
    glibc
    zlib
    libGL
    glib
    libdrm
    numactl
    elfutils
  ];

  # Starting point for a character LoRA. Memory is plentiful (128 GB unified), so no
  # quantization and plain AdamW: both avoid CUDA-only kernels (torchao/bitsandbytes).
  exampleConfig = pkgs.writeText "qwen-image-2.1-character.yaml" ''
    ---
    job: extension
    config:
      name: "my_character_v1"
      process:
        - type: "sd_trainer"
          training_folder: "output"
          device: cuda:0
          trigger_word: "ch4r"
          network:
            type: "lora"
            linear: 32
            linear_alpha: 32
          save:
            dtype: bf16
            save_every: 250
            max_step_saves_to_keep: 4
          datasets:
            - folder_path: "@DATASETS@/my_character"
              caption_ext: "txt"
              caption_dropout_rate: 0.05
              cache_latents_to_disk: true
              resolution: [ 512, 768, 1024 ]
          train:
            batch_size: 1
            cache_text_embeddings: true
            steps: 2000
            gradient_accumulation: 1
            train_unet: true
            train_text_encoder: false
            gradient_checkpointing: true
            noise_scheduler: "flowmatch"
            optimizer: "adamw"
            lr: 1e-4
            dtype: bf16
          model:
            name_or_path: "Comfy-Org/Qwen-Image-2.1"
            arch: "qwen_image_2"
            quantize: false
            quantize_te: false
          sample:
            sampler: "flowmatch"
            sample_every: 250
            width: 1024
            height: 1024
            prompts:
              - "[trigger] standing in a forest clearing, full body"
              - "[trigger] sitting at a cafe table, close-up portrait"
              - "[trigger] walking down a rainy city street at night"
            neg: ""
            seed: 42
            walk_seed: true
            guidance_scale: 4
            sample_steps: 30
    meta:
      name: "[name]"
      version: "1.0"
  '';
in

pkgs.mkShell {
  buildInputs = with pkgs; [
    python
    uv
    git
    ffmpeg
    rocmPackages.rocm-smi
    rocmPackages.rocminfo
  ];

  shellHook = ''
    export LD_LIBRARY_PATH="${libraryPath}:$LD_LIBRARY_PATH"
    export UV_PYTHON="${python}/bin/python3.12"
    export UV_PYTHON_DOWNLOADS=never

    # gfx1151 settings, as in the ComfyUI shell
    unset CUDA_VISIBLE_DEVICES
    export HIP_VISIBLE_DEVICES=0
    export HSA_OVERRIDE_GFX_VERSION=11.5.1
    export TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1
    export TORCH_BLAS_PREFER_HIPBLASLT=1

    mkdir -p config datasets
    [ -e qwen-image-2.1-character.yaml ] || \
      sed "s|@DATASETS@|$PWD/datasets|" ${exampleConfig} > qwen-image-2.1-character.yaml
    [ -f ai-toolkit/.venv/bin/activate ] && source ai-toolkit/.venv/bin/activate

    echo "ai-toolkit shell (ROCm gfx1151). Setup/usage: head -26 shell.nix"
  '';
}
