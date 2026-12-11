# hurunagus-hyprland

What this image is, in the order it changed. Newest first. Kept honest by being
short: the package delta that `rpm -ostree db diff` prints in the tab next to this
one is the machine's account of the same thing, and it cannot be optimistic.

## 2026-12 — the lean line

- **Fedora base, not ublue.** The image is built from `quay.io/fedora/fedora-bootc`
  instead of the ublue desktop base: 1,482 packages instead of 2,231, and every
  one of them is named by the block that needs it.
- **Nothing preinstalled for someone else.** Flatpaks are now a pick, not a
  first-boot script — the Flatpaks tab in this window installs what you choose.
- **Hardware decode on both generations.** `iHD` for Gen8+ (Iris Xe, UHD) and the
  legacy `i965` driver for the two Haswell machines, which was missing for a while
  and made video software-decode there.
- **AirPlay / HomePod sinks** are back: `pipewire-config-raop` enables the RAOP
  discovery module, so they show up as outputs like they did before.
- **Dark GTK apps** are back, and stay back: `adw-gtk3-theme` is what
  `gtk-theme=adw-gtk3-dark` refers to, and a `theme-set` hook re-asserts it after
  every switch. Without the package, and with omedora's `gtk-theme=Adwaita-dark`
  (a name GTK 3.24 cannot resolve), Brave and GTK3 apps draw light.
- **Updates cannot lock themselves out**: `/etc/containers/policy.json` now ships
  in the image. Without it, a rebase to an image that lacks it leaves rpm-ostree
  refusing to import anything, including its own next update.
- **`<name>.local` resolves on a lean box.** `avahi` was in the list but not
  `nss-mdns`, so avahi answered other boxes while glibc on this one had no way to
  ask — every fleet peer looked offline and `fleetmsg` looked uninstalled.
