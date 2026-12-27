{ pkgs, config, ... }:
# Local LLM inference on evo (Radeon 8060S / Strix Halo, gfx1151, RDNA 3.5).
#
# Backend: llama.cpp built with the Vulkan (RADV) backend — ~40% faster than Ollama-ROCm
# on this iGPU at standard context. A llama-swap proxy on 127.0.0.1:8081 fronts the
# model (OpenAI-compatible endpoint):
#   - Qwen4-35B-A3B ttl 0    never idle-unloaded (Hermes / open-webui model)
#
# GGUF weights are fetched declaratively (pinned commit + hash) into the nix store.
let
  # v1.1.1 for qwen4_moe (llama.cpp PR #33626); nixpkgs still ships 1.0.0. Drop the
  # overrideAttrs once nixpkgs is >= 1.1.1. 1.1 moved the web UI to ui/ (default off,
  # prebuilt download at build time): skip the npm build, open-webui is the chat UI.
  llamaVulkan = (pkgs.llama-cpp.override { vulkanSupport = true; }).overrideAttrs (old: {
    version = "1.1.1";
    src = pkgs.fetchFromGitHub {
      owner = "ggml-org";
      repo = "llama.cpp";
      tag = "v1.1.1";
      hash = "sha256-TbaztJwADE4M3BsdAQ/tz44UuzHWDRU6uWZWInzjgLw=";
    };
    nativeBuildInputs = builtins.filter (p: p != pkgs.npmHooks.npmConfigHook) old.nativeBuildInputs;
    preConfigure = "";
    npmDeps = null;
    cmakeFlags =
      builtins.filter (f: !(pkgs.lib.hasPrefix "-DLLAMA_BUILD_NUMBER" f || pkgs.lib.hasPrefix "-DLLAMA_BUILD_COMMIT" f)) old.cmakeFlags
      ++ [
        (pkgs.lib.cmakeBool "LLAMA_BUILD_UI" false)
        (pkgs.lib.cmakeBool "LLAMA_USE_PREBUILT_UI" false)
        (pkgs.lib.cmakeFeature "LLAMA_BUILD_NUMBER" "12977")
        (pkgs.lib.cmakeFeature "LLAMA_BUILD_COMMIT" "1579b02")
      ];
    # Upstream test list changed since 1.0.0 (new network-bound tests); skip for the trial.
    doCheck = false;
  });

  # Qwen4-35B-A3B UD-Q4_K_XL, split in two shards -> llama-server loads shard 1 and
  # finds shard 2 next to it, so both go into one directory.
  qwen4Shard = n: hash: pkgs.fetchurl {
    name = "Qwen4-35B-A3B-UD-Q4_K_XL-0000${n}-of-00002.gguf";
    url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/0813a7b787906bca5b033be7a99fc952497374c5/UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-0000${n}-of-00002.gguf";
    inherit hash;
  };
  qwen4Dir = pkgs.linkFarm "qwen4-35b-a3b-ud-q4kxl" [
    { name = "Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf"; path = qwen4Shard "1" "sha256-xwzjkcGmu0ZIN+UsXFZIKSy0i3qzj7AbIjjtBna5fLg="; }
    { name = "Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf"; path = qwen4Shard "2" "sha256-QZuThW55pvIzgWDZjTtrdQQsV3hq+SwwEEBbe4CNxLQ="; }
  ];
  # Vision projector (images/video in): llama-server --mmproj. Pinned to the repo head of
  # 2026-12-09 (shards are older, 0813a7b).
  qwen4Mmproj = pkgs.fetchurl {
    name = "Qwen4-35B-A3B-mmproj-BF16.gguf";
    url = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/252c8a4e6592fd0e6e9a603f0230eb55eddcbe5c/mmproj-BF16.gguf";
    hash = "sha256-2zzO9ydJMnK9M4yoej4YbKr1/kQhGN4cVh9+B6wVpw4=";
  };
  # Unsloth's recommended Qwen4 flags: n-gram table (per_layer_token_embd) stays on CPU,
  # lazy-loaded from disk via mmap; built-in MTP head for speculative decoding; thinking
  # sampling params.
  qwen4Flags = "--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU --spec-type draft-mtp --spec-draft-n-max 2 --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0";

  # Shared llama-server flags. --parallel 1: one slot gets the full ctx (auto-slots split it,
  # Hermes saw 131072 per request); concurrent requests queue.
  llamaFlags = "--n-gpu-layers 999 --ctx-size 262144 --parallel 1 --flash-attn on";

  # llama-swap: OpenAI-compatible endpoint (:8081) fronting a per-model llama-server
  # process, listed at /v1/models for Hermes and open-webui. Adding a model later = one
  # more entry here with its own `ttl`:
  #   - qwen4-35b-a3b : ttl 0  -> never unloaded, always resident
  # ${PORT} is auto-assigned by llama-swap and injected into each cmd.
  # captureBuffer 0: no request/response captures (default 5 MB in memory, readable via
  # llama-swap's API/UI by anything that reaches :8081, incl. Hermes) -> one client's
  # prompts stay hidden from the others.
  swapConfig = pkgs.writeText "llama-swap.yaml" ''
    captureBuffer: 0
    models:
      "qwen4-35b-a3b":
        cmd: >
          ${llamaVulkan}/bin/llama-server --port ''${PORT}
          --model ${qwen4Dir}/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf
          --mmproj ${qwen4Mmproj}
          ${llamaFlags} ${qwen4Flags} --alias qwen4-35b-a3b
        ttl: 0
  '';

  common = {
    Restart = "on-failure";
    RestartSec = 5;
    DynamicUser = true;
    # RADV needs read access to the render node.
    SupplementaryGroups = [ "render" "video" ];
  };
in
{
  # llama-swap proxy on :8081 — the single OpenAI endpoint. Spawns the
  # per-model llama-server processes on demand (see swapConfig above for TTL policy).
  systemd.services.llama-swap = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    description = "llama-swap (Qwen4-35B-A3B resident) on :8081";
    serviceConfig = common // {
      ExecStart = "${pkgs.llama-swap}/bin/llama-swap --config ${swapConfig} --listen 127.0.0.1:8081";
    };
  };

  # open-webui chat UI, pointed at the Qwen llama-server's OpenAI-compatible endpoint.
  services.open-webui = {
    enable = true;
    host = "127.0.0.1";
    port = 8080;
    environment = {
      # open-webui talks OpenAI protocol to llama-server.
      OPENAI_API_BASE_URL = "http://127.0.0.1:8081/v1";
      OPENAI_API_KEY = "none";
      # No Ollama backend anymore.
      ENABLE_OLLAMA_API = "false";
    };
  };

  # Vulkan ICD for the AMD iGPU (RADV via mesa). ROCm is no longer needed for inference
  # (kept elsewhere only for the ComfyUI direnv shell).
  hardware.graphics.enable = true;
  hardware.graphics.extraPackages = with pkgs; [ mesa vulkan-loader ];

  environment.systemPackages = with pkgs; [ vulkan-tools ];

  # open-webui on 8080 is loopback-only; reached via tunnel/reverse proxy if needed.
  networking.firewall.allowedTCPPorts = [ 4001 ];
}
