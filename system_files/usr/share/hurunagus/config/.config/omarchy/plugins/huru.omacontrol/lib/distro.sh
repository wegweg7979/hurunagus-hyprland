# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.
#
# Which OS this is, asked once per call and remembered for the rest of it.
#
# The CLI is the same everywhere — `omarchy-distro` prints one token — and it
# is the authority rather than a guess at /etc: this desktop is Omarchy on
# Fedora as much as Omarchy on Arch, and a module that asked
# `command -v pacman` would be right by accident and wrong on a mutable Fedora
# box that happens to have an old helper installed.
#
# The three answers are the three ways a package can be changed:
#   arch            pacman, and the AUR for what it does not have
#   fedora          dnf and Flatpak over a writable /usr
#   fedora-ostree   no runtime install at all: an image, a rebake and a reboot

OMACONTROL_DISTRO_SEEN=""

# The token, as `omarchy-distro` prints it, with a fallback for a host whose
# copy predates the command. Remembered for the rest of this invocation —
# `bin/omacontrol` sources every module once per call and exits, so the value
# can never outlive the read that asked for it, and a state read that asks six
# times asks the system once.
omacontrol_distro() {
  if [[ -n $OMACONTROL_DISTRO_SEEN ]]; then
    printf '%s' "$OMACONTROL_DISTRO_SEEN"
    return 0
  fi

  local token=${OMACONTROL_DISTRO:-}
  if [[ -z $token ]]; then
    token=$(capture omarchy-distro 2>/dev/null | head -n1)
  fi

  case $token in
    arch|fedora|fedora-ostree) ;;
    *)
      # A read-only /usr is the fact the token is reporting, so it is asked
      # directly when there is no command to ask.
      if [[ -e /run/ostree-booted ]]; then token=fedora-ostree
      elif command -v dnf >/dev/null 2>&1; then token=fedora
      else token=arch
      fi ;;
  esac

  OMACONTROL_DISTRO_SEEN=$token
  printf '%s' "$token"
}

# The one distinction a page has to make: is there a package manager to hand
# this to, or is every package already in an image that only a rebase changes?
omacontrol_image_mode() {
  [[ $(omacontrol_distro) == fedora-ostree ]]
}

# The Fedora side of the package world, whatever the image mode: an rpm host is
# an rpm host, and `packages-fedora.sh` asks about the image only where the
# answer is different.
omacontrol_rpm_host() {
  local token
  token=$(omacontrol_distro)
  [[ $token == fedora || $token == fedora-ostree ]]
}
