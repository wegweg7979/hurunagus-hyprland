#!/usr/bin/env python3
"""Fleet probe — one JSON snapshot of the local machines.

Shared data layer for the fleet dashboard (HURU-FLEET). Reads the same
`hosts` list the morning digest uses (news-collect.py defaults, overridable
from ~/NewsDigest/config.json), probes every box in parallel and prints a
single JSON document on stdout:

    {"generated": "<iso>", "boxes": [ {...per box...} ]}

Design notes (mirrors the news collector on purpose):
  * The local box is read directly, not over ssh — its ssh key is denied and
    the collector already treats "local": true the same way.
  * Remotes use `ssh -o BatchMode=yes -o ConnectTimeout=5` so a sleeping box
    fails in seconds instead of hanging on a password prompt.
  * Deployments come from `rpm-ostree status` (unprivileged), never
    `bootc status` (refuses to run as a normal user).
  * Root `/` usage is never reported: on ostree/composefs it is a read-only
    image mount that always reads 100% ("36M/36M"). /var is the real state.
  * Boxes are de-duplicated on /etc/machine-id (two aliases can be one machine).

No root anywhere. ~1 s for a four-box fleet when everything is awake.
"""
from __future__ import annotations

import json
import re
import socket
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
from pathlib import Path

CONFIG = Path("~/NewsDigest/config.json").expanduser()
SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=accept-new"]

# name/local/role. Overridden by config.json hosts[]. The local flag is NOT
# trusted from either list: load_hosts() re-derives it by matching the entry
# name against this machine's hostname (see _local_name), so a config copied
# from studiobox2 to another box does not mislabel that box as studiobox2.
DEFAULT_HOSTS = [
    {"name": "studiobox2", "role": "daily driver"},
    {"name": "lounge-box"},
    {"name": "mini"},
    {"name": "macbook", "role": "often asleep"},
]

# KEY=VALUE lines, then the raw `rpm-ostree status` block between markers.
MACHINE_CMD = (
    'printf "HOST=%s\\n" "$(hostname)"; '
    'printf "ID=%s\\n" "$(cut -c1-12 /etc/machine-id 2>/dev/null)"; '
    'printf "KERNEL=%s\\n" "$(uname -r)"; '
    'printf "UPTIME=%s\\n" "$(uptime -p 2>/dev/null | sed \'s/^up //\')"; '
    'printf "UPTIME_S=%s\\n" "$(cut -d. -f1 /proc/uptime)"; '
    'printf "LOAD=%s\\n" "$(cut -d\' \' -f1-3 /proc/loadavg)"; '
    'printf "MEM=%s\\n" "$(free -m | awk \'/^Mem:/{print $3"/"$2"/"$7}\')"; '
    'printf "SWAP=%s\\n" "$(free -m | awk \'/^Swap:/{print $3"/"$2}\')"; '
    'printf "VAR=%s\\n" "$(df -h /var 2>/dev/null | awk \'NR==2{print $3"/"$2" "$5}\')"; '
    'printf "NPROC=%s\\n" "$(nproc)"; '
    'printf "CPU=%s\\n" "$(grep -m1 "model name" /proc/cpuinfo | cut -d: -f2 | sed "s/^ //")"; '
    'printf "TEMP=%s\\n" "$(sensors 2>/dev/null | grep -m1 -E "Package id 0|Tctl|Composite|CPU Temperature" '
    '| awk \'{for(i=1;i<=NF;i++) if($i ~ /^\\+/){gsub(/[+\\xc2\\xb0C]/,"",$i); print $i; exit}}\')"; '
    'printf "TEMP_MILLI=%s\\n" "$(cat /sys/class/thermal/thermal_zone*/temp 2>/dev/null | sort -n | tail -1)"; '
    'printf "OSREL=%s\\n" "$(grep -E \'^PRETTY_NAME=\' /etc/os-release | cut -d\'"\' -f2)"; '
    'printf "IP=%s\\n" "$(ip -4 addr show scope global 2>/dev/null | awk \'/inet /{print $2; exit}\')"; '
    'printf "IFACE=%s\\n" "$(ip route get 1.1.1.1 2>/dev/null | sed -n \'s/.*dev \\([^ ]*\\).*/\\1/p\')"; '
    'printf "WIFI=%s\\n" "$(nmcli -t -f ACTIVE,SSID,SIGNAL dev wifi 2>/dev/null | awk -F: \'/^yes/{print $2"|"$3; exit}\')"; '
    'printf "FAILED=%s\\n" "$(systemctl --failed --no-legend 2>/dev/null | wc -l)"; '
    'printf "USERUNITS=%s\\n" "$(systemctl --user --failed --no-legend 2>/dev/null | wc -l)"; '
    'printf "MOUNTS=%s\\n" "$(df -h --output=target,used,size,pcent -x tmpfs -x devtmpfs -x overlay -x squashfs 2>/dev/null '
    '| awk \'NR>1 && $1!="/" && $1!="/sysroot" {print $1"|"$2"|"$3"|"$4}\' | paste -sd\';\\n\')"; '
    'echo "OSTREE_BEGIN"; rpm-ostree status 2>&1 | head -80; echo "OSTREE_END"'
)


def _short_name(name: object) -> str:
    return str(name or "").strip().split(".")[0]


def _local_name() -> str:
    return _short_name(socket.gethostname())


def load_hosts() -> list[dict]:
    try:
        cfg = json.loads(CONFIG.read_text())
        hosts = cfg.get("hosts")
        if not (isinstance(hosts, list) and hosts):
            hosts = DEFAULT_HOSTS
    except Exception:  # noqa: BLE001
        hosts = DEFAULT_HOSTS

    local_name = _local_name()
    normalized: list[dict] = []
    for host in hosts:
        host = dict(host)
        # Local means "this entry names this machine". A stale "local": true
        # carried in from another box's config is discarded, not trusted.
        host["local"] = bool(local_name) and _short_name(host.get("name")) == local_name
        normalized.append(host)
    if local_name and not any(h["local"] for h in normalized):
        # This box is not in the list at all (e.g. a fresh fleet member, or a
        # list that only ever named studiobox2): probe it directly instead of
        # ssh-ing to ourselves under a wrong name.
        normalized.insert(0, {"name": local_name, "local": True,
                              "role": "this machine"})
    return normalized


def run_probe(host: dict) -> dict:
    name = str(host.get("name", "?"))
    local = bool(host.get("local"))
    out = {"name": name, "role": host.get("role"), "local": local,
           "host": name, "reachable": False, "error": None}
    if local:
        try:
            p = subprocess.run(["bash", "-lc", MACHINE_CMD],
                               capture_output=True, text=True, timeout=15)
            raw = p.stdout
        except Exception as e:  # noqa: BLE001
            out["error"] = f"{type(e).__name__}: {e}"[:80]
            return out
    else:
        try:
            p = subprocess.run(["ssh", *SSH_OPTS, name, MACHINE_CMD],
                               capture_output=True, text=True, timeout=12)
        except subprocess.TimeoutExpired:
            out["error"] = "timed out (asleep?)"
            return out
        except Exception as e:  # noqa: BLE001
            out["error"] = f"{type(e).__name__}: {e}"[:80]
            return out
        if p.returncode != 0:
            msg = (p.stderr or "").strip().splitlines()
            tail = msg[-1] if msg else f"ssh exit {p.returncode}"
            if "Permission denied" in (p.stderr or ""):
                tail = "ssh key refused"
            elif "No route to host" in (p.stderr or "") or "Connection timed out" in (p.stderr or ""):
                tail = "no route to host (asleep?)"
            out["error"] = tail[:80]
            return out
        raw = p.stdout

    out.update(parse_probe(raw))
    out["reachable"] = True
    return out


def parse_probe(raw: str) -> dict:
    kv: dict[str, str] = {}
    ostree_lines: list[str] = []
    in_ostree = False
    for line in raw.splitlines():
        if line.strip() == "OSTREE_BEGIN":
            in_ostree = True
            continue
        if line.strip() == "OSTREE_END":
            in_ostree = False
            continue
        if in_ostree:
            ostree_lines.append(line)
        elif "=" in line:
            k, _, v = line.partition("=")
            kv[k.strip()] = v.strip()

    d: dict = {}
    d["id"] = kv.get("ID") or None           # /etc/machine-id (first 12)
    d["kernel"] = kv.get("KERNEL") or None
    d["uptime"] = kv.get("UPTIME") or None
    try:
        d["uptime_secs"] = int(kv.get("UPTIME_S", "") or 0) or None
    except ValueError:
        d["uptime_secs"] = None
    d["load"] = kv.get("LOAD") or None
    d["mem"] = kv.get("MEM") or None
    d["swap"] = kv.get("SWAP") or None
    d["var"] = kv.get("VAR") or None
    d["nproc"] = kv.get("NPROC") or None
    d["cpu_model"] = kv.get("CPU") or None
    d["osrel"] = kv.get("OSREL") or None
    d["ip"] = kv.get("IP") or None
    d["iface"] = kv.get("IFACE") or None
    d["temp_c"] = _temp(kv)
    d["wifi"] = _wifi(kv.get("WIFI", ""))
    d["failed_units"] = _int(kv.get("FAILED"))
    d["user_failed_units"] = _int(kv.get("USERUNITS"))
    d["mounts"] = _mounts(kv.get("MOUNTS", ""))
    d["ostree"] = parse_rpm_ostree("\n".join(ostree_lines))
    return d


def _int(v: str | None):
    try:
        return int((v or "").strip())
    except ValueError:
        return None


def _temp(kv: dict[str, str]):
    t = kv.get("TEMP", "").strip()
    try:
        if t:
            return round(float(t), 1)
    except ValueError:
        pass
    milli = kv.get("TEMP_MILLI", "").strip()
    try:
        if milli:
            val = int(milli)
            if val > 200:          # millidegrees from /sys thermal zones
                return round(val / 1000.0, 1)
    except ValueError:
        pass
    return None


def _wifi(v: str):
    v = (v or "").strip()
    if not v or "|" not in v:
        return None
    ssid, _, sig = v.partition("|")
    return {"ssid": ssid or None, "signal": _int(sig)}


def _mounts(v: str) -> list[dict]:
    out = []
    for row in (v or "").split(";"):
        row = row.strip()
        if not row or "|" not in row:
            continue
        parts = row.split("|")
        if len(parts) != 4:
            continue
        target, used, size, pct = (p.strip().strip("\n") for p in parts)
        # drop the always-100% read-only image mounts
        if used == size and size.endswith("M"):
            continue
        out.append({"mount": target, "used": used, "size": size, "pct": pct})
    return out


def parse_rpm_ostree(block: str) -> dict:
    """booted/staged/rollback out of `rpm-ostree status` (no root needed)."""
    info: dict = {"state": None, "auto": None, "booted": None, "staged": None,
                  "rollback": None}
    deployments: list[dict] = []
    cur: dict | None = None
    for raw in block.splitlines():
        line = raw.rstrip()
        s = line.strip()
        if s.startswith("State:"):
            info["state"] = s.split(":", 1)[1].strip()
            continue
        if s.startswith("AutomaticUpdates:"):
            info["auto"] = s.split(":", 1)[1].strip()
            continue
        if "\u25cf" in line:                       # ● booted marker
            if cur:
                deployments.append(cur)
            cur = {"booted": True}
            s = s.replace("\u25cf", "").strip()
        elif "ostree-image-signed:" in s or "ostree-unverified" in s or \
                s.startswith("ostree://") or "docker://" in s:
            if cur:
                deployments.append(cur)
            cur = {"booted": False}
        elif cur is None:
            continue
        if cur is None:
            continue
        if "docker://" in s or "ostree://" in s:
            cur["ref"] = s.strip()
            m = re.search(r"docker://(\S+)", s)
            if m:
                cur["repo"] = m.group(1)
        m = re.match(r"Digest:\s*(\S+)", s)
        if m:
            cur["digest"] = m.group(1)
        m = re.match(r"Version:\s*(\S+)\s*(?:\(([^)]+)\))?", s)
        if m:
            cur["version"] = m.group(1)
            cur["built"] = m.group(2)
        m = re.match(r"Diff:\s*(.+)", s)
        if m:
            cur["diff"] = m.group(1).strip()
    if cur:
        deployments.append(cur)
    boot_idx = next((i for i, d in enumerate(deployments) if d.get("booted")),
                    None)
    if boot_idx is None:
        return info
    info["booted"] = deployments[boot_idx]
    before = deployments[:boot_idx]
    after = deployments[boot_idx + 1:]
    if before:
        info["staged"] = before[-1]
    if after:
        info["rollback"] = after[0]
    return info


def dedupe(boxes: list[dict]) -> list[dict]:
    """Two aliases can point at one box; keep the first, note the dup."""
    seen: dict[str, str] = {}
    out: list[dict] = []
    for b in boxes:
        mid = b.get("id")
        if mid and mid in seen:
            b = {**b, "duplicate_of": seen[mid], "reachable": False,
                 "error": None}
        elif mid:
            seen[mid] = b["name"]
        out.append(b)
    return out


def main() -> int:
    hosts = load_hosts()
    with ThreadPoolExecutor(max_workers=min(8, len(hosts) or 1)) as ex:
        boxes = list(ex.map(run_probe, hosts))
    boxes = dedupe(boxes)
    doc = {"generated": datetime.now(timezone.utc).isoformat(timespec="seconds"),
           "boxes": boxes}
    json.dump(doc, sys.stdout, indent=1)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
