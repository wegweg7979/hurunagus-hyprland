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
| sddm + wayland greeter + Xwayland | +105 | 935 |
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
| cachyos kernel + devel-matched | +8 | 1470 |

**1,470 packages / 6.47 GB**, against the flagship's 2,253 / 8.73 GB.
Two jumps dominate and neither is removable by list-editing:

- **Hyprland +260.** It is not in Fedora's repos, and its X11/xcb/mesa closure
  comes with it. That is why omedora (or an equivalent COPR) is unavoidable.
- **The huru apps +229**, driven by `qt6-qtwebengine` 277 MB (huruwave's Apple
  Music half), `webkitgtk6.0` 93 MB (iCloud suite), Rust/gpui (flea) and Go
  (hcal).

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

## Two facts worth keeping

**Weak deps cost 705 MB.** On the measured build, `awscli2` 148 + `python3-botocore`
121 + `fluid-soundfont-lite-patches` 186 + `nvidia-gpu-firmware` 101 +
`atheros-firmware` 49 + `nodejs22-docs` 50 + `tailscale` 50 all arrived as
Recommends. The image installs with `--setopt=install_weak_deps=False` and names
the wanted ones instead (`iw`, `iwlwifi-mvm-firmware`, `realtek-firmware`,
`brcmfmac-firmware`, `glibc-langpack-en`).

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

Six of the twelve cannot be sandboxed sanely: `hyprglaze` (writes Hyprland
config + IPC), `hcal` (headless daemon + user unit), `hurureplay`/`hururebase`
(read the `/usr` payload, drive huru\* under a pty with sudo), the iCloud suite
(sync daemon + keyring + whole-home access), `flea` (default handler + picker —
portals make it second-class) and `omacontrol` (Hyprland IPC +
`~/.config/omarchy`). Three would work only by bundling mpv/ffmpeg/yt-dlp/cava
(~+100 MB runtime each) and would lose host mpv/VA-API. Two are trivial
(`airgraph`, `radio-atlas`) and are 0.5 MB RPMs. Total RPM cost of all twelve:
~2.5 MB. Keep them as RPMs.

## Known-unverified until the first real build

- **Fonts.** The base carries only `adwaita-sans/mono`; the manifests add the
  emoji font and `omedora-nerd-fonts`. If any UI asks for Noto, add
  `google-noto-sans-fonts`.
- **`atheros-firmware` removal** — every box was checked by hand: AX210
  (studiobox2), Intel AX101NGW + Realtek RTL8812BU (mini, both interfaces live),
  Broadcom (MacBook Pro), wired only (lounge-box). No Atheros radio anywhere, so the removal stands; a
  USB dongle of that make means deleting one line.
- **The kernel phases** are shared with the flagship (`bash /ctx/build.sh
  kernel|sign`); the first lean build is what proves the reuse.
- **What a fresh session actually needs** — the first build goes red on a name
  that does not resolve, and then a boot is the only way to find a *missing*
  binary behind a menu row.

## Package-name check (done)

All 88 names across the four manifests resolve in a `fedora-bootc:45` container
with the omedora COPR, negativo17, the brave repo and the twelve app COPRs
enabled: `RESOLVED=88/88 MISSING=0`. Two of them (`hyprpicker`,
`gpu-screen-recorder`) live in the omedora COPR, not Fedora — they are the reason
that repo must stay enabled in the build.

## Next steps

1. CI: a second job in `.github/workflows/build.yml` building
   `-f Containerfile.lean` and publishing `:lean` (manual dispatch first).
2. Installer: add a `lean` variant to `hurunagus-installer`'s `variants.conf`.
3. hurubase: it takes an image address already, so both lines are reachable
   without changes.
