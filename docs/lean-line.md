# The lean line (`:lean`)

Same desktop, Fedora base, nothing in it that a feature does not name.
`Containerfile.lean` + `build_files/lean/` publish
`ghcr.io/wegweg7979/hurunagus-hyprland:lean`; the flagship is untouched.

Measured 2026-12-10 in throwaway `quay.io/fedora/fedora-bootc:45` containers,
`rpm -qa` counted after each block, `%{SIZE}` summed at the end.

## The ladder

| block | +pkgs | total |
|---|---|---|
| bare `fedora-bootc:45` | — | 540 |
| `hyprland-no-session` | +260 | 800 |
| quickshell | +26 | 826 |
| uwsm | +4 | 830 |
| greetd + Hyprland session entry + Xwayland (measured with `sddm` + greeter) | +105 | 935 |
| portals + polkit | +11 | 946 |
| keyring (+PAM) | +4 | 950 |
| mesa dri/vulkan/vaapi | +2 | 952 |
| pipewire + wireplumber | +0 | 952 |
| foot fzf gum jq | +5 | 957 |
| omedora + omedora-settings | +5 | 962 |
| omarchy theme data | +1 | 963 |
| owe + speedtest | +24 | 987 |
| 12 huru apps | +229 | 1216 |
| mpv/yt-dlp/cava | +0 | 1216 |
| nerd fonts | +1 | 1217 |
| brave-origin | +20 | 1237 |
| flatpak | +14 | 1251 |
| qemu + libvirt + virt-install | +168 | 1419 |
| dev/hw/net basics | +43 | 1462 |
| stock kernel (from the base) + kernel-devel-matched | +8 | 1470 |

**1,470 packages / 6.47 GB**, against the flagship's 2,253 / 8.73 GB.

That was the estimate. The image that now exists was **built** (`Containerfile.lean`,
`--build-arg SB_SIGNING=off`) and measures, from inside itself:

| | flagship (base-main) | lean (built) |
|---|---|---|
| packages | 2,253 | **1,447** |
| rpm sizes | 8.73 GB | **5.79 GB** |
| image on disk | 13.6 GB | **7.46 GB** |
| kernel | cachyos | **the base's stock Fedora kernel** (was cachyos `7.3.8-1.cachyos1` + stock removed, in the build measured below) |
| kernel args | — | `preempt=full` via `build_files/lean/kargs.d/40-preempt-full.toml` (Fedora's kernel is `PREEMPT_LAZY` by default) |
| initramfs | — | rebuilt in `phase_base` for the stock kernel, so the plymouth theme is inside it (the base built its own before the payload existed) |
| `bootc container lint` | — | 12 passed, 1 skipped, 2 warnings |

The gap between the 1,470 estimate and the 1,447 build is `install_weak_deps=False`
plus the removals below — the estimate was measured with weak deps on.
Two jumps dominate and neither is removable by list-editing:

- **Hyprland +260.** It is not in Fedora's repos, and its X11/xcb/mesa closure
  comes with it. That is why omedora (or an equivalent COPR) is unavoidable.
- **The huru apps +229**, driven by `qt6-qtwebengine` 277 MB (huruwave's Apple
  Music half), `webkitgtk6.0` 93 MB (iCloud suite), Rust/gpui (flea) and Go
  (hcal).

## Two generations of VA-API, not one

The fleet spans Intel Gen7.5 — Haswell: lounge-box's i5-4690K (HD 4600) and the
MacBook Pro 11,1's i5-4278U (HD 5100) — and Gen8+, Iris Xe on studiobox2 and
Alder Lake-N UHD on mini. Neither VA driver serves the
other's generation, and on an immutable image the missing one cannot be added
later:

- `libva-intel-media-driver` — **iHD**, Gen8+. This is the only one the flagship
  currently ships on this box.
- `intel-vaapi-driver` — **i965**, Gen4.5–9.5. Verified on lounge-box today:
  `rpm -qf /usr/lib64/dri/i965_drv_video.so` → `intel-vaapi-driver-2.4.5`, and
  `vainfo` prints "Intel i965 driver for Intel(R) Haswell Desktop - 2.4.5". Note
  the Fedora package is `intel-vaapi-driver`, *not* the retired name
  `libva-intel-driver`.

What Haswell can actually decode, from that same `vainfo` (11 VLD entrypoints):
H.264 ConstrainedBaseline/Main/High/Multiview/Stereo, MPEG2, VC1, JPEG. **No VP9,
no AV1, no HEVC** — so YouTube on those boxes is software-decoded regardless of
the image (h264ify or an H.264 format selection is the only workaround).

## The MacBook Pro 11,1 (macbook, 192.168.0.20)

Measured on the box: i5-4278U = Haswell-ULT, HD 5100 `[8086:0a2e]`, BCM4360
`[14e4:43a0]`, Apple Bluetooth `05ac:8289`, Codec "Intel Haswell HDMI", trackpad
`bcm5974`, `applesmc`, `hid_apple`, backlight `acpi_video0`. On the current image
it decodes via i965 ("Intel i965 driver for Intel(R) Haswell - 2.4.5").

Two things about it that the image must not break:

- **Its Wi-Fi is `wl`, not `brcmfmac`.** `lsmod` shows `wl`, module at
  `/lib/modules/$(uname -r)/extra/wl/wl.ko.xz`, and `rpm-ostree status` shows
  `LayeredPackages: akmod-wl` + `LocalPackages: rpmfusion-nonfree-release-45`.
  That is the standing exception to "no layered rpms", and it is why
  `kernel-devel-matched` exists in the image: the akmod compiles against
  the running kernel, and the kernel is now the base's stock Fedora build.
  Dropping the headers to save the space would leave this box without Wi-Fi on
  the next kernel bump.
- **Its camera does not work today** — no `/dev/video*`, no `facetimehd` or `uvc`
  module. Wanted later, and the shape is known: `facetimehd` is out-of-tree and
  not in Fedora (verified: no `facetimehd*` package available), so it becomes a
  second layered exception like `akmod-wl`, plus a firmware blob that cannot be
  shipped — `firmware.bin` is extracted from macOS's own
  `AppleCameraInterface` on that machine (`/lib/firmware/facetimehd/` is empty
  today). So: akmod on the host + a one-time extraction step, never an image
  package. Its Broadcom Bluetooth is fine (`btusb` + `linux-firmware`).

## What is deliberately absent

No firefox, no chromium, no tailscale, no voxtype, no awscli, no dotnet, no
ibus, no cups, no nautilus/GNOME stack, no `disktree`/`imv`/`evince`/`htop`, no
`hermes-desktop` RPM (the agent is a per-user install), no `system-flatpaks.list`
and no `flatpak-system-install.service` — flatpaks are the user's choice, the
image only ships `flatpak`. The one removal that needs a block is firmware for hardware no hurunagus box has
(`atheros-firmware`, `nvidia-gpu-firmware`): they arrive with `linux-firmware` in
the base, so no manifest can decline them. The radios that *are* in the fleet are
named explicitly instead — `iwlwifi-mvm-firmware` (studiobox2 AX210, mini's AX101NGW), `realtek-firmware`
(mini's RTL8812BU dongle), `brcmfmac-firmware` (MacBook Pro's Broadcom) — because
with weak deps off, iwlwifi does not come from the base at all.

**The base's unattended reboot is gone too.** `quay.io/fedora/fedora-bootc` ships
`/usr/lib/systemd/system-preset/86-bootc-standard.preset` (`enable
bootc-fetch-apply-updates.timer`) — no rpm owns either preset file, so it is base
image content, and it makes the `bootc` rpm's own service (`ExecStart=/usr/bin/bootc
upgrade --apply --quiet`) pull a new image and **reboot the box 1-3 h later on its
own** (`OnBootSec=1h`, `OnUnitInactiveSec=8h`, `RandomizedDelaySec=2h`). Observed
on lounge-box on 2026-12-13: two lean builds published → two self-reboots
(19:23:49, 21:26:57) with nobody asking. `build_files/lean/build.sh` therefore drops
a `bootc-fetch-apply-updates.service.d/10-no-auto-reboot.conf` that clears
`ExecStart` and re-runs `bootc upgrade --quiet`: the image is still pulled and
queued (visible as `staged`), and `ostree-finalize-staged.service` applies it at the
next shutdown or reboot the user asks for. Masks/`systemctl disable` of the timer
would be the alternative if the line should never touch the registry unattended.

## Two facts worth keeping

**Weak deps cost 705 MB — but only some of it is weak deps.** That number came
from a measurement run with `install_weak_deps` on; the build showed the causes
are mixed, and each needs a different instrument:

- `awscli2` (+`python3-boto3`/`-botocore` behind it) was a **Recommends of
  `hyprglaze`** — verified: `dnf5 repoquery --whatrecommends awscli2` → `hyprglaze`.
  `install_weak_deps=False` handles that one; the spec line is still wrong.
- `python3-boto3` + `python3-s3transfer` + `python3-botocore` (124 MB) are in the
  **bare Fedora bootc base** — cloud tooling, not a weak dep. No flag removes
  them; the build does, with `rpm -e` (dnf5's solver drags gtk4/flea/kde-connect
  in, rpm refuses on a real Requires).
- `fluid-soundfont-lite-patches` (186 MB) **stays**: `gstreamer1-plugins-bad`
  needs `libWildMidi.so.2` → `wildmidi-libs` → `timidity++-patches`, which only
  the soundfont provides. `rpm -q --whatrequires wildmidi-libs` says "nothing"
  because that edge is a soname dependency, not a package name — check with
  `rpm -e --test`, never with `--whatrequires` alone.
- `nvidia-gpu-firmware` + `atheros-firmware` are base packages, removed
  explicitly (nothing in the fleet has that hardware).

Lint warnings left on purpose: `nonempty-run-tmp` (`/run/lock/kdump`,
`/run/lock/lockdev`, `/run/sddm` (until SDDM was retired for greetd) — empty dirs packages create in `%post`, rebuilt
at boot on tmpfs) and `var-tmpfiles` (30-odd `/var/lib/*` dirs Fedora packages
create without tmpfiles entries). Neither is content; both are cosmetic.

**`hyprglaze.spec` Recommends `awscli2`.** Verified:
`dnf5 repoquery --whatrecommends awscli2` → `hyprglaze`. One line in a COPR spec
drags AWS CLI (and `python3-botocore`) into every image. Fix it in
`wegweg7979/hyprglaze-rpm`; with weak deps off it costs nothing here, but it is
still wrong.

## Themes

The 25 stock Omarchy themes (112 MB incl. 83 MB of `omarchy-themes-backgrounds`
stills) are installed only because `omedora` hard-Requires the backgrounds
package. The live theme on this fleet is the user's own `Canopy`, whose stills
live in `~/.config/omarchy/themes/canopy` and whose `colors.toml` is already in
the payload (9 themes, 184 KB). Dropping the stock set is a COPR-side change
(patch the `Requires`), not an image-side one; if it is done, the payload must
gain the full theme (stills too) or a new box boots a theme with no wallpaper.

## Flatpaks, and why the huru apps stay RPM

Five of the ten cannot be sandboxed sanely: `hyprglaze` (writes Hyprland
config + IPC), `hcal` (headless daemon + user unit), the iCloud suite
(sync daemon + keyring + whole-home access), `flea` (default handler + picker —
portals make it second-class) and `omacontrol` (Hyprland IPC +
`~/.config/omarchy`). Three would work only by bundling mpv/ffmpeg/yt-dlp/cava
(~+100 MB runtime each) and would lose host mpv/VA-API. Two are trivial
(`airgraph`, `radio-atlas`) and are 0.5 MB RPMs. Total RPM cost of all ten:
~2.5 MB. Keep them as RPMs.

The payload/rebase loop that used to be two more apps (`hurureplay`,
`hururebase`) is OmaControl's Image page now: the same `/usr` payload reads, the
same hurubase plan, with the two runs handed to a terminal instead of driven
under a pty from a window.

## Known-unverified until the first real build

- **Fonts.** The base carries only `adwaita-sans/mono`; the manifests add the
  emoji font and `omedora-nerd-fonts`. If any UI asks for Noto, add
  `google-noto-sans-fonts`.
- **`atheros-firmware` removal** — every box was checked by hand: AX210
  (studiobox2), Intel AX101NGW + Realtek RTL8812BU (mini, both interfaces live),
  BCM4360 (MacBook Pro 11,1), wired only (lounge-box). No Atheros radio anywhere, so the removal stands; a
  USB dongle of that make means deleting one line.
- **No kernel swap, and that is deliberate.** The lean line runs the base's
  stock Fedora kernel. Full preemption is therefore a *boot argument*, not a
  kernel to maintain: `/usr/lib/bootc/kargs.d/40-preempt-full.toml` in the image
  (`kargs = ["preempt=full"]`), because Fedora builds one kernel with
  `CONFIG_PREEMPT_DYNAMIC=y` and `PREEMPT_LAZY` as the default model. The
  flagship still swaps in CachyOS; the lean line gains no COPR, no `KERNEL_PIN`,
  no weekly pin bump and no Secure Boot signing (Fedora's vmlinuz is signed by
  the key shim already trusts). What it keeps is the initramfs rebuild in
  `phase_base` — the plymouth theme arrives after the base built its own, so
  dropping that block silently loses the boot splash. Two real gaps surfaced on
  the first two runs of this line: `fedora-bootc` carries **no plymouth at all**,
  so the lean box was booting to a black `rhgb` screen with the payload's
  `plymouthd.conf` and splash sitting there unused (`plymouth`, the theme's
  plugin `plymouth-plugin-script` and `plymouth-plugin-label` -- the label
  plugin renders no text at boot but without it plymouth 26.134 segfaults in
  `ply_console_viewer_hide`, so the splash was a verbose boot -- are named in
  `00-desktop.txt`); and the assert itself was a false negative — `lsinitrd … |
  grep -q` under `set -o pipefail` exits **141** (grep closes the pipe, lsinitrd
  dies of SIGPIPE) and fails a perfectly good initramfs, so the listing is
  captured into a variable and matched with a here-string. The assert now reads
  the archive for `themes/spinner/watermark.png` rather than the word "plymouth"
  (libraries match that word while the theme is missing).
- **The kernel phases** were once shared with the flagship (`bash /ctx/build.sh
  kernel|sign`); they are gone from this line, and `lean/build.sh` now accepts
  `base|clean` only.
- **What a fresh session actually needs** — the first build goes red on a name
  that does not resolve, and then a boot is the only way to find a *missing*
  binary behind a menu row.

## Package-name check (done)

All 88 names across the four manifests resolved in a `fedora-bootc:45` container
with the omedora COPR, negativo17, the brave repo and the app COPRs enabled:
`RESOLVED=88/88 MISSING=0`. Two of those names left with `hurureplay` and
`hururebase`, so the count is 86 now and the next build re-runs the check. Two of them (`hyprpicker`,
`gpu-screen-recorder`) live in the omedora COPR, not Fedora — they are the reason
that repo must stay enabled in the build.

## Next steps

1. CI: ~~a second job building `-f Containerfile.lean`~~ **done** —
   `.github/workflows/build-lean.yml` (dispatch-publish from `main`, PRs build
   without publishing).
2. Installer: add a `lean` variant to `hurunagus-installer`'s `variants.conf`.
   **Still open** (checked 2026-12-21: no `lean` entry there yet).
3. hurubase: it takes an image address already, so both lines are reachable
   without changes. **Done by design.**

## What the ~850 missing packages actually are

Set difference, host image vs the measured lean container, by package name:
**852 names / 2.94 GB leave, 70 / 0.68 GB arrive** (2231 names vs 1449; the
`rpm -qa` line counts multilib twice, hence 2253 vs 2231).

| bucket | pkgs | MB | what it was |
|---|---|---|---|
| asked-for cuts | ~20 | 940 | firefox+langpacks 348, voxtype 117, awscli2+botocore 269 (weak deps), dotnet 71, tailscale 50, atheros+nvidia firmware 150, cups+hplip+gutenprint 53 |
| GNOME stack | 36 | 139 | gnome-shell, mutter, control-center, nautilus, orca, rygel, grilo, evolution-data-server, sushi, tecla, malcontent, gweather |
| KDE extras | 57 | 137 | icon themes, kio-extras, kf6 doc/i18n addons — the ones `kde-connect` itself does not need |
| orphan webkit | 2 | 126 | `webkit2gtk4.1` + `javascriptcoregtk4.1`: nothing requires them (the iCloud suite links `webkitgtk6.0`) |
| fonts | 139 | 83 | Yaru 78, Noto Sans 43, CJK/latin extras — Adwaita + nerd + emoji stay |
| dev headers | 27 | 203 | `qt6-*-devel` 56, `vulkan-headers` 40, `libstdc++-devel` 41, misc |
| accessibility | ~12 | 97 | orca, speech-dispatcher, espeak-ng, brltty, liblouis |
| input methods | 21 | 62 | ibus engines, anthy, libpinyin, libchewing (fcitx5 core stays) |
| language runtimes | 107 | 207 | python3 modules 43/50, perl 44/7, ruby-libs 15 — dependency sprawl |
| misc junk | ~15 | 120 | buildah 33, vim-common 39, unicode-ucd 38, mozjs140 20, gettext 18, docbook 15, freeipmi, hdf5, assimp, tree-sitter-cli |
| GStreamer/audio libs | 17 | 45 | plugins the host never loads; Flatpak runtimes bring their own |

Four of these were my mistakes, now fixed: `iwlbluetooth-firmware` (Bluetooth on
both Intel boxes — the base does not carry it), `starship` (the prompt),
`intel-vaapi-driver` (Haswell decode) and `kde-connect` (which I had dropped
from the manifest entirely while the inventory lists it as a used feature).

Left as decisions, not assumptions:

1. `hermes-desktop` 528 MB — the only image-delivered route to the GUI.
2. `kde-connect` 70 pkgs / 186 MB — in the manifest now; say so to cut it.
3. `qt6-*-devel` + `vulkan-headers` 11 pkgs / 147 MB — without them the box
   cannot compile huruwave/hurutube/airgraph; `distrobox` is already in the
   image, so building in a container costs zero packages.
4. `herdr` 20.9 + `lazygit` 20.7 MB — both have `~/.config` state, three history
   hits total.

## Decisions taken (2026-12-10)

- **`starship`: out.** The prompt is not wanted; `~/.config/starship.toml` stays
  on existing boxes and simply stops being read.
- **`herdr`, `lazygit`: out.** Neither is used; neither is in the manifest.
- **No `-devel` block.** Apps are built in containers (`distrobox` and `podman`
  are in the image), so `qt6-*-devel`, `vulkan-headers` and `libstdc++-devel`
  (11 pkgs / 147 MB) are not carried. This also means `kernel-devel-matched`
  is kept *only* for the MacBook's `akmod-wl`, never for on-box app builds.
- **`hermes-desktop` (528 MB): not in the lean line.** Measured reasoning: the
  GUI in use is built per-user from `~/.hermes/hermes-agent` — the running
  process is `~/.hermes/.../linux-unpacked/Hermes` (release dir built 2026-12-08),
  launched by `~/.local/share/applications/com.nousresearch.hermes.desktop`
  (`Exec=/var/home/dan/.local/bin/hermes desktop --skip-build`). The image's copy
  is `/opt/Hermes One` with its own `/usr/share/applications` entry, and its
  config dir `~/.config/hermes-desktop` has not been written since 2026-11-02,
  while the in-use app writes `~/.config/Hermes` continuously. It is a fallback,
  not the daily driver, and `build.sh` re-adds it by URL in one line if wanted.

## The VM smoke test (how this line gets verified)

`bootc-image-builder` needs root and will not pull images, so the sequence is:
`podman save <tag> | SUDO_ASKPASS="$__hermes_sudo_dir/a" sudo "${__hermes_sudo_o[@]}" podman load`, then `build <tag> --type qcow2 --rootfs
btrfs --config <smoke.toml>`. Two gotchas cost a cycle each: `--local` is gone
in current BIB (default), and the image has **no configured default rootfs**
(`/usr/lib/bootc/install/` is empty even in the bare Fedora base), so `--rootfs`
is mandatory.

The smoke config must create a user: a BIB-built disk has no accounts and
`root` with an empty password is refused by PAM. Groups must exist — Fedora's
bootc base has only `wheel`, no `users`. `customizations.kernel.append` is a
**string**, not a list.

Booting it: `-drive snapshot=on` keeps the qcow2 pristine, `-nographic` puts the
serial console on stdio (log in and run commands), and
`-monitor unix:<path>` drives the graphical side — `screendump` for evidence and
`sendkey` to type at the greeter (`sendkey shift-meta_l-b` = SUPER+SHIFT+B).
OMarchy's bindings: SUPER+RETURN terminal, SUPER+SHIFT+B browser.

What the test proved, and what it caught (all fixed): `tuned-ppd` died on
`avc: denied { write } ... tcontext=var_log_t` because `/var/log/tuned` is
created at boot as `var_log_t` (on the flagship it is `tuned_log_t`), so the
power-profile widget had no provider — replaced with `power-profiles-daemon`,
which serves the same D-Bus API natively. `firewalld`, `avahi`, `lm_sensors`,
`thermald` and `intel-lpmd` were missing and are now named. `intel-lpmd` is a
package with a hyphen and a unit with an underscore. And `lean/build.sh` now runs
`set -euo pipefail`: without `-e` a package name that does not resolve is
ignored silently, which is how the wrong `intel_lpmd` spelling shipped.

## Command parity: the check that found the missing Hyprland utils

A lean box booted and "worked", yet Hyprland complained about missing Hyprland
utilities and the IME, nightlight, screenshare picker, `ujust`, `pactl`, ImageMagick
and `tmux` were all absent — none of which a package list proves, because they were
never in the list to begin with. The check is mechanical:

1. Walk `/usr/share/omarchy/{bin,shell,default/hypr}` and extract every command
   token (start of line, after `| && ; $(`, `exec`).
2. Keep the ones that are real executables on a *working* box (the flagship), which
   drops the QML/Lua identifiers that look like commands.
3. Ask a booted lean box which of those are missing: 575 names, 74 missing on the
   first pass.

Of those 74, 63 were legitimate — dropped features (firefox, cliamp, dotnet,
tailscale, voxtype, printing, fingerprint), per-user tools (`gh`, `hermes`, agent
CLIs from mise), positional noise (`GET`, `cancel`, `service`, `script`), and
`sbverify` (installed by the flagship's `sign` phase, so the lean line — which no
longer signs anything — should be expected to lack it).
Eleven were genuine gaps, now named in `00-desktop.txt`: `hyprland-guiutils`,
`hyprland-preview-share-picker`, `hyprsunset`, `fcitx5`, `fcitx5-configtool`,
`just`, `tmux`, `lua`, `wtype`, `ImageMagick`, `pulseaudio-utils`.

Re-run after the fix: 1,501 packages, and nothing missing that the session calls.
The cost is real — those eleven packages and their dependencies are ~46 packages —
and it is the price of the desktop working rather than merely booting.

Follow-up worth doing: turn this into a build-time gate with a committed
`intentional-absent.txt`, so the next such gap fails the build instead of a box.
**Done** (2026-12-15): `build_files/capabilities.tsv` + `check-capabilities.sh`
run at the end of both image builds; deliberately-absent packages are recorded
in that file's header instead. Enabled-unit assertions followed in
`build_files/units.tsv`.

## The ublue "battery" that actually mattered: /etc/containers/policy.json

Rebasing the first box to `:lean` left it **unable to pull any image again**:

```
error: Preparing import: Fetching manifest: containers-policy.json specifies a
default of `insecureAcceptAnything`; refusing usage
```

The ublue base ships `/etc/containers/policy.json` (default `reject`, per-registry
rules, an empty-prefix `docker` entry that accepts the rest). The bare
`fedora-bootc` base does not, and ostree's `/etc` merge **deletes** a file the new
deployment lacks — so the rebase removed it and rpm-ostree then refused to import
anything, including its own next update. A one-way lock: no pulling, no fix by
pulling.

It is now payload: `system_files/etc/containers/policy.json`, identical to the one
that has been working on the flagship (verified byte-for-byte, 2751 bytes, valid
JSON, default `reject`). Recovered on the already-affected box from the retained
old deployment:

```
sudo install -Dm644 "$(ls /ostree/deploy/*/deploy/*/usr/etc/containers/policy.json | head -1)" \
  /etc/containers/policy.json
```

Worth noting while looking at that file: `ghcr.io/wegweg7979` now has a
`sigstoreSigned` rule (key at `/etc/pki/containers/wegweg7979.pub`, the tracked
`cosign.pub`), so our own images are verified on pull instead of falling through
to the empty-prefix `insecureAcceptAnything` entry. This was deliberately not
done until both published tags were verified against that key (done 2026-12-21:
`:latest` and `:lean` both pass `cosign verify --key cosign.pub`). Transition:
the first upgrade to an image carrying the rule is itself pulled under the old
policy, so nothing locks out mid-flight; the rule governs from the next pull
on. A wrong rule or key would lock every box out of updates — re-verify with
cosign before rotating `SIGNING_SECRET`.
