# GIT_SSH_COMMAND wrapper picking a GitHub deploy key per repo (a deploy key is valid for
# one repo only, and GitHub refuses the repo instead of trying the next key).
# keyExpr: shell word expanded at runtime, e.g. "/run/secrets/x" or "$CREDENTIALS_DIRECTORY/x".
{ pkgs, lib }:
{ default, repoKeys ? { } }:
pkgs.writeShellScript "git-ssh-deploy-key" ''
  key="${default}"
  case "$*" in
  ${lib.concatStrings (lib.mapAttrsToList (repo: k: ''
    */${repo}.git\'*|*/${repo}\'*) key="${k}" ;;
  '') repoKeys)}esac
  exec ${pkgs.openssh}/bin/ssh -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes "$@"
''
