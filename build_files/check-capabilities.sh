#!/bin/bash
# Fail the image build when a feature's backend did not make it in.
#
# The payload (wrappers, shell plugins, keybinds) ships with the image; the tools
# those wrappers call come from packages. A missing package does not fail
# anything — the wrapper exits 1 on a user's box and the key does nothing. This
# turns that into a build failure, with the feature and the reason in the log.
#
# Usage: bash check-capabilities.sh [/capabilities.tsv]
# The list defaults to the one beside this script, so a caller never has to know
# where the build context got mounted (it is /ctx in a RUN, / in the image — the
# first two versions of this gate failed the build on exactly that).
set -u
here=$(cd "$(dirname "$0")" && pwd)
list=${1:-$here/capabilities.tsv}
[[ -r $list ]] || { echo "check-capabilities: cannot read $list" >&2; exit 1; }

missing=()
while IFS=$'\t' read -r feature binary why; do
    [[ -z ${feature:-} || ${feature:0:1} == '#' ]] && continue
    [[ -z ${binary:-} ]] && continue
    command -v "$binary" >/dev/null 2>&1 && continue
    missing+=("${feature}: needs ${binary} -- ${why:-no reason given}")
done < "$list"

if (( ${#missing[@]} )); then
    echo "::error::${#missing[@]} capability/capabilities missing from this image" >&2
    printf '  %s\n' "${missing[@]}" >&2
    printf 'Add the package that owns the binary to this line'\''s package list\n' >&2
    printf '(flagship: build_files/omarchy-base.packages + fedora.toml; lean: build_files/lean/packages/*.txt), then rebuild.\n' >&2
    exit 1
fi
echo "check-capabilities: all $(grep -cvE '^#|^$' "$list") features have their backend"
