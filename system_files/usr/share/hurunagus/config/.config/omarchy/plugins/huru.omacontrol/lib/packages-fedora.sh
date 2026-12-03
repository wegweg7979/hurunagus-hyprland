# Part of OmaControl. Sourced by bin/omacontrol; not run on its own.
#
# The Fedora side of the Packages page: what rpm, Flatpak and mise have, what
# is waiting, and what the machine is built from.
#
# The Arch module answers "what is installed" and "what is coming" from one
# database, and both questions have a different shape here:
#
#   installed   rpm -qa, one read of /var/lib/rpm, and the same fields expac
#               gives — size, name, version, and where it came from. Flatpak
#               and mise are read too, because a page called Packages that
#               silently left out the 79 applications and 31 tools a reader
#               installed with `flatpak install` and `mise use` would be
#               answering a smaller question than its title.
#
#   pending     on a mutable Fedora, `dnf check-upgrade`. On an immutable one
#               there is nothing to upgrade: an update is a *staged image*,
#               which rpm-ostree owns, and the authoritative answer to "is one
#               staged" is the `staged` field on a deployment — not the commit
#               timestamps, which say "newer" for a rebuilt image and once
#               reported a phantom update for ever.
#
# The image itself replaces the concept the Arch module calls "the Omarchy
# package": here the desktop *is* part of the image, so its version, its
# reference and when it was deployed are read from rpm-ostree rather than
# looked up in a package list.

# Package metadata is a mirror round trip on a mutable host and a registry
# round trip on an image host, and neither is a five-second read. Its own
# budget, like the Disk walk's, because it is asked on purpose rather than on
# a poll.
OMACONTROL_NET_TIMEOUT=${OMACONTROL_NET_TIMEOUT:-60}

# ---------------------------------------------------------------- what is here
#
# One line per package, tab separated, in the order every reader below expects:
#
#   tier  bytes  name  version  source  installed  summary
#
# `tier` is what can be done with the package: rpm packages are `image` (or
# `layered`, marked by fedora_packages_all), a Flatpak is `flatpak`, a mise
# tool is `mise`. `source` is where it came from, in the words rpm recorded —
# there is no sync database to ask, and the vendor string is exactly the fact
# the Arch page gets from a repository name.
# `installed` is an epoch, and `summary` is last because a summary can contain
# a tab and would otherwise shift every field after it.
fedora_rows_rpm() {
  capture rpm -qa --qf 'image\t%{SIZE}\t%{NAME}\t%{VERSION}-%{RELEASE}\t%{VENDOR}\t%{INSTALLTIME}\t%{SUMMARY}\n'
}

# A Flatpak's size is printed for people ("1.2 GB"), so it is turned back into
# bytes here rather than parsed in every reader that wants to add them up.
# Flatpak prints a narrow no-break space between the two, which is why the
# figure is matched rather than split.
fedora_rows_flatpak() {
  command -v flatpak >/dev/null 2>&1 || return 0
  capture flatpak list --app --columns=application,version,origin,size \
    | awk -F'\t' '
      function bytes(h,   m, n, u, mult) {
        if (h == "") return ""
        if (!match(h, /([0-9.]+)[^0-9A-Za-z]*([A-Za-z]+)/, m)) return ""
        n = m[1] + 0
        u = m[2]
        if (u == "B") mult = 1
        else if (u == "kB" || u == "KB") mult = 1000
        else if (u == "MB") mult = 1000000
        else if (u == "GB") mult = 1000000000
        else if (u == "TB") mult = 1000000000000
        else return ""
        return sprintf("%.0f", n * mult)
      }
      { printf "flatpak\t%s\t%s\t%s\t%s\t\t\n", bytes($4), $1, $2, $3 }'
}

# mise tools are what Omarchy installs its own commands with, and a reader
# looking for "where is opencode from" wants them in the same list. They are
# small and they are directories, so there is no installed size to report —
# an empty cell rather than "0 B", which would answer wrongly.
#
# One row per tool, not per version `mise ls` knows about: the JSON lists the
# versions a config asks for as well as the ones on disk, and `installed` is
# not the field that tells them apart (a tool with a directory of its own can
# still report false). The active one is the one in use; failing that, the
# first is still a real answer, and the version column says which.
fedora_rows_mise() {
  command -v mise >/dev/null 2>&1 || return 0
  capture mise ls --json \
    | jq -r 'to_entries[] | .key as $tool | (.value // []) as $vs
             | (($vs | map(select(.active == true)) | .[0])
                // ($vs | map(select(.installed == true)) | .[0])
                // $vs[0]) as $v
             | select($v != null)
             | [ $tool, ($v.version // "") ] | @tsv' 2>/dev/null \
    | awk -F'\t' '{ printf "mise\t\t%s\t%s\tmise\t\t\n", $1, $2 }'
}

# Packages that are on the machine but not in the image: `rpm-ostree install`
# put them in a deployment overlay. Nothing this project does, and nothing it
# recommends — but a page that called them part of the image would be lying
# about the one difference that decides whether a reboot can undo them.
fedora_layered_names() {
  omacontrol_image_mode || { echo '[]'; return; }
  emit_json "$(capture rpm-ostree status --json \
    | jq -c '[ .deployments[]? | select(.booted == true) | (.packages // [])[]
               | if type == "object" then (.name // "") else . end
               | select(length > 0) ]')" '[]'
}

# ------------------------------------------------------------- all of them
#
# Every installed thing the machine has, as the table draws it: what it costs,
# what version is on the disk, where it came from, and which tier owns it.
#
# Four reads in parallel and one jq, rather than a query per row: 2 170 rpms
# take 0.4 s in one call and a tenth of a second each if asked one at a time.
fedora_packages_all() {
  par_begin || { echo '[]'; return; }
  par_run rpm fedora_rows_rpm
  par_run flatpak fedora_rows_flatpak
  par_run mise fedora_rows_mise
  par_run layered fedora_layered_names
  par_wait
  local rpm flatpak mise layered
  rpm=$(par_get rpm '')
  flatpak=$(par_get flatpak '')
  mise=$(par_get mise '')
  layered=$(par_get layered '[]')
  par_end

  emit_json "$(printf '%s\n%s\n%s\n' "$rpm" "$flatpak" "$mise" \
    | jq -Rc -s --argjson layered "${layered:-[]}" '
      [ split("\n")[] | select(length > 0) | split("\t")
        | { tier: .[0],
            bytes: (.[1] | tonumber? // null),
            name: .[2],
            version: .[3],
            installed: (.[5] | tonumber? // null),
            summary: (.[6:] | join("\t")),
            source: (.[4]
                     | if . == "Fedora Project" then "Fedora"
                       elif startswith("Fedora Copr - user ") then sub("^Fedora Copr - user "; "COPR ")
                       elif . == "(none)" or . == "" then "local"
                       else . end) }
        | . as $p
        | ($layered | index($p.name) != null) as $lay
        | . + { tier: (if $lay then "layered" else $p.tier end),
                layered: $lay,
                repo: $p.source,
                foreign: ((if $lay then "layered" else $p.tier end) != "image") } ]')" '[]'
}

# ------------------------------------------------------------ what is here now
#
# Counts and the total on disk, for the card at the top of the page. Its own
# small read rather than a slice of the list above: this runs on the poll, and
# building 2 280 rows of JSON every ten seconds to add them up would be a
# cost paid by a page nobody is looking at.
fedora_packages_inventory() {
  par_begin || { echo '{}'; return; }
  par_run rpm fedora_count_bytes_rpm
  par_run flatpak fedora_count_bytes_flatpak
  par_run mise fedora_count_mise
  par_run kernels fedora_kernels
  par_wait
  local rpm flatpak mise kernels
  rpm=$(par_get rpm $'0\t0')
  flatpak=$(par_get flatpak $'0\t0')
  mise=$(par_get mise 0)
  kernels=$(par_get kernels '[]')
  par_end

  jq -cn --arg rpm "$rpm" --arg flatpak "$flatpak" --argjson mise "${mise:-0}" \
    --argjson kernels "${kernels:-[]}" '
    ($rpm | split("\t") | map(tonumber? // 0)) as $r
    | ($flatpak | split("\t") | map(tonumber? // 0)) as $f
    | { installed: ($r[0] + $f[0] + $mise),
        rpmInstalled: $r[0],
        flatpakInstalled: $f[0],
        miseInstalled: $mise,
        kernels: $kernels,
        # No orphans to report and no "which package is Omarchy": on an
        # immutable host the desktop is part of the image, and the image is
        # what the page names instead.
        orphans: 0,
        omarchyPackage: "",
        diskBytes: ($r[1] + $f[1]) }'
}

# The same count the table will show, so the card and the list never disagree:
# one row per tool, which is one key each in the JSON mise prints.
fedora_count_mise() {
  command -v mise >/dev/null 2>&1 || { printf '0'; return; }
  local n
  n=$(capture mise ls --json | jq 'keys | length' 2>/dev/null)
  printf '%s' "${n:-0}"
}

fedora_count_bytes_rpm() {
  capture rpm -qa --qf '%{SIZE}\n' \
    | awk '{ n++; s += ($1 + 0) } END { printf "%d\t%.0f\n", n, s }'
}

fedora_count_bytes_flatpak() {
  command -v flatpak >/dev/null 2>&1 || { printf '0\t0\n'; return; }
  fedora_rows_flatpak \
    | awk -F'\t' '$2 != "" { n++; s += $2 } END { printf "%d\t%.0f\n", n, s }'
}

# A kernel is a vmlinuz under /usr/lib/modules, and which package put it there
# is the machine's answer rather than a guess at the name: linux-firmware and
# linux-headers update constantly and neither changes what boots.
fedora_kernels() {
  local images=(/usr/lib/modules/*/vmlinuz)
  [[ -e ${images[0]} ]] || { echo '[]'; return; }
  emit_json "$(capture rpm -qf --qf '%{NAME}\n' "${images[@]}" \
    | jq -Rc -s '[ split("\n")[] | select(length > 0) ] | unique')" '[]'
}

# ------------------------------------------------------------------ the image
#
# What this machine is built from, read the way omedora's own update checker
# reads it: the booted deployment is the version, a deployment marked
# `staged` is an update downloaded and waiting for a reboot, and a non-booted
# sibling that is merely newer in time is a rollback candidate, not an update.
#
# That last distinction is not pedantry. A rebuilt image from the same commit
# keeps the older commit time, so a timestamp comparison reports an update
# that bootc and rpm-ostree both know is not there — this host carries exactly
# that pair right now, and `omarchy-update-available` says "up to date" while
# the timestamps disagree by a day.
fedora_image() {
  omacontrol_image_mode || { echo '{}'; return; }
  local json
  json=$(capture rpm-ostree status --json)
  [[ -n $json ]] || { echo '{}'; return; }

  emit_json "$(printf '%s' "$json" | jq -c '
    (.deployments | map(select(.booted == true)) | .[0]) as $booted
    | (if ($booted == null) then {} else $booted end) as $b
    | ([ .deployments[]? | select(.staged == true) ] | .[0]) as $staged
    | { version: ($b.version // ""),
        ref: (($b."container-image-reference" // "")
              | sub("^.*docker://"; "")),
        at: ($b.timestamp // 0),
        staged: ($staged != null),
        stagedVersion: ($staged.version // ""),
        stagedAt: ($staged.timestamp // 0),
        # The newest deployment either way — booted, staged or a rollback
        # sibling — is when this machine last had an image put on it.
        deployedAt: ([ .deployments[]? | .timestamp // 0 ] | max // 0),
        # How long this install has been an install, as the oldest deployment
        # this host still carries. The Arch page dates it from the first line
        # pacman ever wrote; there is no such log here, and the deployment set
        # is the record of what was actually installed.
        firstAt: ([ .deployments[]? | .timestamp // 0 ] | min // 0) }')" '{}'
}

# --------------------------------------------------------------- what is due
#
# What is waiting, and what it is arriving as. Three sources, because the
# machine has three, and each is skipped when it has nothing to say:
#
#   the image   a staged deployment, which the page draws as its own card
#               rather than as a row — it is one thing, not a package
#   flatpak     `flatpak remote-ls --updates`, which needs the network
#   rpm         `dnf check-upgrade`, only on a mutable host or when packages
#               are layered over an image
#
# The rows are the ones the table can put a version arrow on. The image has no
# row, so it is not in here — `pending.image` in the state document is.
fedora_pending_rows() {
  local updates installed
  updates=$(capture_for "$OMACONTROL_NET_TIMEOUT" flatpak remote-ls --updates \
    --columns=application,version,origin 2>/dev/null)
  [[ -n $updates ]] || return 0
  installed=$(capture flatpak list --app --columns=application,version)

  # Joined in awk: the installed side is 79 lines and the answers are looked up
  # by name, which is faster than handing either to jq as an argument.
  awk -F'\t' -v OFS='\t' '
    NR == FNR { have[$1] = $2; next }
    ($1 in have) && have[$1] != $2 { print $1, have[$1], $2, $3, "flatpak" }' \
    <(printf '%s\n' "$installed") <(printf '%s\n' "$updates")
}

# On a host that can still upgrade rpms, the same question the Arch page asks
# of checkupdates — one network sync, cached, and never on a poll.
fedora_pending_rpms() {
  if omacontrol_image_mode && [[ $(fedora_layered_names) == '[]' ]]; then
    return 0
  fi
  command -v dnf >/dev/null 2>&1 || return 0

  local upgrades installed
  upgrades=$(capture_for "$OMACONTROL_NET_TIMEOUT" dnf -q repoquery --upgrades \
    --qf '%{name}\t%{evr}' 2>/dev/null)
  [[ -n $upgrades ]] || return 0
  installed=$(capture rpm -qa --qf '%{NAME}\t%{VERSION}-%{RELEASE}\n')

  awk -F'\t' -v OFS='\t' '
    NR == FNR { have[$1] = $2; next }
    ($1 in have) && have[$1] != $2 { print $1, have[$1], $2, "", "dnf" }' \
    <(printf '%s\n' "$installed") <(printf '%s\n' "$upgrades")
}

# The refresh the button asks for: everything waiting, as the cache the poll
# reads. Same document shape as the Arch module — checkedAt and items — so the
# page and the poll need to know nothing about which side wrote it.
fedora_packages_refresh() {
  local flatpaks rpms at next
  flatpaks=$(fedora_pending_rows)
  rpms=$(fedora_pending_rpms)

  at=$(date +%s)
  next=$(printf '%s\n%s\n' "$flatpaks" "$rpms" \
    | jq -Rc -s --argjson at "$at" '
      [ split("\n")[] | select(length > 0) | split("\t")
        | { name: .[0], installed: .[1], available: .[2],
            # Where it came from, when the source knows: the remote a Flatpak
            # came from, and nothing for dnf, which does not print one here.
            repo: ((.[3] // "") | if . == "" then null else . end),
            tier: (.[4] // "" | if . == "" then "flatpak" else . end),
            foreign: true,
            explicit: false,
            bytes: null } ]
      | unique_by(.name)
      | { checkedAt: $at, items: . }')

  mkdir -p "$(dirname "$PACKAGES_CACHE")"
  printf '%s\n' "$next" >"$PACKAGES_CACHE" 2>/dev/null
  printf '%s' "$next"
}

# ---------------------------------------------------------------- housekeeping
#
# The two figures the Arch page keeps here — a package cache and the config
# files an upgrade left behind — exist here in the same two shapes: dnf's
# downloaded packages, and the .rpmnew/.rpmsave files rpm writes instead of
# .pacnew when a package ships a config the reader has edited.
fedora_packages_housekeeping() {
  par_begin || { echo '{}'; return; }
  par_run cache du_bytes /var/cache/libdnf5
  par_run dnf5cache du_bytes /var/cache/dnf
  par_run pacnew fedora_rpmnew_count
  par_wait
  local cache dnf5cache pacnew
  cache=$(par_get cache null)
  dnf5cache=$(par_get dnf5cache 0)
  pacnew=$(par_get pacnew 0)
  par_end

  jq -cn --argjson cache "${cache:-null}" --argjson dnf5cache "${dnf5cache:-0}" \
    --argjson pacnew "${pacnew:-0}" '
    { cacheBytes: (if $cache == null and $dnf5cache == 0 then null
                    else (($cache // 0) + $dnf5cache) end),
      pacnew: $pacnew }'
}

fedora_rpmnew_count() {
  local n
  n=$(find /etc -maxdepth 3 \( -name '*.rpmnew' -o -name '*.rpmsave' \) 2>/dev/null | wc -l)
  printf '%s' "${n:-0}"
}

# --------------------------------------------------------------- the history
#
# On an image host "when did this machine change" has an exact answer: the
# deployments it carries, each with the moment it was written and the version
# it brought. That is a better record than a log of file-level upgrades, and
# it is the one rpm-ostree already keeps.
fedora_packages_history() {
  omacontrol_image_mode || { echo '[]'; return; }
  emit_json "$(capture rpm-ostree status --json | jq -c '
    [ .deployments[]?
      | { at: (.timestamp // 0), verb: (if .booted == true then "running" else "deployed" end),
          count: 1, name: (.version // "") } ]
    | sort_by(.at) | reverse | .[0:12]')" '[]'
}

# When the machine was last brought up to date, as an instant. A deployment's
# timestamp is when it was written, which is the moment the image changed.
fedora_packages_last_update() {
  local at
  at=$(fedora_image | jq -r '.deployedAt // 0' 2>/dev/null)
  printf '%s' "${at:-0}"
}

# ------------------------------------------------------------- one of them
#
# Everything the drill-in shows, for whichever of the three tiers the name
# belongs to. rpm can say all of it in one query; a Flatpak is read from its
# own metadata; a mise tool is a directory name.
fedora_packages_info() {
  local name=${1:-}
  [[ -n $name ]] || { echo '{}'; return; }
  local rpm_row flatpak_row

  rpm_row=$(capture rpm -q --qf '%{NAME}\t%{VERSION}-%{RELEASE}\t%{SIZE}\t%{VENDOR}\t%{INSTALLTIME}\t%{URL}\t%{LICENSE}\t%{SUMMARY}\n' \
    -- "$name" 2>/dev/null | head -n1)
  # `rpm -q` says "package foo is not installed" on **stdout**, so an empty
  # answer has to be proved by the record naming the package that was asked
  # for — otherwise the sentence is parsed as a package with no fields.
  [[ $(cut -f1 <<<"$rpm_row") == "$name" ]] || rpm_row=""
  if [[ -n $rpm_row ]]; then
    fedora_rpm_info "$rpm_row"
    return
  fi

  flatpak_row=$(capture flatpak list --app --columns=application,version,origin,size 2>/dev/null \
    | awk -F'\t' -v want="$name" '$1 == want { print; exit }')
  if [[ -n $flatpak_row ]]; then
    fedora_flatpak_info "$name" "$flatpak_row"
    return
  fi

  # A mise tool: the version the list prints, and nothing else the machine
  # knows about it — it is a directory with a binary in it.
  local mise_row
  mise_row=$(fedora_rows_mise | awk -F'\t' -v want="$name" '$3 == want { print $3"\t"$4; exit }')
  if [[ -n $mise_row ]]; then
    emit_json "$(printf '%s\n' "$mise_row" | jq -Rc '
      split("\t") as $f
      | { name: $f[0], version: $f[1], repo: "mise", source: "mise",
          bytes: null, installed: null, url: "", description: "",
          tier: "mise", foreign: true, reason: "mise" }')" '{}'
    return
  fi

  echo '{}'
}

fedora_rpm_info() {
  local row=$1 required
  # The packages that would refuse to see this go. `rpm -q --whatrequires`
  # answers with full NVRA strings; the names are what a reader compares.
  required=$(capture rpm -q --whatrequires --qf '%{NAME}\n' -- "$(cut -f1 <<<"$row")" 2>/dev/null \
    | awk 'NF' | sort -u | head -n 200 \
    | jq -Rc -s '[ split("\n")[] | select(length > 0) ]')

  emit_json "$(printf '%s\n' "$row" | jq -Rc --argjson required "${required:-[]}" '
    split("\t") as $f
    | { name: $f[0], version: $f[1],
        bytes: ($f[2] | tonumber? // null),
        repo: ($f[3] | if . == "Fedora Project" then "Fedora"
                       elif startswith("Fedora Copr - user ") then sub("^Fedora Copr - user "; "COPR ")
                       elif . == "(none)" or . == "" then "local" else . end),
        source: $f[3],
        installed: (if ($f[4] | tonumber? // 0) > 0
                    then ($f[4] | tonumber | strftime("%Y-%m-%d %H:%M")) else null end),
        installedEpoch: ($f[4] | tonumber? // null),
        url: (if $f[5] == "(none)" then "" else $f[5] end),
        license: $f[6],
        description: ($f[7:] | join("\t")),
        requiredBy: $required,
        tier: "image",
        foreign: false,
        reason: "image" }')" '{}'
}

fedora_flatpak_info() {
  local name=$1 row=$2 description
  # The first non-empty line of `flatpak info` is the application's own
  # summary — "OpenCode - Open source AI coding agent" — which is the one
  # thing a column of application ids never says.
  description=$(capture flatpak info "$name" 2>/dev/null \
    | awk 'NF { print; exit }')

  emit_json "$(printf '%s\n' "$row" | jq -Rc --arg description "${description:-}" '
    split("\t") as $f
    | { name: $f[0], version: $f[1], repo: $f[2], source: $f[2],
        bytes: null,
        installed: null,
        url: "",
        description: ($description
                      | sub("^[^-]+ - "; "")),
        tier: "flatpak",
        foreign: true,
        reason: "flatpak" }')" '{}'
}

# What tier a name belongs to, asked of the machine rather than guessed from
# the name: Flatpak application ids and rpm names can look alike.
fedora_pkg_tier() {
  local name=$1
  [[ -n $name ]] || return 0
  if rpm -q --qf '%{NAME}\n' -- "$name" >/dev/null 2>&1; then
    if [[ $(fedora_layered_names) == *"\"$name\""* ]]; then
      printf 'layered'
    else
      printf 'image'
    fi
    return 0
  fi
  if command -v flatpak >/dev/null 2>&1 \
     && flatpak list --app --columns=application 2>/dev/null | grep -Fxq -- "$name"; then
    printf 'flatpak'
    return 0
  fi
  if command -v mise >/dev/null 2>&1 && mise ls --json 2>/dev/null | jq -e --arg n "$name" 'has($n)' >/dev/null 2>&1; then
    printf 'mise'
  fi
}

# A package's own web page, looked up here so the window never passes a URL to
# be opened: an rpm's %{URL} is whatever its packager wrote.
fedora_pkg_url() {
  local name=$1 url
  url=$(capture rpm -q --qf '%{URL}\n' -- "$name" 2>/dev/null | head -n1)
  # Same trap as the drill-in: an unknown name is a sentence on stdout, and a
  # sentence is not a URL. Only an address is handed on.
  if [[ $url == http://* || $url == https://* ]]; then
    printf '%s' "$url"
    return 0
  fi
  # A Flatpak has no URL of its own, and Flathub's page is the one a reader
  # would go looking for.
  if [[ $(fedora_pkg_tier "$name") == flatpak ]]; then
    printf 'https://flathub.org/apps/%s' "$name"
  fi
}

# Removing one, which on an image host is either impossible or a Flatpak.
# Nothing here runs as a `die`: the window hides itself for these, and a
# terminal that says why is a click that answered, where an exit status is a
# click that did nothing.
fedora_remove_package() {
  local name=$1 tier inner
  tier=$(fedora_pkg_tier "$name")

  case $tier in
    image|layered)
      # The exact instruction `omarchy pkg remove` gives on an immutable host,
      # because it is the same fact and the reader may meet it in either place.
      # Both sentences are %q-quoted: the name was read off the machine, and a
      # name is not a promise about what it contains.
      inner="printf '%s\n\n%s\n' $(printf '%q' "$name is part of the image, not installed on top of it.") $(printf '%q' "Remove it from fedora.toml or the Containerfile, rebuild, and rebase. Nothing on this machine can remove it at runtime.")"
      setsid -f omarchy-launch-floating-terminal-with-presentation "$inner" >/dev/null 2>&1
      ;;
    flatpak)
      setsid -f omarchy-launch-floating-terminal-with-presentation \
        "flatpak uninstall $(printf '%q' "$name")" >/dev/null 2>&1
      ;;
    mise)
      setsid -f omarchy-launch-floating-terminal-with-presentation \
        "mise uninstall $(printf '%q' "$name")" >/dev/null 2>&1
      ;;
    *)
      inner="printf '%s\n' $(printf '%q' "Nothing on this machine owns $name.")"
      setsid -f omarchy-launch-floating-terminal-with-presentation "$inner" >/dev/null 2>&1
      ;;
  esac
}

# What the package manager has downloaded and not thrown away. dnf5 keeps its
# metadata and its packages under libdnf5; older dnf kept them under dnf, and a
# machine can still have both directories, so both are measured.
fedora_package_cache_bytes() {
  local a b
  a=$(du_bytes /var/cache/libdnf5)
  b=$(du_bytes /var/cache/dnf)
  [[ $a == null && $b == null ]] && { printf 'null'; return; }
  [[ $a == null ]] && a=0
  [[ $b == null ]] && b=0
  printf '%s' $(( a + b ))
}

# ------------------------------------------------------------------ the apps
#
# Which package owns a desktop entry, for every application at once.
#
# One `rpm -qf` per entry is the only way to get a path back, because rpm
# prints the package and not the file it was asked about — and 400 of them in a
# row is a second, on a poll that runs every five. So the map is built once
# into a cache keyed by the entries themselves, and read after that: the same
# bargain the Arch side gets from `pacman -Qo` taking every path in one call.
fedora_apps_owners() {
  local candidates=$1
  local cache_dir="${XDG_CACHE_HOME:-$HOME_DIR/.cache}/omarchy/omacontrol"
  local cache="$cache_dir/app-owners.json" key stored rows map flatpaks flat_json

  # The Flatpaks are read first because their entries are the ones rpm will
  # never claim: their desktop files come from the runtime's export directory,
  # and the version is the one only Flatpak knows. They also belong in the key,
  # or upgrading an application would leave its old version in the cache.
  flatpaks=$(capture flatpak list --app --columns=application,version 2>/dev/null)
  key=$(printf '%s\n%s\n' "$candidates" "$flatpaks" | sha256sum | cut -c1-16)

  if [[ -r $cache ]]; then
    stored=$(read_file "$cache")
    if [[ $(jq -r '.key // ""' <<<"$stored" 2>/dev/null) == "$key" ]]; then
      jq -c '.map // {}' <<<"$stored" 2>/dev/null
      return
    fi
  fi

  rows=$(printf '%s\n' "$candidates" | cut -f2 | tr '\n' '\0' \
    | xargs -0 -r -n1 -P 8 bash -c '
        p=$(rpm -qf --qf "%{NAME}\t%{VERSION}-%{RELEASE}" -- "$1" 2>/dev/null | head -n1)
        [[ $p == *$'"'"'\t'"'"'* ]] && printf "%s\t%s\n" "$1" "$p"' _)

  # Nearest first, so a packaged application that also drops a copy in the home
  # directory is still owned: the first candidate a package claims wins.
  map=$(awk -F'\t' '
      NR == FNR { id[$2] = $1; next }
      { key = id[$1]
        if (key != "" && !(key in seen)) { seen[key] = 1; print key"\t"$2"\t"$3 } }' \
    <(printf '%s\n' "$candidates") <(printf '%s\n' "$rows") \
    | jq -Rc -s '[ split("\n")[] | select(length > 0) | split("\t")
                   | { key: .[0], value: { package: .[1], version: .[2] } } ] | from_entries')

  flat_json=$(printf '%s\n' "$flatpaks" \
    | jq -Rc -s '[ split("\n")[] | select(length > 0) | split("\t")
                   | { key: .[0], value: { package: "", version: (.[1] // "") } } ]
                 | from_entries')
  map=$(jq -cn --argjson flat "${flat_json:-{\}}" --argjson rpm "${map:-{\}}" '
    $flat + $rpm')

  mkdir -p "$cache_dir"
  jq -cn --arg key "$key" --argjson map "$map" \
    '{ key: $key, at: (now | floor), map: $map }' >"$cache" 2>/dev/null
  printf '%s' "$map"
}

# Removing an application, which on this side is a Flatpak or an image package
# and never a `pacman -Rns`.
fedora_apps_remove() {
  local id=$1 owner inner
  if command -v flatpak >/dev/null 2>&1 \
     && flatpak list --app --columns=application 2>/dev/null | grep -Fxq -- "$id"; then
    setsid -f omarchy-launch-floating-terminal-with-presentation \
      "flatpak uninstall $(printf '%q' "$id")" >/dev/null 2>&1
    return 0
  fi

  owner=$(app_owner "$id")
  if [[ -z $owner ]]; then
    # Said in the terminal rather than as an error nobody is there to read:
    # the window hides itself for this.
    inner="printf '%s\n' $(printf '%q' "No package owns $id. It was installed by hand, so it has to be removed by hand.")"
    setsid -f omarchy-launch-floating-terminal-with-presentation "$inner" >/dev/null 2>&1
    return 0
  fi

  fedora_remove_package "$owner"
}

#
# The subcommands the window calls, answered the way this machine can answer
# them. The two that cannot exist on an image host here say so in a terminal
# instead of disappearing: a button that does nothing when pressed is worse
# than one that explains why it cannot.
packages_fedora_cmd() {
  case ${1:-state} in
    state|poll) packages_state ;;
    list) fedora_packages_all ;;
    refresh) fedora_packages_refresh ;;
    fetch) packages_fetch ;;
    stale) packages_stale && echo true || echo false ;;
    info) shift; fedora_packages_info "${1:-}" ;;
    # Omarchy's own update, which is distro-aware: it rebases the image and
    # runs the migrations on an image host, and is dnf plus Flatpak on a
    # mutable one. It re-execs under `script` and asks for confirmation, so it
    # must have a terminal — detached, that prompt waits for a keypress that
    # can never come and holds the update lock for ever.
    update) setsid -f omarchy-launch-floating-terminal-with-presentation \
      "omarchy-update" >/dev/null 2>&1 ;;
    # dnf5 keeps no superseded versions, so there is no package cache to prune;
    # what does accumulate is a Flatpak runtime nothing uses any more.
    clean) setsid -f omarchy-launch-floating-terminal-with-presentation \
      "flatpak uninstall --unused" >/dev/null 2>&1 ;;
    # omedora leaves `dnf autoremove` out on purpose, and an image has no
    # orphans at all: every package belongs to the image. Saying that is more
    # use than opening a terminal that prints nothing.
    orphans) setsid -f omarchy-launch-floating-terminal-with-presentation \
      "printf '%s\n' 'Nothing here is orphaned. Every package belongs to the image, so removal is a rebake.'" \
      >/dev/null 2>&1 ;;
    # rpm writes .rpmnew and .rpmsave where pacman writes .pacnew, and there is
    # no pacdiff to open them with — so they are listed, and left to the
    # reader's own tools.
    pacnew) setsid -f omarchy-launch-floating-terminal-with-presentation \
      "find /etc -maxdepth 3 \( -name '*.rpmnew' -o -name '*.rpmsave' \) -print | less" \
      >/dev/null 2>&1 ;;
    remove) shift
      [[ -n ${1:-} ]] || die "usage: omacontrol packages remove <name>"
      fedora_remove_package "$1" ;;
    # Omarchy's own picker already knows what an immutable host is and says so,
    # so there is no second copy of that sentence here.
    pick) setsid -f omarchy-launch-floating-terminal-with-presentation \
      "omarchy-pkg-remove" >/dev/null 2>&1 ;;
    site) shift
      [[ -n ${1:-} ]] || die "usage: omacontrol packages site <name>"
      local url
      url=$(fedora_pkg_url "$1")
      [[ -n $url ]] || die "no web page for $1"
      setsid -f xdg-open "$url" >/dev/null 2>&1 ;;
    log) setsid -f omarchy-launch-tui "less +G /var/log/dnf5.log" >/dev/null 2>&1 ;;
    *) die "usage: omacontrol packages poll|list|refresh|fetch|stale|info <name>|update|clean|orphans|pacnew|remove <name>|pick|site <name>|log" ;;
  esac
}
