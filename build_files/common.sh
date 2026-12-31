# shellcheck shell=bash
# Shared build blocks for build.sh (flagship) and lean/build.sh.
#
# Sourced, never executed: both scripts run with build_files/ mounted at /ctx,
# so the flagship sources "$(dirname "${BASH_SOURCE[0]}")/common.sh" and lean
# sources the same file one level up. These blocks lived copy-pasted in both
# scripts and drifted in at least three places (bgutil arch handling, edge-tts
# placement, cleanup) -- that drift is the reason this file exists. When a
# block needs to differ per line, parameterise it here; do not fork it back
# into a build script.
#
# Everything here assumes the build container (dnf5/rpm/systemctl offline
# operations) and the caller's `set -euo pipefail`.

# Enable a unit only if it exists on this image; a present-but-unenableable
# unit is a build failure, an absent one is the caller's deliberate choice.
enable_unit() {
    local unit="$1"
    if systemctl cat "${unit}" >/dev/null 2>&1; then
        if ! systemctl enable "${unit}"; then
            echo "error: could not enable ${unit}" >&2
            return 1
        fi
    fi
}

# edge-tts vendored in a venv under /usr/lib (never pip into /usr/lib/python3,
# which a python update would strand). /usr/bin/edge-tts (system_files) is the
# wrapper every caller names. Pinned exact: an unpinned resolve floats on
# whatever PyPI serves that day. (Dependencies still float; hash-closure
# vendoring is the next step if wanted.)
vendor_edge_tts() {
    echo "::group:: Vendoring edge-tts for the Azure neural voice"
    dnf5 install -y python3-pip
    python3 -m venv /usr/lib/hurunagus/edge-tts
    /usr/lib/hurunagus/edge-tts/bin/pip install --no-cache-dir --disable-pip-version-check "edge-tts==7.4.2"
    test -x /usr/lib/hurunagus/edge-tts/bin/edge-tts
    echo "edge-tts: $(/usr/lib/hurunagus/edge-tts/bin/edge-tts --version)"
    echo "::endgroup::"
}

# Register the edge-tts module in speechd.conf. speech-dispatcher has no
# drop-in directory for its module list, so the packaged file is patched here;
# the module config itself is owned by omedora-settings. Guarded on file
# existence (a missing config is a warning), but a present file whose anchor
# lines moved fails NAMED -- a bare grep -q under set -e died mutely and the
# Azure voice vanished silently.
register_edge_tts_module() {
    echo "::group:: Registering the edge-tts speech-dispatcher module"
    if [[ -f /etc/speech-dispatcher/speechd.conf ]]; then
        sed -i 's|^AddModule "espeak-ng".*|&\nAddModule "edge"      "sd_generic"  "edge-tts.conf"|' \
            /etc/speech-dispatcher/speechd.conf
        sed -i 's|^LogLevel .*|&\nDefaultModule "edge"|' /etc/speech-dispatcher/speechd.conf
        if ! grep -q '^AddModule "edge"' /etc/speech-dispatcher/speechd.conf; then
            echo "error: speechd.conf anchor AddModule \"espeak-ng\" not found; edge module NOT registered (upstream format change?)" >&2
            exit 1
        fi
        if ! grep -q '^DefaultModule "edge"' /etc/speech-dispatcher/speechd.conf; then
            echo "error: speechd.conf LogLevel anchor not found; DefaultModule edge NOT set (upstream format change?)" >&2
            exit 1
        fi
    else
        echo "warning: speech-dispatcher is not in this image; skipping module registration" >&2
    fi
    echo "::endgroup::"
}

# yt-dlp PO token provider (Rust port): a local BotGuard minter as
# bgutil-pot.service, plugin under /usr/share/yt-dlp/plugins (the payload's
# /etc/yt-dlp.conf points yt-dlp at that directory). The binary links OpenSSL
# 3 while Fedora 45 ships OpenSSL 4, so it installs its own dependency
# (openssl3-libs, the compat package) -- measured: the first two builds of
# this block failed on libssl.so.3, and the --version check is what named it.
install_bgutil_pot() {
    local bgutil_pot_version="v0.8.1"
    local bgutil_pot_url="https://github.com/jim60105/bgutil-ytdlp-pot-provider-rs/releases/download/${bgutil_pot_version}"
    local bgutil_pot_zip_sha256="99fd83b98fa93b193d6a3b69dc74410d76e7a2b889868c54d16121cac9060344"
    local pot_asset="" pot_sha256=""
    case "$(uname -m)" in
        x86_64)  pot_asset="bgutil-pot-linux-x86_64"
                 pot_sha256="e7c264a574fa2705b6e5dc62283a8a4e80130f27b9d7e9df44e6b09aa6151a87" ;;
        aarch64) pot_asset="bgutil-pot-linux-aarch64"
                 pot_sha256="4f4a1f681dba45e695e1c14d314517da180a1fd374afd09d634fd80ef6d0284b" ;;
    esac

    if [[ -z "${pot_asset}" ]]; then
        echo "warning: no bgutil-pot build for $(uname -m); shipping without PO tokens" >&2
        return 0
    fi

    echo "::group:: PO token provider (bgutil-pot ${bgutil_pot_version}, ${pot_asset})"
    curl -fsSL -o /tmp/bgutil-pot "${bgutil_pot_url}/${pot_asset}"
    echo "${pot_sha256}  /tmp/bgutil-pot" | sha256sum -c -
    install -Dm0755 /tmp/bgutil-pot /usr/bin/bgutil-pot
    rm -f /tmp/bgutil-pot
    dnf5 install -y openssl3-libs
    # A binary that cannot run is worse than none: every resolve would report
    # the provider as present-but-broken.
    /usr/bin/bgutil-pot --version

    curl -fsSL -o /tmp/bgutil-pot-plugin.zip "${bgutil_pot_url}/bgutil-ytdlp-pot-provider-rs.zip"
    echo "${bgutil_pot_zip_sha256}  /tmp/bgutil-pot-plugin.zip" | sha256sum -c -
    mkdir -p /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    python3 -c 'import zipfile, sys; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' \
        /tmp/bgutil-pot-plugin.zip /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider
    rm -f /tmp/bgutil-pot-plugin.zip
    test -f /usr/share/yt-dlp/plugins/bgutil-ytdlp-pot-provider/yt_dlp_plugins/extractor/getpot_bgutil_http.py
    echo "PO token provider installed"
    echo "::endgroup::"
}

# Qt private-API pairing + stale-settle assert. QML apps link Qt's PRIVATE
# API, versioned per MINOR release: an app built in COPR against a newer Qt
# cannot install beside an older one, and dnf does not fail -- it silently
# settles for the newest build that still fits (measured: huruwave 0.2.3
# shipped while 0.4.2 was published). Forcing a Qt upgrade instead is worse
# (measured: dnf downgraded quickshell 0.3.2 -> 0.2.1 from Fedora, green).
# So: assert, never force. Callers must run this AFTER the bulk install (the
# bulk transaction can itself move Qt) and while the app COPRs are still
# enabled (the stale repoquery needs them). Args: packages whose installed
# version must equal the newest published (quickshell + the COPR apps).
#
# Every substitution ends in `|| true`: under set -ouex pipefail a grep that
# matches nothing exits 1, and on an assignment that aborts the build with no
# error line at all (measured: run 49671090057, three seconds in, mutely).
qt_check() {
    echo "::group:: Checking the Qt stack against the apps' private API"
    local qt_minor installed_shell pkg_name needed installed_pkg newest_pkg
    qt_minor="$(rpm -q --qf '%{VERSION}' qt6-qtbase 2>/dev/null | cut -d. -f1-2 || true)"
    installed_shell="$(rpm -q --qf '%{VERSION}' quickshell 2>/dev/null || true)"
    echo "  qt6-qtbase $(rpm -q --qf '%{VERSION}-%{RELEASE}' qt6-qtbase 2>/dev/null || true), quickshell ${installed_shell}"
    local mismatched=()
    while read -r pkg_name; do
        [ -n "${pkg_name}" ] || continue
        needed="$(rpm -qR "${pkg_name}" 2>/dev/null | grep -oE 'Qt_6\.[0-9]+_PRIVATE_API' | sort -u | head -1 || true)"
        if [ -n "${needed}" ] && [ "${needed}" != "Qt_${qt_minor}_PRIVATE_API" ]; then
            mismatched+=("${pkg_name}: needs ${needed}, image carries Qt ${qt_minor}")
        fi
    done < <(rpm -qa --qf '%{NAME}\n' || true)

    local stale=()
    for pkg_name in "$@"; do
        installed_pkg="$(rpm -q --qf '%{VERSION}' "${pkg_name}" 2>/dev/null || true)"
        newest_pkg="$(dnf5 -q repoquery --available --latest-limit=1 --qf '%{VERSION}' "${pkg_name}" 2>/dev/null | head -1 || true)"
        if [ -n "${installed_pkg}" ] && [ -n "${newest_pkg}" ] && [ "${newest_pkg}" != "${installed_pkg}" ]; then
            stale+=("${pkg_name} installed ${installed_pkg}, newest published ${newest_pkg}")
        fi
    done

    if [ "${#mismatched[@]}" -gt 0 ] || [ "${#stale[@]}" -gt 0 ]; then
        echo "::error::refusing to publish: Qt private-API mismatch, or a stale-settled package"
        if [ "${#mismatched[@]}" -gt 0 ]; then printf '  %s\n' "${mismatched[@]}"; fi
        if [ "${#stale[@]}" -gt 0 ]; then printf '  %s\n' "${stale[@]}"; fi
        exit 1
    fi
    echo "::endgroup::"
}

# Seed /etc/skel from the payload config tree so a brand-new user starts with
# the identical settings omarchy-hurunagus-configs replays -- one source of
# truth, no second copy to drift. Unguarded on purpose: an image whose payload
# copy step broke must go red here, not ship empty home defaults.
seed_skel() {
    echo "::group:: Seeding /etc/skel from the Hurunagus config payload"
    if [[ ! -d /usr/share/hurunagus/config ]]; then
        echo "error: /usr/share/hurunagus/config is missing; /etc/skel not seeded" >&2
        exit 1
    fi
    local entry rel
    while IFS= read -r -d '' entry; do
        rel="${entry#/usr/share/hurunagus/config/}"
        mkdir -p "/etc/skel/$(dirname -- "${rel}")"
        rm -f "/etc/skel/${rel}"
        cp -a "${entry}" "/etc/skel/${rel}"
    done < <(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) -print0)
    chown -R root:root /etc/skel
    echo "seeded $(find /usr/share/hurunagus/config -mindepth 1 \( -type f -o -type l \) | wc -l) files into /etc/skel"
    echo "::endgroup::"
}

# Generate the payload flatpaks list OmaControl's Image page reads, from the single
# repo-root source (the flagship Containerfile ships that same file to the
# ublue path). $1 = source list (default: the /ctx copy both Containerfiles
# stage in).
generate_payload_flatpaks() {
    local source_list="${1:-/ctx/system-flatpaks.list}"
    {
        echo "# Flatpaks this image suggests. OmaControl's Image page reads this file;"
        echo "# nothing is installed unless someone ticks it. Installs are --user."
        echo "# Format: one flatpak id per line, optional '  # summary' after it."
        cat "${source_list}"
    } > /usr/share/hurunagus/flatpaks.list
}

# ---------------------------------------------------------------------------
# Login chain: greetd + Omarchy's Quickshell greeter, and the plymouth boot
# splash. Shared by both lines; everything here runs in the build container,
# before the kernel phase (or the lean line's own rebuild) generates the
# initramfs.
# ---------------------------------------------------------------------------

# Make the plymouth `omarchy` theme Hurunagus and prove the greeter wordmark
# and the QML/theme contracts both rely on. The theme dir is FS payload
# (system_files/usr/share/plymouth/themes/omarchy, from omedora's
# default/plymouth): logo.png is rendered from the repo's logo.svg in the
# shipped theme accent, and omarchy.script's background is recoloured to the
# theme background, so boot hands over to the login screen without a jump.
brand_boot_splash() {
    echo "::group:: Branding the boot splash (plymouth omarchy theme)"
    python3 /ctx/boot-splash-branding.py
    local theme=/usr/share/plymouth/themes/omarchy
    for f in omarchy.plymouth omarchy.script logo.png; do
        if [[ ! -f ${theme}/${f} ]]; then
            echo "error: ${theme}/${f} is missing (plymouth theme payload not copied?)" >&2
            exit 1
        fi
    done
    python3 -c '
import struct, sys
d = open(sys.argv[1], "rb").read(24)
sys.exit(0 if d[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", d[16:24]) == (800, 188) else 1)
' "${theme}/logo.png" || { echo "error: plymouth logo.png is not the 800x188 Hurunagus wordmark" >&2; exit 1; }
    grep -q 'Hurunagus: the shipped theme' "${theme}/omarchy.script" ||
        { echo "error: plymouth theme script carries no Hurunagus background" >&2; exit 1; }
    grep -qE '^Window\.SetBackgroundTopColor\([0-9.]+, [0-9.]+, [0-9.]+\);$' "${theme}/omarchy.script" ||
        { echo "error: plymouth theme script SetBackgroundTopColor is malformed" >&2; exit 1; }
    grep -qE '^Window\.SetBackgroundBottomColor\([0-9.]+, [0-9.]+, [0-9.]+\);$' "${theme}/omarchy.script" ||
        { echo "error: plymouth theme script SetBackgroundBottomColor is malformed" >&2; exit 1; }
    echo "::endgroup::"
}

# Re-apply the greeter's Hurunagus wordmark over the RPM-owned file and assert
# it is ours. /usr/share/omarchy is owned by omedora-settings: the payload copy
# is put back after both the initial install (base phase) and the fresh
# phase's omedora upgrade, and Splash.qml's 800:188 / accent-tint contract is
# checked so an upstream change fails the build instead of ship a broken logo.
install_login_theme() {
    echo "::group:: Applying the Hurunagus login-screen wordmark"
    local src=/ctx/system_files/usr/share/omarchy/default/splash/ui/Logo.qml
    local dst=/usr/share/omarchy/default/splash/ui/Logo.qml
    install -Dm0644 "$src" "$dst"
    grep -q 'Hurunagus wordmark' "$dst" ||
        { echo "error: $dst is not the Hurunagus wordmark" >&2; exit 1; }
    grep -q 'logo.width / 800' "$dst" ||
        { echo "error: $dst lacks the Hurunagus geometry" >&2; exit 1; }
    grep -q 'height: width \* 19 / 81' /usr/share/omarchy/default/splash/ui/Splash.qml ||
        { echo "error: Splash.qml no longer lays the logo out at the 800:188 aspect Logo.qml assumes" >&2; exit 1; }
    grep -q 'color: window.colors.accent' /usr/share/omarchy/default/splash/ui/Splash.qml ||
        { echo "error: Splash.qml no longer tints the logo with the theme accent" >&2; exit 1; }
    echo "::endgroup::"
}

# Write /etc/greetd/config.toml through Omarchy's own generator: the
# default_session runs default/splash/greeter as the `greeter` user (created by
# sysusers.d/hurunagus-greeter.conf), and names the omarchy-login PAM service
# (system_files/etc/pam.d/omarchy-login) now that it exists. --reset leaves the
# greeter offering the first person's account, which is what a fresh image
# wants; a box's own autologin is carried by hurunagus-greetd-config at start.
configure_greeter() {
    echo "::group:: Writing greetd's config (omarchy-system-login --reset)"
    if [[ ! -f /etc/pam.d/omarchy-login ]]; then
        echo "error: /etc/pam.d/omarchy-login is missing; greetd's sessions would have no PAM service" >&2
        exit 1
    fi
    /usr/bin/omarchy-system-login --reset
    local conf=/etc/greetd/config.toml
    grep -q 'command = "/usr/share/omarchy/default/splash/greeter"' "$conf" ||
        { echo "error: $conf does not run Omarchy's greeter" >&2; exit 1; }
    grep -q 'service = "omarchy-login"' "$conf" ||
        { echo "error: $conf does not name the omarchy-login PAM service" >&2; exit 1; }
    grep -q 'user = "greeter"' "$conf" ||
        { echo "error: $conf does not run the greeter as the greeter user" >&2; exit 1; }
    echo "::endgroup::"
}

# Fail the build unless the initramfs really carries plymouth and the omarchy
# theme: dracut embeds the theme named in /etc/plymouth/plymouthd.conf and the
# plugin its ModuleName names, and the systemd unit that starts it in the
# initrd. A kernel with no splash boots to a black screen, so assert the
# archive instead of trusting dracut's exit code. $1 = initramfs path.
assert_plymouth_in_initramfs() {
    local img="$1" listing f
    if [[ ! -s $img ]]; then
        echo "error: no initramfs at $img" >&2
        exit 1
    fi
    # The listing goes into a variable FIRST and is matched with a here-string:
    # `lsinitrd ... | grep -q PATTERN` is a false negative under `set -o
    # pipefail` (grep -q exits on the first match, lsinitrd dies of SIGPIPE).
    listing="$(lsinitrd "$img")" || {
        echo "error: lsinitrd failed on $img" >&2
        exit 1
    }
    for f in \
        usr/bin/plymouthd \
        usr/bin/plymouth \
        usr/lib64/plymouth/script.so \
        usr/lib64/plymouth/label-freetype.so \
        usr/share/fonts/Plymouth.ttf \
        usr/share/plymouth/themes/omarchy/omarchy.plymouth \
        usr/share/plymouth/themes/omarchy/omarchy.script \
        usr/share/plymouth/themes/omarchy/logo.png \
        usr/lib/systemd/system/initrd-switch-root.target.wants/plymouth-start.service; do
        if ! grep -qF -- "$f" <<<"$listing"; then
            echo "error: initramfs $img is missing $f (plymouth-plugin-script + plymouth-plugin-label installed? /etc/plymouth/plymouthd.conf Theme=omarchy? theme files present before dracut? a font fc-match can resolve?)" >&2
            exit 1
        fi
    done
    echo "initramfs ${img} ($(du -h "$img" | cut -f1)): plymouth + the omarchy theme and script plugin inside"
}
