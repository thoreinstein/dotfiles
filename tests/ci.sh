#!/usr/bin/env bash
# What CI runs (.github/workflows/check.yml): the flake checks, then on a Mac a
# build of every host. crate, office-daemon and workbench are private repos that
# CI can't fetch, so they are replaced with tests/stubs/private.
set -euo pipefail

cd "$(dirname "$0")/.." || exit 1

nix=(nix --extra-experimental-features "nix-command flakes")
stubs=(
  --override-input crate path:./tests/stubs/private
  --override-input office-daemon path:./tests/stubs/private
  --override-input workbench path:./tests/stubs/private
)

if [[ "$(uname)" != Darwin ]]; then
  "${nix[@]}" flake check --all-systems --keep-going --print-build-logs "${stubs[@]}"
  exit
fi

"${nix[@]}" flake check --keep-going --print-build-logs "${stubs[@]}"

names=$("${nix[@]}" eval --raw .#darwinConfigurations "${stubs[@]}" \
  --apply 'cs: toString (builtins.attrNames cs)')
targets=()
for host in $names; do
  targets+=(".#darwinConfigurations.$host.system")
done
"${nix[@]}" build --no-link --keep-going --print-build-logs "${stubs[@]}" "${targets[@]}"
