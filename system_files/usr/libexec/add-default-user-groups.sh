#!/bin/bash
set -euo pipefail

# Add every human user to the standard device groups. Runs at every boot
# (the unit has no first-boot condition): usermod -aG is idempotent, and
# users created after first boot get their groups at the next boot instead
# of never. This replaces the old /etc/group appends -- a crash between the
# appends and the marker touch duplicated entries on retry, and the marker
# meant later-created users were skipped forever. Group existence is asked
# of NSS by name (getent), never hardcoded GIDs: libvirt's gid is allocated
# by sysusers, and a group this image does not ship (libvirt included, if
# the daemons ever go) is simply skipped.

DESIRED_GROUPS=(audio video kvm render input libvirt)

present_groups=()
for group in "${DESIRED_GROUPS[@]}"; do
    if getent group "$group" >/dev/null 2>&1; then
        present_groups+=("$group")
    fi
done
if ((${#present_groups[@]} == 0)); then
    echo "add-default-user-groups: none of ${DESIRED_GROUPS[*]} exist on this image; nothing to do" >&2
    exit 0
fi
joined_groups="$(IFS=,; echo "${present_groups[*]}")"

users="$(awk -F: '$3>=1000 && $3<65534 {print $1}' /etc/passwd)"
if [[ -z "$users" ]]; then
    echo "add-default-user-groups: no human users yet; nothing to do"
    exit 0
fi

for user in $users; do
    usermod -aG "$joined_groups" "$user"
done
