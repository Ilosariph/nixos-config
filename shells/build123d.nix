# build123d model repos (e.g. ~/Projects/desk-pc): uv venv on nixpkgs' python312,
# OCP/vtk wheels find their native libs via LD_LIBRARY_PATH.
# Same lib list as modules/packages/build123d/build123d.nix.
#   uv sync                      # install from pyproject.toml / uv.lock
#   uv run python -m ocp_vscode  # standalone viewer on http://127.0.0.1:3939
{ pkgs ? import <nixpkgs> {}, ... }:
let
  libs = with pkgs; [
    stdenv.cc.cc.lib zlib expat glib dbus
    libGL libglvnd libxkbcommon fontconfig freetype
    libx11 libxext libxrender libxi libxcursor libxfixes libxcb libxt libsm libice
  ];
in
pkgs.mkShell {
  packages = [ pkgs.uv pkgs.python312 ];
  LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath libs;
  UV_PYTHON = "${pkgs.python312}/bin/python3.12";
  UV_PYTHON_DOWNLOADS = "never";
}
