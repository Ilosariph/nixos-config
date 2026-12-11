# Magenta RealTime devshell (offline text-to-music via the JAX backend)
#
# Real-time streaming is Apple Silicon (MLX) only; on Linux magenta-rt runs offline
# through JAX. MRT3 (accompaniment) ships MLX-only exports, so text prompts use MRT2
# (mrt2_base 2.4B / mrt2_small 230M) from the raw safetensors checkpoints.
#
# First-time setup (inside the shell):
#   uv venv && source .venv/bin/activate
#   uv pip install magenta-rt                                     # JAX on CPU
#   uv pip install "jax[rocm7-device-gfx1151]"                    # optional: Radeon 8060S
#   mrt models init && mrt checkpoints download mrt2_base         # assets under ./data
#
# Generate (writes ./data/magenta-rt-v3/outputs/output_audio_jax_<model>.wav):
#   mrt jax generate --model mrt2_base --prompt "disco funk" --duration 10
#   JAX_PLATFORMS=cpu mrt jax generate ...                        # force CPU
#   python -c 'import jax; print(jax.devices())'                  # check GPU is seen

{ pkgs ? import <nixpkgs> { }, ... }:

let
  python = pkgs.python312;
  libraryPath = with pkgs; lib.makeLibraryPath [
    stdenv.cc.cc.lib
    zlib
    libsndfile
    libdrm
    numactl
    elfutils
  ];
in

pkgs.mkShell {
  buildInputs = with pkgs; [
    python
    uv
    ffmpeg
    git
  ];

  shellHook = ''
    export LD_LIBRARY_PATH="${libraryPath}:$LD_LIBRARY_PATH"
    export UV_PYTHON="${python}/bin/python3.12"
    export UV_PYTHON_DOWNLOADS=never
    # Models/outputs next to the shell instead of ~/Documents/Magenta.
    export MAGENTA_HOME="$PWD/data"
    # Unified memory: let XLA grow instead of grabbing 75% of the GPU heap up front.
    export XLA_PYTHON_CLIENT_PREALLOCATE=false

    [ -f .venv/bin/activate ] && source .venv/bin/activate

    echo "Magenta RT shell (JAX). Setup/usage: head -16 shell.nix"
  '';
}
