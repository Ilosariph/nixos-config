# ~/Projects/lora-trainer: character LoRA datasets from evo's ComfyUI, training
# with ai-toolkit on Modal. modal CLI + the libraries dataset.py/train.py use.
{ pkgs ? import <nixpkgs> {}, ... }:
pkgs.mkShell {
  buildInputs = [
    (pkgs.python312.withPackages (ps: with ps; [ modal requests pyyaml ]))
  ];
  shellHook = ''
    export COMFY_URL="''${COMFY_URL:-http://evo:8189}"
  '';
}
