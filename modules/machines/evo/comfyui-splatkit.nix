{ config, lib, pkgs, ... }:
# Image → explorable 3D world (Gaussian splat) on evo.
#
# Pipeline (ComfyUI-SplatKit, workflows in its workflows/ dir):
#   0_generate_360_panorama-upscale.json  text → 360° panorama (Krea 2 Turbo + 360 LoRA)
#   1_generate-dataset-hires.json         panorama → MoGe depth → Wan 2.1 I2V 14B fly-through
#                                         (Matrix-3D pano LoRA + LightX2V) → SphereSfM → COLMAP
# then `splat-train <dataset>` trains the splat with Brush (WebGPU/Vulkan, no CUDA).
#
# AMD notes:
# - SplatKit's nvdiffrast replacement auto-picks Triton or pure torch; forced to torch
#   here (Triton on gfx1151 is untested, a hang is worse than the ~2x slower path).
# - SphereSfM: the pack downloads a CUDA build into its own bin/, which is read-only in
#   the store, so the same bundle is packaged below (autoPatchelf) and passed via
#   COLMAP_SPHERE_EXE. Its CPU fallback only kicks in when torch.cuda is unavailable,
#   which ROCm torch reports as available → COLMAP_SPHERE_FORCE_CPU.
# - SplatKit's own trainer/4DAnyone backend (separate managed venv under bin/) isn't set
#   up; Brush replaces it.
# Weights: comfyui-models.nix.
let
  cfg = config.services.comfyui;

  # SphereSfM (COLMAP 3.8 fork with SPHERE camera) as built by SplatKit, same asset
  # and SHA-256 as core/spheresfm_colmap.py. Ubuntu 22.04 build, libs in lib/.
  colmapSphere = pkgs.stdenv.mkDerivation {
    pname = "colmap-sphere";
    version = "spheresfm-bin-v1";
    src = pkgs.fetchurl {
      url = "https://github.com/mickmumpitz/ComfyUI-SplatKit/releases/download/spheresfm-bin-v1/colmap_sphere_cuda_linux64.tar.gz";
      sha256 = "df072aabf23731615367be220e590cc5d8324038c9eafe77f9552e2b075b7540";
    };
    sourceRoot = ".";
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    # libcuda is dlopen'd by the static CUDA runtime only for GPU SIFT (unused here).
    autoPatchelfIgnoreMissingDeps = [ "libcuda.so.1" ];
    dontConfigure = true;
    dontBuild = true;
    installPhase = ''
      mkdir -p $out/bin
      cp -r colmap_sphere lib $out/bin/
      cp LICENSE COPYING.txt BUILD_INFO.txt $out/bin/ 2>/dev/null || true
    '';
  };

  gh = owner: repo: rev: hash: pkgs.fetchFromGitHub { inherit owner repo rev hash; };

  # Headless Brush training as the comfyui user (datasets live in its 0750 dataDir).
  splatTrain = pkgs.writeShellScriptBin "splat-train" ''
    set -euo pipefail
    if [ $# -lt 1 ]; then
      echo "usage: splat-train <dataset name under ${cfg.dataDir}/output> [brush_app args...]" >&2
      echo "  e.g. splat-train test_world --total-steps 7000 --max-resolution 1920" >&2
      exit 1
    fi
    ds="${cfg.dataDir}/output/$1"; shift
    exec sudo -u ${cfg.user} ${lib.getExe pkgs.brush-splat} "$ds" \
      --export-path "$ds/splat" --export-name "splat_{iter}.ply" "$@"
  '';
in
{
  services.comfyui = {
    customNodes = {
      ComfyUI-SplatKit = gh "mickmumpitz" "ComfyUI-SplatKit"
        "47c93ee95c345314b0b3b0a998a80788fc984207" "sha256-o2xZxUBtsHIakinNEFVo81ICzR5SuiOvqKSWRkW/C5k=";
      # Only needed by workflow 0 (panorama generation).
      comfyui-LatLong = gh "cedarconnor" "comfyui-LatLong"
        "2cd0f9bb3d7a4a8fc09ccedfac747db6ddc37f79" "sha256-p8lwcAnSoG4H8eykyY79B4NuFNytV4m1ojaYLUFkR3g=";
      ComfyUI_essentials = gh "cubiq" "ComfyUI_essentials"
        "9d9f4bedfc9f0321c19faf71855e228c93bd0dc9" "sha256-wkwkZVZYqPgbk2G4DFguZ1absVUFRJXYDRqgFrcLrfU=";
      ComfyUI-Mickmumpitz-Nodes = gh "mickmumpitz" "ComfyUI-Mickmumpitz-Nodes"
        "0440974bf48571dc18e04d301232e54b348cdc7c" "sha256-VneEnW524VcfZyGEjrsIz9FLKrq9u8suapCBdIYAy6s=";
      ComfyUI_UltimateSDUpscale = pkgs.fetchFromGitHub {
        owner = "ssitu";
        repo = "ComfyUI_UltimateSDUpscale";
        rev = "a5547db9e1d07d3318bb21e9e9c474f4c1e9c8df";
        fetchSubmodules = true;
        hash = "sha256-iZT3j5fEAn1twLpaQ0B/1tkew5/Z9fHiynHJLoboydI=";
      };
    };

    # Not in comfyui-nix's core set: trimesh/click/hf-xet (SplatKit), numba (essentials
    # carve), kornia/loguru (Mickmumpitz nodes).
    extraPythonPackages = ps: with ps; [ trimesh click hf-xet numba kornia loguru ];

    environment = {
      P2S_RASTER_BACKEND = "torch";
      COLMAP_SPHERE_EXE = "${colmapSphere}/bin/colmap_sphere";
      COLMAP_SPHERE_FORCE_CPU = "1";
    };
  };

  environment.systemPackages = [ pkgs.brush-splat splatTrain ];
}
