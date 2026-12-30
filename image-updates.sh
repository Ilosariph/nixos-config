#!/usr/bin/env bash
# Lists oci-containers images of NixOS hosts whose registry has a newer version tag of the same
# shape (ee-1.24.0 -> ee-1.29.1, v3.7.13 -> v3.8.3; never a -ee/-amd64 variant or a shorter tag).
# Info only, always exits 0. Floating tags (latest) are left to the container-updates module,
# which compares digests.
#
# Usage: ./image-updates.sh [--override-input <input> <path>]... <host>...
#        ./image-updates.sh --image <ref>...     check single references, e.g. docker.io/traefik:v3.7.13
#        ./image-updates.sh --named <label> <ref>...   same, reported under <label>
# The container-updates module runs it on the hosts too (--named, skopeo/jq on PATH).
set -uo pipefail
cd "$(dirname "$(realpath "$0")")"

OVERRIDES=()
HOSTS=()
IMAGES=()
while (($#)); do
  case "$1" in
    --override-input) OVERRIDES+=("$1" "$2" "$3"); shift 3 ;;
    --image) IMAGES+=("$2 $2"); shift 2 ;;
    --named) IMAGES+=("$2 $3"); shift 3 ;;
    *) HOSTS+=("$1"); shift ;;
  esac
done

# skopeo and jq from the flake's locked nixpkgs, unless already on PATH.
if ! command -v skopeo >/dev/null || ! command -v jq >/dev/null; then
  tools=$(nix build --inputs-from . nixpkgs#skopeo nixpkgs#jq --no-link --print-out-paths 2>/dev/null) || {
    echo "  (image update check skipped: could not get skopeo/jq)"
    exit 0
  }
  PATH="$(sed 's|$|/bin|' <<<"$tools" | paste -sd:):$PATH"
fi

for h in "${HOSTS[@]+"${HOSTS[@]}"}"; do
  list=$(nix eval --raw ".#nixosConfigurations.${h}.config.virtualisation.oci-containers.containers" \
    "${OVERRIDES[@]+"${OVERRIDES[@]}"}" --apply '
      cs: builtins.concatStringsSep "\n" (map (n: n + " " + cs.${n}.image)
        (builtins.filter (n: cs.${n}.imageFile == null) (builtins.attrNames cs)))' 2>/dev/null) || {
    echo "  ${h}: could not evaluate its containers"
    continue
  }
  while read -r name image; do
    [[ -n "$name" ]] && IMAGES+=("${h}/${name} ${image}")
  done <<<"$list"
done

check() {
  local label=$1 ref=$2
  [[ "$ref" == *@sha256:* ]] && return            # pinned by digest
  [[ "${ref##*/}" == *:* ]] || return             # no tag: latest
  local repo=${ref%:*} tag=${ref##*:}
  [[ "$tag" =~ ^([^0-9]*)([0-9]+(\.[0-9]+)*)(.*)$ ]] || return   # no version in the tag
  local prefix=${BASH_REMATCH[1]} version=${BASH_REMATCH[2]} suffix=${BASH_REMATCH[4]}
  local dots=${version//[^.]/}
  local tags
  tags=$(timeout 90 skopeo list-tags "docker://${repo}" 2>/dev/null | jq -r '.Tags[]') || {
    echo "  ${label}: could not list the tags of ${repo}"
    return
  }
  local newest
  newest=$(awk -v p="$prefix" -v s="$suffix" -v n="${#dots}" '
    length($0) > length(p) + length(s) && index($0, p) == 1 &&
    substr($0, length($0) - length(s) + 1) == s {
      v = substr($0, length(p) + 1, length($0) - length(p) - length(s))
      if (v ~ /^[0-9]+(\.[0-9]+)*$/) { d = v; if (gsub(/\./, "", d) == 0) d = 0; else d = length(v) - length(d) }
      else next
      if (d == n) print v
    }' <<<"$tags" | sort -V | tail -n1)
  [[ -n "$newest" && "$newest" != "$version" ]] || return
  [[ "$(printf '%s\n%s\n' "$version" "$newest" | sort -V | tail -n1)" == "$newest" ]] || return
  echo "  ${label}: ${tag} -> ${prefix}${newest}${suffix}  (${repo})"
}

out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
i=0
for entry in "${IMAGES[@]+"${IMAGES[@]}"}"; do
  check "${entry%% *}" "${entry#* }" >"$out/$i" &
  i=$((i + 1))
done
wait
cat "$out"/* 2>/dev/null | sort
exit 0
