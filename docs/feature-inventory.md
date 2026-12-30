# Feature inventory — hurunagus, measured off the live flagships

Booted: `ghcr.io/wegweg7979/hurunagus-hyprland:latest` = `latest.20261209-010139f`
Measured 2026-12-10 on studiobox2 (i9-12900HK / Iris Xe / AX210 / 2×HDMI).

This is the evidence base for a from-scratch image with **nothing unused**: every
feature that survives gets named here with the ONE tool that provides it, and every
package that loses is named with its size and the reason.

## How it was measured (no guessing)

| Source | What it proves |
|---|---|
| `/proc/*/exe` → `rpm -qf` | 65 distinct binaries running; 40 packages touched at runtime |
| `~/.bash_history` (1000 lines, 147 commands) | 91 binaries used interactively → 51 packages |
| `systemctl` system + `--user` (enabled **and** active) | 140 enabled units, 30 running user units |
| `~/.config/*`, `~/.local/share/*` | an app that has state there has been run |
| `~/.var/app/*` mtime | last launch of every Flatpak |
| `~/.config/mimeapps.list`, `xdg-terminals.list` | what the desktop actually hands files to |
| `rpm -q --whatrequires/--whatrecommends`, `dnf5` | what keeps a package alive |
| `hyprctl`, `~/.config/hypr/*.lua`, `~/.config/omarchy/shell.json` | the desktop surface (keys, bar, panels) |

Caveats stated up front: `/usr` is composefs, so **atime is 1970 — file access time
proves nothing**; the process list is one moment in time; bash history is a sample
(the shell keeps 1000 lines). Everything below is therefore "evidence", not proof of
never-use, and each CUT verdict is reversible by one line in a package list.

## Machine facts that decide packages

- Wi-Fi is **mixed** across the fleet, measured per box: studiobox2 = Intel AX210
  (`iwlwifi`), mini = Intel CNVi **AX101NGW** `[8086:54f0]` on `wlp0s20f3` (.42,
  kernel: "Detected Intel(R) Wi-Fi 6 AX101", RF HR1 B3, firmware
  `so-a0-hr-b0-89.ucode`, associated to the AP and passing traffic) **plus** a
  TP-Link Archer T3U USB dongle, Realtek RTL8812BU `rtw88_8822bu` on
  `wlp0s20f0u1` (.81, the address fleetmsg pins). Both radios sit on the same AP
  and channel, which is the likely cause of the mDNS ambiguity that pin works
  around. No MediaTek/Atheros hardware exists in any box (no `14c3:` PCI ID, no
  `0e8d:` USB ID). MacBook Pro 11,1 = Broadcom **BCM4360** which needs the
  out-of-tree `wl` driver, layered on that host as `akmod-wl` from
  rpmfusion-nonfree — the standing exception to "no layered rpms", and the reason
  `kernel-cachyos-devel-matched` must stay in the image. lounge-box = wired only.
- No fingerprint reader, no camera, no scanner, no WWAN modem on this box →
  `fprintd`, `ModemManager` have no hardware.
- No printer is configured (`lpstat`: "No destinations added") → the CUPS stack runs
  a daemon nobody talks to.
- Bluetooth **is** used (iPhone paired, `bt-agent` running, `mpris-proxy` running).
- Real tailscale daemon is **not** running and never has been on this boot.

## 1. Features that must survive, and the one tool each

| # | Task | The one tool | Delivered as | Evidence |
|---|---|---|---|---|
| 1 | Compositor | Hyprland (`hyprland-no-session` via omedora) | RPM (COPR) | `/usr/bin/Hyprland` running |
| 2 | Shell / bar / panels / menus / notifications | `quickshell` + omarchy shell + Hurunagus payload | RPM + `system_files` | running; `shell.json` names `dan.weather`, `huru.fleet`, `huru.calendar`, `huru.workspaces`, `thord.powerprofile` |
| 3 | Login manager | `greetd` + Omarchy's Quickshell greeter (`hyprland` entry) | RPM | `greetd.service` enabled+active |
| 4 | Session plumbing | `uwsm`, `xdg-desktop-portal(-hyprland/-gtk)`, `xdg-document-portal` | RPM | all running |
| 5 | Terminal | `foot` | RPM | running; `xdg-terminals.list` = `foot.desktop` |
| 6 | Shell + CLI kit | bash, `fzf`, `gum`, `jq`, `starship`, `mise`, coreutils | RPM | history: fzf/gum/jq/mise used |
| 7 | Editor | `nvim` (mimeapps → `omarchy-launch-editor`) | RPM | `nvim` in history; every text/* mime points at it |
| 8 | Browser | `brave-origin` | RPM | running; session default |
| 9 | File manager | `flea` (handler + picker) | RPM (COPR) | `SUPER+SHIFT+F`, `~/.config/flea`, `--default` block in bindings |
| 10 | Music | `huruwave` + `cava` | RPM (COPR) | app config + cava history |
| 11 | Music (CLI) | `cliamp` | release binary in `build.sh` | 19 history hits |
| 12 | Video | `mpv` (engine for hurutube/huruwave) + Haruna (Flatpak) | RPM + Flatpak | mpv running as engine; haruna last used 26 Nov |
| 13 | YouTube video | `hurutube` + `yt-dlp` + `bgutil-pot` | RPM + release binary + unit | unit running |
| 14 | Camera NVR | Frigate (rootless podman quadlet, nginx+go2rtc inside) | user container | `frigate.service` running |
| 15 | Camera wall | `huru-cam` | RPM (COPR) | app config exists |
| 16 | Calendar | `hcal` + `huru.calendar` widget | RPM (COPR) | `hcal.service` running |
| 17 | Cloud drives | `rclone` (Google Drive + iCloud, FUSE mounts) | RPM + user units | both mounts active |
| 18 | iCloud Photos / session | `icloud-for-omarchy` | RPM (COPR) | `~/.local/share/icloud-photos` |
| 19 | Phone | `kde-connect` (+`kdeconnectd`) | RPM, 70 pkgs / 186 MB | trusted device paired, indicator running |
| 20 | Bluetooth | `bluez` + `bt-agent` + `mpris-proxy` | RPM | iPhone paired, agents running |
| 21 | Input method / layout | `fcitx5` core (+gtk/qt) | RPM | `omarchy-fcitx5.service` running |
| 22 | Keyring / secrets | `gnome-keyring` + `gnome-keyring-pam` | RPM | `org.freedesktop.secrets` running |
| 23 | Audio | `pipewire`, `pipewire-pulse`, `wireplumber`, `pamixer` | RPM | all running |
| 24 | Clipboard / screenshot | `wl-clipboard`, `grim`, `slurp`, `wofi` + `omarchy-capture-screenshot` | RPM | `wl-paste` running; omarchy scripts |
| 25 | Wallpaper | omarchy themes + `owed` engine (+ `hyprglaze` shader) | RPM | `owed.service` running, `hyprglaze` packaged, `huru.hyprglaze` plugin |
| 26 | Power / thermal / sensors | `tuned-ppd`, `intel_lpmd`, `thermald`, `lm_sensors` | RPM | all enabled+active |
| 27 | Updates | `rpm-ostree`/`bootc`, `ujust`, omarchy updates, flatpak | RPM | `ujust` = 95 history hits |
| 28 | Containers | `podman` (+quadlets), `distrobox`, `toolbox` | RPM | frigate quadlet, distrobox in history |
| 29 | VM host | `qemu-kvm`, `libvirt-daemon-kvm/-config-network`, `virt-install`, `virt-manager` (Flatpak) | RPM + Flatpak | libvirt sockets enabled |
| 30 | Build toolchain | `gcc`, `gcc-c++`, `cpp`, `make`, `cmake`, `git`, `gh`, `copr-cli` | RPM | he builds huruwave/hurutube/airgraph/fleetmsg here |
| 31 | Kernel | `kernel-cachyos` + `-core` + `-modules` (+ `-devel-matched`, Secure Boot signed) | RPM (COPR) + key | running kernel |
| 32 | Browser-class JS runtime | `nodejs22` | RPM | yt-dlp JS runtime |
| 33 | Fonts | `omedora-nerd-fonts` (bar/terminal glyphs), HuruPixel, Adwaita | RPM + payload | bar renders |
| 34 | AI agent | Hermes agent (per-user `~/.hermes`) | first-login unit | `hermes-gateway.service` running |
| 35 | Fleet pager | `fleetmsg` | `~/.local/bin` | `fleetmsg-inbox-catchup.timer` enabled |
| 36 | Network config | NetworkManager (+dispatcher), firewalld, avahi | RPM | enabled+active |
| 37 | SELinux / audit | `selinux`, `audit` | RPM | enforcing |
| 38 | Btrfs upkeep | `btrfsmaintenance` (scrub only) + drop-ins | RPM + `system_files` | timers enabled |
| 39 | Trash / mounts / thumbnails | `gvfs` | RPM | gvfsd running |
| 40 | Games | Sober/Vinegar (Flatpak), Luanti, SuperTuxKart, Chess, KPat | Flatpak only | `~/.var/app` dirs exist |

Everything above is either running, has state on disk, is on a keybinding/menu row, or
is the engine behind something that runs. None of it is speculative.

## 2. Installed, and nothing uses it — the cut list

Sizes are real `%{SIZE}` from this image. "Reversal" is one line in a package list.

| Package(s) | MB | Why it loses |
|---|---|---|
| `hermes-desktop` ("Hermes One", `/opt/Hermes One`) | **528** | The desktop app the user actually runs is `~/.hermes/hermes-agent/apps/desktop/…/Hermes` (see `/proc`), and `~/.config/hermes-desktop` was last touched 2026-11-02. The RPM is a second, stale Electron copy. **His call — it is the only image-delivered GUI.** |
| `firefox` + `firefox-langpacks` | 348 | Already dropped by `a1e7fcc`; still on the booted deployment. Brave is the session browser, Chromium is the Flatpak second. |
| `awscli2` | 148 | No requirer, no `aws` in history, nothing in the image talks to AWS. |
| `voxtype` | 117 | Dictation backend: no config, no state, unit absent, 0 history hits. Feature offered by a menu row nobody used. |
| `dotnet-runtime-10.0` | 71 | No requirer (weak-dep arrival). |
| `tailscale` | 50 | Daemon not running; no `tailscale` in history. |
| `nodejs22-docs` | 50 | Docs only; the runtime `nodejs22-libs` stays. |
| `atheros-firmware` | 49 | No box has an Atheros radio (AX210 · CNVi + RTL8812BU · Broadcom · wired-only). |
| `disktree` | 28 | Omarchy 4.6 preinstall; baobab (Flatpak) is the disk-usage tool that got used. |
| GNOME desktop remnants (24 pkgs: `gnome-shell`, `gnome-control-center`, `gdm`, `gnome-session-wayland-session`, `gnome-settings-daemon`, `nautilus`, `sushi`, `rygel`, `grilo*`, `orca`, `malcontent*`, `tecla`, `gnome-tour`, `gnome-color-manager`, `gnome-disk-utility`, `gnome-online-accounts`, `gnome-remote-desktop`, `evolution-data-server*`, `evolution-ews-core`) | 134 | Nothing on a Hyprland box uses them. `rpm -q --whatrequires` shows only other GNOME parts. This whole block disappears by construction on a `fedora-bootc` base. |
| CUPS stack (`cups`, `cups-filters`, `cups-browsed`, `system-config-printer*`, `cups-pk-helper`, `ghostscript*`) | 18 | No printer configured; the daemon is enabled and idle. |
| `evince` | 10 | PDFs open in Papers (Flatpak, used) / Okular. |
| `imv` | 0.3 | Images open in Loupe (Flatpak, default handler). |
| `nvtop`, `htop` | 0.8 | `btop` is the one that gets used (83 vs 19 history hits). |
| `ModemManager`, `fprintd`, `fprintd-pam`, `mcelog` | 6 | No WWAN modem, no fingerprint reader, `mcelog` is dead on modern Intel. |
| `yaru-icon-theme` + `yaru-theme` | 55 | Referenced only by omedora's installer script / map / one migration, never by the shipped themes. |
| `ibus` family + `cldr-emoji-annotation*` | — | Already in the current trim block; fcitx5 is the IME. |

Named, and **kept** despite looking cuttable (so nobody re-litigates them):

- `omedora-nerd-fonts` 331 MB — the bar, terminal and menu glyphs resolve from it.
- `omarchy-themes-backgrounds` 79 MB + `omarchy-themes-hurunagus` 25 MB — the theme stills the desktop boots into.
- `edk2-ovmf` 45 MB — hard `Requires` of `qemu-system-x86-core`; the VM feature needs it.
- `qemu-user-static`, `qemu-guest-agent`, `spice-*`, `osinfo-db` — foreign-arch containers and the image's own VM boot tests.
- `gcc`/`gcc-c++`/`cmake`/`kernel-cachyos-devel` (~250 MB) — he compiles his own apps here; `-devel-matched` is what lets a module be built against the running kernel.
- `mise` 184 MB — hard `Requires` of `omedora`.
- `rclone` 115 MB — two live mounts.
- `xorg-x11-server-Xwayland` — X11 clients (Flatpak runtimes, Wine-based games).

## 3. Overlaps: where the box has two tools for one task

"ONE tool one task" applied to what is actually installed:

| Task | Current tools | Used | Recommendation |
|---|---|---|---|
| Browser | `brave-origin` (RPM), `com.brave.Browser`, `org.chromium.Chromium` (both Flatpak) | brave-origin; Chromium 15 Apr; brave flatpak 16 Jun | keep RPM + Chromium Flatpak as the fallback; drop the Brave **Flatpak** |
| Files | `flea` (RPM), `nautilus` (RPM) | flea | drop nautilus |
| Images | Loupe (Flatpak), `imv` (RPM) | Loupe | drop imv |
| Documents | Papers, Okular (Flatpak), `evince` (RPM) | Papers | drop evince; Okular only if annotations are needed |
| Video | `mpv` (engine), Haruna, VLC, Showtime (Flatpak) | mpv always; Haruna 26 Nov; VLC 7 Sep | keep mpv + Haruna; VLC is the audio-mime handler in `mimeapps.list` today — repoint audio at Huruwave/Haruna or keep VLC and drop Showtime |
| Terminals | `foot` (RPM); configs for kitty/alacritty/wezterm/ghostty/Ptyxis | foot | configs are leftovers, not packages — nothing to cut in the image |
| Music | `huruwave`, `cliamp`, Mixxx, Audacity, Blanket (Flatpak) | huruwave + cliamp | as-is (Mixxx/Audacity are recording apps, not players) |
| Monitor/usage | `btop`, `htop`, `nvtop`, Mission Center, CPU-X (Flatpak) | btop | drop htop/nvtop |
| Disk usage | `disktree` (RPM), baobab (Flatpak) | baobab | drop disktree |
| Screenshots | `omarchy-capture-screenshot` (grim/slurp), OBS, gpu-screen-recorder (Flatpak) | omarchy one | as-is (OBS = recording, different task) |
| Wallpaper | `owed` (engine) + `hyprglaze` (shader layer) | owed running | both stay — different layers, 2 MB |
| Dictation | `voxtype` + … | nothing | cut |
| Printing | CUPS | nothing | cut |

## 4. Flatpaks: declared in `system-flatpaks.list` but never (or barely) used

Last-launch dates from `~/.var/app` mtimes. Not image packages — but they ARE declared
payload (`flatpak-system-install.service` installs them on a new box), so the same rule
applies.

| Never launched (<2026-02) | Last used in 2026 |
|---|---|
| Neothesia, Chess, KPat, Lingot, Maps, ExtensionManager, Weather, Ignition, Varia, LeBiniou, Samplebrain, Pitivi, SimpleScan, Snapshot, Clocks, Characters, Connections, Contacts, Logs, Firmware, Fonts, Tuner, dconf-editor, Warehouse, DistroShelf, Mtoc, Kdenlive, Okular, Upscaler, Refine, Clapgrep, Gradia, Fracture | Jan: Blender, Bitwig, Sober, Retro, mixxx, luanti, SuperTuxKart, LeBiniou, DejaDup, Wine(Vinegar) · Feb: Calculator, cpu-x, Blanket, baobab, EasyEffects · Mar–Apr: Papers, chromium, FileRoller · May: LibreOffice, GIMP, Kate, Inkscape, virt-manager, Builder, Pinta · Jun–Aug: Sunshine, brave, Flatseal, Calendar, MediaWriter, MissionCenter, opencode · Sep: VLC, Millisecond · Nov: **Slack, Audacity, Haruna** |

## 5. The from-scratch spec (the lever is the base, not the lists)

Measured ladder (throwaway containers, counted `rpm -qa` after each block):

| stage | pkgs |
|---|---|
| `quay.io/fedora/fedora-bootc:45` | 542 |
| + Hyprland core (hyprland, quickshell, uwsm, portals, foot, mesa, pipewire, Xwayland) | 745 |
| + `omedora` + `omedora-settings` | 752 |
| + login manager: `greetd` + `hyprland` session entry (measured with the earlier `sddm` + `sddm-wayland-generic`) | 777 |
| + `brave-origin` | 800 |
| + `flatpak` | 817 |
| + the huru apps, cava, yt-dlp, nerd fonts, themes | 1,141 / 4.72 GB |
| today's flagship (ublue `base-main`) | 2,253 / 8.73 GB |

A base swap alone buys −531 packages / −1.6 GB once the desktop's own closure is
re-added. On top of that ladder the cuts in §2 remove roughly another 40 packages and
~1.2 GB — of which 528 MB depends on the Hermes-desktop decision.

### Shape

`Containerfile.lean` + `build_files/lean/` — **explicit package lists per feature
block, no resolver, no `EXCLUDED_PACKAGES`, no `dnf5 remove` trim.** Every package is
named by the block that needs it, which is the only way "nothing unused" stays true
after the next upstream release. Nine blocks, each one task:

1. **desktop** — Hyprland/no-session, quickshell, uwsm, portals, greetd, foot, mesa, pipewire/wireplumber, Xwayland, polkit, gnome-keyring(+pam), fcitx5 core, keyd? no. + `glibc-langpack-en`
2. **omarchy** — `omedora`, `omedora-settings`, themes, speedtest (pulls foot/fzf/gum/jq/mise/quickshell/uwsm/python3 by Requires)
3. **payload** — `system_files/` unchanged (look-and-feel, payload replay, login/boot theme, units)
4. **huru apps** — the 12 COPR packages, exactly as today
5. **media/yt** — `mpv`, `yt-dlp`, `cava`, `bgutil-pot` + `openssl3-libs`
6. **hardware** — `bluez`, `bt-agent`, `NetworkManager`, `iwlwifi-mvm-firmware`, `fwupd?`, `tuned-ppd`, `intel_lpmd`, `thermald`, `lm_sensors`
7. **storage/cloud** — `rclone`, `btrfsmaintenance`, gvfs
8. **host** — `podman` + quadlet, `distrobox`, `qemu-kvm`/libvirt, `gcc`/`gcc-c++`/`cmake`/`make`, `git`, `nodejs22`, `kernel-cachyos*` + `-devel-matched` + Secure Boot signing
9. **firmware/updates** — `rpm-ostree`, flatpak, firewalld, avahi (fleetmsg mDNS), SELinux policy

Deliberately absent, by decision: printing, tailscale, voxtype, aws, dotnet, ibus,
atheros firmware, the GNOME desktop stack, `hermes-desktop` (pending), CachyOS'
userland extras, any `*-devel` not needed for kernel modules.

### What does NOT change

- Still Fedora, still bootc/ostree, same signing key, same ghcr owner, same installer.
- Same `system_files/` payload, so the look, the bar plugins, the menu, `omarchy-hurunagus-configs`, HuruPixel and the fleet board are identical.
- Same COPRs — the lean line adds no new build dependency.
- The flagship repo/branch stays untouched; `:lean` is a second tag.

## 6. Open decisions (each one answerable in a word)

1. **Hermes desktop RPM (528 MB)** — cut, keep, or replace the `build.sh` download with nothing and let `~/.hermes` own it? Recommendation: **cut**.
2. **Dictation (voxtype, 117 MB)** — cut? Recommendation: **cut** unless it is wanted as a shipped capability.
3. **Printing (CUPS, 18 MB)** — cut? Recommendation: **cut**.
4. **Where the lean line lives** — same repo as a `:lean` tag (recommended: reuses CI, cosign, installer variants, hurubase) or a separate repo?
5. **Flatpak list** — prune `system-flatpaks.list` to the apps with a launch since ~August (≈14 of 28), keep the rest user-installed, or leave as is?
6. **`kernel-cachyos-devel-matched` + the ~80-package build toolchain (≈250 MB)** — kept because you compile apps here; drop the `-devel` half if out-of-tree modules are never built.
