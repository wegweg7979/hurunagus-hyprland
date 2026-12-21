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
#
# If a units.tsv sits beside the list, units named there must also be ENABLED
# (installed-but-disabled is the tailscaled failure this file exists for):
# scope "system" via systemctl is-enabled (symlink fallback), scope "global"
# via a *.wants symlink under /etc/systemd/user (systemctl --global enable).
# CAPABILITIES_ETC overrides the /etc prefix for the symlink checks (tests).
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

units_list="$(dirname -- "$list")/units.tsv"
if [[ -r $units_list ]]; then
    etc_root="${CAPABILITIES_ETC:-/etc}"
    while IFS=$'\t' read -r unit scope why; do
        [[ -z ${unit:-} || ${unit:0:1} == '#' ]] && continue
        [[ -z ${unit:-} ]] && continue
        case "$scope" in
            system)
                if command -v systemctl >/dev/null 2>&1 && systemctl is-enabled --quiet "$unit" 2>/dev/null; then
                    continue
                fi
                if find "$etc_root/systemd/system" -maxdepth 2 -name "$unit" -path '*.wants/*' 2>/dev/null | grep -q .; then
                    continue
                fi
                ;;
            global)
                if find "$etc_root/systemd/user" -maxdepth 2 -name "$unit" -path '*.wants/*' 2>/dev/null | grep -q .; then
                    continue
                fi
                ;;
            *)
                missing+=("${unit}: unknown scope '${scope}' in units.tsv")
                continue
                ;;
        esac
        missing+=("${unit} (${scope}): not enabled -- ${why:-no reason given}")
    done < "$units_list"
fi

if (( ${#missing[@]} )); then
    echo "::error::${#missing[@]} capability/capabilities missing from this image" >&2
    printf '  %s\n' "${missing[@]}" >&2
    printf 'Add the package that owns the binary to this line'\''s package list\n' >&2
    printf '(flagship: build_files/omarchy-base.packages + fedora.toml; lean: build_files/lean/packages/*.txt), then rebuild.\n' >&2
    printf 'For a unit: enable it in the services section of BOTH build scripts (units.tsv is shared), then rebuild.\n' >&2
    exit 1
fi
echo "check-capabilities: all $(grep -cvE '^#|^$' "$list") features have their backend"
