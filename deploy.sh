#!/usr/bin/env bash
set -euo pipefail

SIGNING_KEY="/run/secrets/mainpc-nix-signing-key"
GCROOTS=/nix/var/nix/gcroots/deploy

usage() {
  echo "Usage: $0 [--safe] [--local-secrets] [--local-private] <deploy-target|all> [deploy-rs args...]"
  echo "  e.g. $0 .#evo"
  echo "  all     every deploy-rs node (flake .#deploy.nodes): build all closures"
  echo "          at once, sign, then deploy one host at a time, stop at the first failure"
  echo "  --safe  cap build parallelism (--max-jobs 4 --cores 8), for large from-source"
  echo "          builds (onnxruntime, duckdb, ...) that exhaust RAM with the defaults"
  echo "  --local-secrets  build against the nix-secrets clone (\$NIX_SECRETS_DIR, default"
  echo "                   ~/nix-secrets) as on disk instead of the locked input"
  echo "  --local-private  same for the ./nix-private submodule checkout; flake.lock untouched"
  exit 1
}

BUILD_ARGS=()
# Input overrides: used for our own eval/build and passed on to deploy-rs, so it
# deploys the same (signed) closure.
OVERRIDE_ARGS=()
ARGS=()
for a in "$@"; do
  if [[ "$a" == "--safe" ]]; then
    BUILD_ARGS=(--max-jobs 4 --cores 8)
  elif [[ "$a" == "--local-secrets" ]]; then
    OVERRIDE_ARGS+=(--override-input nix-secrets "path:${NIX_SECRETS_DIR:-$HOME/nix-secrets}")
  elif [[ "$a" == "--local-private" ]]; then
    OVERRIDE_ARGS+=(--override-input nix-private "path:$(dirname "$(realpath "$0")")/nix-private")
  else
    ARGS+=("$a")
  fi
done
set -- "${ARGS[@]+"${ARGS[@]}"}"

[[ $# -eq 0 ]] && usage

TARGET="$1"
shift

if [[ "$TARGET" == all ]]; then
  FLAKE_URL="."
  NODE_LIST=$(nix eval --raw "${FLAKE_URL}#deploy.nodes" "${OVERRIDE_ARGS[@]}" \
    --apply 'n: builtins.concatStringsSep "\n" (builtins.attrNames n)')
  mapfile -t NODES <<< "$NODE_LIST"
  [[ -z "$NODE_LIST" ]] && { echo "No deploy nodes found." >&2; exit 1; }
else
  # Accept either "evo" or ".#evo"
  if [[ "$TARGET" != *#* ]]; then
    TARGET=".#${TARGET}"
  fi
  # .#evo → flake=. node=evo
  FLAKE_URL="${TARGET%%#*}"
  NODES=("${TARGET##*#}")
fi

ATTRS=()
for n in "${NODES[@]}"; do
  ATTRS+=("${FLAKE_URL}#nixosConfigurations.${n}.config.system.build.toplevel")
done

echo "Building closures for: ${NODES[*]}..."
# One nix build for all nodes: shared deps build once, in parallel.
BUILT=$(nix build "${ATTRS[@]}" "${BUILD_ARGS[@]}" "${OVERRIDE_ARGS[@]}" --no-link --print-out-paths)
# Map node → toplevel by evaluating each path (build output order isn't a contract).
TOPLEVELS=()
for a in "${ATTRS[@]}"; do
  p=$(nix eval --raw "${a}.outPath" "${OVERRIDE_ARGS[@]}")
  grep -qxF "$p" <<< "$BUILT" || { echo "Built paths don't include $p ($a)." >&2; exit 1; }
  TOPLEVELS+=("$p")
done

if [[ -d "$GCROOTS" ]]; then
  for i in "${!NODES[@]}"; do
    ln -sfn "${TOPLEVELS[$i]}" "$GCROOTS/${NODES[$i]}"
  done
fi

echo "Signing store paths..."
sudo nix store sign --key-file "$SIGNING_KEY" --recursive "${TOPLEVELS[@]}"

# deploy-rs takes extra nix args after `--` (for both its eval and build); append
# the overrides there, after any the caller already passed.
DEPLOY_ARGS=("$@")
if ((${#OVERRIDE_ARGS[@]})); then
  [[ " $* " == *" -- "* ]] || DEPLOY_ARGS+=(--)
  DEPLOY_ARGS+=("${OVERRIDE_ARGS[@]}")
fi

# A host still on a config from before an ssh port change only listens on 22:
# deploy that one over 22 (the new config keeps 22 open while keepPort22 is set,
# so magic rollback's reconnect works too). Skipped if the caller set --ssh-opts.
port_open() { timeout 5 bash -c "exec 3<>/dev/tcp/$1/$2" 2>/dev/null; }

for n in "${NODES[@]}"; do
  echo "Deploying ${FLAKE_URL}#${n}..."
  NODE_ARGS=()
  if [[ " $* " != *" --ssh-opts"* ]]; then
    host=$(nix eval --raw "${FLAKE_URL}#deploy.nodes.${n}.hostname" "${OVERRIDE_ARGS[@]}")
    port=$(nix eval --raw "${FLAKE_URL}#deploy.nodes.${n}.sshOpts" "${OVERRIDE_ARGS[@]}" \
      --apply 'o: if builtins.length o == 2 then builtins.elemAt o 1 else "22"')
    if [[ "$port" != 22 ]] && ! port_open "$host" "$port"; then
      if port_open "$host" 22; then
        echo "${n}: ssh port ${port} closed, 22 open: deploying over 22 (old config)."
        NODE_ARGS=(--ssh-opts "-p 22")
      else
        echo "${n}: neither ssh port ${port} nor 22 reachable on ${host}." >&2
      fi
    fi
  fi
  if ! deploy "${FLAKE_URL}#${n}" "${NODE_ARGS[@]+"${NODE_ARGS[@]}"}" "${DEPLOY_ARGS[@]+"${DEPLOY_ARGS[@]}"}"; then
    echo "Deploy of ${n} failed; stopping (remaining: skipped)." >&2
    exit 1
  fi
done
