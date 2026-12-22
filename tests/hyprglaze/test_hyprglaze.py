#!/usr/bin/env python3
"""Tests for the hyprglaze settings stack (hyprglaze-conf, omarchy-hyprglaze, QML).

Stub-based: a fake systemctl / hyprctl / hyprglaze on PATH, a throwaway HOME,
and the real scripts from system_files/. Every test prints PASS/FAIL; exits 1 if
any fail. No root, no user session, no image build needed.

    python3 tests/hyprglaze/test_hyprglaze.py
"""
from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import textwrap
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CONF = os.path.join(ROOT, "system_files", "usr", "bin", "hyprglaze-conf")
WRAPPER = os.path.join(ROOT, "system_files", "usr", "bin", "omarchy-hyprglaze")
PLUGIN_DIR = os.path.join(
    ROOT, "system_files", "usr", "share", "hurunagus", "config",
    ".config", "omarchy", "plugins", "huru.hyprglaze",
)
QML = os.path.join(PLUGIN_DIR, "Hyprglaze.qml")

STUB_SYSTEMCTL = r'''#!/usr/bin/env python3
import json, os, sys
state_path = os.path.join(os.environ["HOME"], "stub-systemctl.json")
def load():
    try:
        with open(state_path) as fh:
            return json.load(fh)
    except OSError:
        return {"units": {}, "enabled": True, "fail_enable": [], "fail_disable": []}
def save(s):
    with open(state_path, "w") as fh:
        json.dump(s, fh)
args = [a for a in sys.argv[1:]]
if "--user" in args:
    args.remove("--user")
cmd = args[0] if args else ""
s = load()
units = s.setdefault("units", {})
def unit_states(pattern="*"):
    prefix = pattern.rstrip("*")
    out = []
    for u, (active, sub) in sorted(units.items()):
        if u.startswith(prefix):
            out.append({"unit": u, "active": active, "sub": sub, "load": "loaded"})
    return out
if cmd == "list-units":
    pattern = args[-1] if args and not args[-1].startswith("-") else "*"
    if "--output=json" in args:
        print(json.dumps(unit_states(pattern)))
    else:
        for u in unit_states(pattern):
            print(f"{u['unit']} loaded {u['active']} {u['sub']}")
elif cmd == "is-active":
    quiet = "--quiet" in args
    unit = args[-1]
    active = units.get(unit, ["inactive", "dead"])[0]
    if not quiet:
        print(active)
    sys.exit(0 if active == "active" else 3)
elif cmd == "list-unit-files":
    if s.get("enabled", True):
        for u in units:
            print(f"{u} enabled enabled")
        if not units:
            print("hyprglaze@.service enabled enabled")
elif cmd == "reset-failed":
    pass
elif cmd == "enable":
    unit = args[-1]
    if unit in s.get("fail_enable", []):
        sys.exit(1)
    units[unit] = ["active", "running"]; save(s)
elif cmd == "disable":
    unit = args[-1]
    if unit in s.get("fail_disable", []):
        sys.exit(1)
    units[unit] = ["inactive", "dead"]; save(s)
elif cmd == "show":
    unit = args[-1]
    print("Result=exit-code\nExecMainStatus=1")
elif cmd == "start":
    units[args[-1]] = ["active", "running"]; save(s)
else:
    sys.exit(0)
'''

STUB_HYPRCTL = r'''#!/usr/bin/env python3
import json, os, sys
home = os.environ["HOME"]
args = sys.argv[1:]
if args and args[0] == "-j" and len(args) > 1 and args[1] == "monitors":
    mons = os.environ.get("STUB_MONITORS", "HDMI-A-1,DP-1").split(",")
    print(json.dumps([{"name": m, "disabled": False} for m in mons]))
elif args and args[0] == "layers":
    layer = False
    try:
        with open(os.path.join(home, "stub-systemctl.json")) as fh:
            st = json.load(fh)
        layer = st.get("layer", False) and any(
            v[0] == "active" for v in st.get("units", {}).values())
    except OSError:
        pass
    if layer:
        print("\tnamespace: hyprglaze")
elif args and args[0] == "reload":
    with open(os.path.join(home, "reloads.log"), "a") as fh:
        fh.write("reload\n")
sys.exit(0)
'''

STUB_BIN = r'''#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
if args and args[0] == "--list-effects":
    print("\n".join(["coral", "fluid", "fire", "swarm", "cellbloom", "moire"]))
elif args and args[0] == "--list-themes":
    print("\n".join(["Breath", "Rosé Pine", "Catppuccin"]))
elif args and args[0] == "--set-theme":
    with open(os.path.join(os.environ["HOME"], "theme.log"), "a") as fh:
        fh.write(args[1] + "\n")
sys.exit(0)
'''


def upstream_music_sections(src_dir: str) -> set[str] | None:
    """Sections whose effect reads audio, derived from upstream Zig source."""
    effects_dir = os.path.join(src_dir, "src", "effects")
    if not os.path.isdir(effects_dir):
        return None
    # effects.zig paramSection: only starfield/milkdrop/ai-buddy are remapped.
    shared = {"starfield": "visualizer", "milkdrop": "visualizer", "ai-buddy": "buddy"}
    sections = set()
    for dirpath, _dirs, files in os.walk(effects_dir):
        for name in files:
            if not name.endswith(".zig"):
                continue
            path = os.path.join(dirpath, name)
            with open(path, encoding="utf-8") as fh:
                text = fh.read()
            if "spawnIfMusic" not in text and "Analyzer.init" not in text:
                continue
            rel = os.path.relpath(path, effects_dir)
            stem = rel.split(os.sep)[0].removesuffix(".zig")
            if stem in {"audio", "spectral", "bands", "effects", "mod"}:
                continue  # shared helpers, not an effect of their own
            effect = stem.replace("_", "-")
            sections.add(shared.get(effect, effect))
    return sections


def upstream_speed_specs(src_dir: str) -> dict | None:
    """{section: {default, min, max}} for effects that read `speed`, from source.

    Parses `params.getFloat("speed", <default>)`, plus the surrounding
    `std.math.clamp(..., <min>, <max>)` when the effect clamps (min/max are
    None when upstream does not clamp).
    """
    import re

    effects_dir = os.path.join(src_dir, "src", "effects")
    if not os.path.isdir(effects_dir):
        return None
    shared = {"starfield": "visualizer", "milkdrop": "visualizer", "ai-buddy": "buddy"}
    plain = re.compile(r'getFloat\("speed",\s*([0-9]+(?:\.[0-9]+)?)\)')
    clamped = re.compile(
        r'getFloat\("speed",\s*([0-9]+(?:\.[0-9]+)?)\)\s*,\s*'
        r'([0-9]+(?:\.[0-9]+)?),\s*([0-9]+(?:\.[0-9]+)?)\)'
    )
    specs = {}
    for dirpath, _dirs, files in os.walk(effects_dir):
        for name in files:
            if not name.endswith(".zig"):
                continue
            path = os.path.join(dirpath, name)
            with open(path, encoding="utf-8") as fh:
                text = fh.read()
            m = plain.search(text)
            if not m:
                continue
            rel = os.path.relpath(path, effects_dir)
            stem = rel.split(os.sep)[0].removesuffix(".zig")
            if stem in {"audio", "spectral", "bands", "effects", "mod"}:
                continue
            effect = stem.replace("_", "-")
            section = shared.get(effect, effect)
            c = clamped.search(text)
            if c:
                specs[section] = {"default": float(c.group(1)),
                                  "min": float(c.group(2)), "max": float(c.group(3))}
            else:
                specs[section] = {"default": float(m.group(1)), "min": None, "max": None}
    return specs


class Base(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="hyprglaze-test-")
        self.bin = os.path.join(self.home, "bin")
        os.makedirs(self.bin)
        self.confdir = os.path.join(self.home, ".config", "hypr")
        os.makedirs(self.confdir)
        self.cfgpath = os.path.join(self.confdir, "hyprglaze.toml")
        self._write_stub("systemctl", STUB_SYSTEMCTL)
        self._write_stub("hyprctl", STUB_HYPRCTL)
        self._write_stub("hyprglaze", STUB_BIN)
        # isolate from the real session: never let a test touch omarchy-restart-hyprctl
        self._write_stub("omarchy-restart-hyprctl", "#!/bin/sh\necho reload-restart >> \"$HOME\"/reloads.log\n")
        self.set_units({})
        self.env = {
            "HOME": self.home,
            "XDG_CONFIG_HOME": os.path.join(self.home, ".config"),
            "XDG_DATA_HOME": os.path.join(self.home, ".local", "share"),
            "PATH": self.bin + ":/usr/bin:/bin",
            "HYPRGLAZE_UNIT": "hyprglaze@",
            "HYPRGLAZE_SYSTEMCTL": os.path.join(self.bin, "systemctl"),
            "HYPRGLAZE_HYPRCTL": os.path.join(self.bin, "hyprctl"),
            "HYPRGLAZE_CONF": CONF,
            "HYPRGLAZE_BIN": os.path.join(self.bin, "hyprglaze"),
            "HYPRGLAZE_MONITORS": "HDMI-A-1 DP-1",
            "STUB_MONITORS": "HDMI-A-1,DP-1",
        }

    def tearDown(self):
        shutil.rmtree(self.home, ignore_errors=True)

    def _write_stub(self, name, body):
        p = os.path.join(self.bin, name)
        with open(p, "w") as fh:
            fh.write(body)
        os.chmod(p, os.stat(p).st_mode | stat.S_IXUSR)

    def set_units(self, units, **extra):
        state = {"units": units, "enabled": True,
                 "fail_enable": extra.get("fail_enable", []),
                 "fail_disable": extra.get("fail_disable", []),
                 "layer": extra.get("layer", False)}
        with open(os.path.join(self.home, "stub-systemctl.json"), "w") as fh:
            json.dump(state, fh)

    def units(self):
        with open(os.path.join(self.home, "stub-systemctl.json")) as fh:
            return json.load(fh)["units"]

    def reloads(self):
        p = os.path.join(self.home, "reloads.log")
        if not os.path.isfile(p):
            return []
        with open(p) as fh:
            return fh.read().splitlines()

    def write_cfg(self, text):
        with open(self.cfgpath, "w") as fh:
            fh.write(textwrap.dedent(text).lstrip("\n"))

    def read_cfg(self):
        with open(self.cfgpath) as fh:
            return fh.read()

    def conf(self, *args):
        return subprocess.run([CONF, *args], env=self.env, capture_output=True, text=True)

    def omarchy(self, *args):
        return subprocess.run([WRAPPER, *args], env=self.env, capture_output=True, text=True)


class ConfTests(Base):
    def test_top_level_set_does_not_rewrite_a_section_key(self):
        self.write_cfg('''
            effect = "coral"

            [coral]
            theme = "Old"
        ''')
        r = self.conf("set", "theme", "Breath")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        top = text.split("[coral]")[0]
        self.assertIn('theme = "Breath"', top)
        self.assertIn('theme = "Old"', text.split("[coral]")[1])

    def test_unset_speed_is_section_scoped(self):
        self.write_cfg('''
            effect = "coral"

            [coral]
            speed = 0.417

            [fluid]
            speed = 2

            [flux]
            speed = 3
        ''')
        r = self.conf("unset", "speed", "--section", "coral")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        coral = text.split("[coral]")[1].split("[fluid]")[0]
        self.assertNotIn("speed", coral)
        self.assertIn("speed = 2", text.split("[fluid]")[1].split("[flux]")[0])
        self.assertIn("speed = 3", text.split("[flux]")[1])

    def test_section_header_with_trailing_comment(self):
        self.write_cfg('''
            effect = "coral"

            [coral] # tuned
            speed = 0.5

            [fluid]
            speed = 1
        ''')
        r = self.conf("set", "speed", "2", "--section", "coral")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        self.assertEqual(text.count("[coral]"), 1)
        self.assertIn("speed = 2", text)
        self.assertIn("speed = 1", text.split("[fluid]")[1])

    def test_set_many_is_one_write(self):
        self.write_cfg('''
            effect = "coral"
            shader = "/tmp/custom.frag"
        ''')
        r = self.conf("set-many", "effect=fire", "shader=")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        self.assertIn('effect = "fire"', text)
        self.assertIn('shader = ""', text)

    def test_music_sections_cover_new_audio_effects(self):
        self.write_cfg('effect = "cellbloom"\n')
        r = self.conf("set", "music", "off")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("music = false", self.read_cfg())
        listed = set(self.conf("sections-music").stdout.split())
        for s in ("cellbloom", "darkwave", "memphis", "orbs", "skein"):
            self.assertIn(s, listed)

    def test_music_all_writes_every_music_section(self):
        self.write_cfg('effect = "fluid"\n')
        r = self.conf("set", "music", "off", "--all")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        for s in self.conf("sections-music").stdout.split():
            self.assertIn(f"[{s}]", text)

    def test_speed_spec_reported_per_effect(self):
        self.write_cfg('effect = "swarm"\n')
        d = json.loads(self.conf("get", "--json").stdout)
        self.assertEqual(d["speed_spec"]["min"], 60.0)
        self.assertEqual(d["speed_spec"]["max"], 900.0)
        self.assertEqual(d["speed_spec"]["unit"], "px/s")
        self.write_cfg('effect = "fire"\n')
        d = json.loads(self.conf("get", "--json").stdout)
        self.assertIsNone(d["speed_spec"])
        self.assertFalse(d["music_supported"])

    def test_music_flag_supported_field(self):
        self.write_cfg('effect = "cellbloom"\n')
        d = json.loads(self.conf("get", "--json").stdout)
        self.assertTrue(d["music_supported"])


class WrapperTests(Base):
    def test_speed_default_only_clears_current_section(self):
        self.write_cfg('''
            effect = "coral"

            [coral]
            speed = 0.417

            [fluid]
            speed = 2

            [flux]
            speed = 3
        ''')
        r = self.omarchy("set", "speed", "default")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        self.assertNotIn("0.417", text)
        self.assertIn("speed = 2", text.split("[fluid]")[1].split("[flux]")[0])
        self.assertIn("speed = 3", text.split("[flux]")[1])

    def test_speed_range_is_enforced_per_effect(self):
        self.write_cfg('effect = "coral"\n')
        r = self.omarchy("set", "speed", "0")
        self.assertEqual(r.returncode, 1)
        self.assertIn("0.1..8", r.stderr)
        r = self.omarchy("set", "speed", "9")
        self.assertEqual(r.returncode, 1)
        self.assertNotIn("speed", self.read_cfg())

        self.write_cfg('effect = "swarm"\n')
        self.assertEqual(self.omarchy("set", "speed", "10").returncode, 1)
        r = self.omarchy("set", "speed", "100")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("speed = 100", self.read_cfg())

        self.write_cfg('effect = "fire"\n')
        r = self.omarchy("set", "speed", "1")
        self.assertEqual(r.returncode, 1)
        self.assertIn("no speed setting", r.stderr)

    def test_set_effect_clears_shader_atomically(self):
        self.write_cfg('''
            effect = "coral"
            shader = "/tmp/mine.frag"
        ''')
        r = self.omarchy("set", "effect", "fire")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        self.assertIn('effect = "fire"', text)
        self.assertIn('shader = ""', text)

    def test_set_shader_accepts_effect_rows(self):
        self.write_cfg('effect = "coral"\nshader = "/tmp/mine.frag"\n')
        r = self.omarchy("set", "shader", "effect:fire")
        self.assertEqual(r.returncode, 0, r.stderr)
        text = self.read_cfg()
        self.assertIn('effect = "fire"', text)
        self.assertIn('shader = ""', text)

    def test_shader_rows_match_set_shader_contract(self):
        shader_dir = os.path.join(self.home, ".local", "share", "hyprglaze", "shaders")
        os.makedirs(shader_dir)
        frag = os.path.join(shader_dir, "nebula.frag")
        with open(frag, "w") as fh:
            fh.write("void main() {}\n")
        r = self.omarchy("shaders", "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        rows = json.loads(r.stdout)
        values = [x["value"] for x in rows]
        self.assertIn(frag, values)
        self.assertIn("effect:fire", values)
        r = self.omarchy("set", "shader", "effect:fire")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_resolve_shader_stores_absolute_path(self):
        shader_dir = os.path.join(self.home, ".local", "share", "hyprglaze", "shaders")
        os.makedirs(shader_dir)
        frag = os.path.join(shader_dir, "waves.frag")
        with open(frag, "w") as fh:
            fh.write("void main() {}\n")
        self.write_cfg('effect = "coral"\n')
        r = self.omarchy("set", "shader", "waves")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(f'shader = "{os.path.realpath(frag)}"', self.read_cfg())

    def test_shaders_does_not_need_systemctl(self):
        env = dict(self.env, HYPRGLAZE_SYSTEMCTL="/nonexistent/systemctl")
        r = subprocess.run([WRAPPER, "shaders", "--json"], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("effect:coral", r.stdout)

    def test_status_json_shape(self):
        self.write_cfg('effect = "coral"\n[coral]\nspeed = 0.4\n')
        self.set_units({
            "hyprglaze@HDMI-A-1.service": ["active", "running"],
            "hyprglaze@DP-1.service": ["failed", "failed"],
            "hyprglaze@eDP-1.service": ["inactive", "dead"],
        })
        r = self.omarchy("status", "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)
        by_mon = {i["monitor"]: i for i in d["instances"]}
        self.assertTrue(by_mon["HDMI-A-1"]["active"])
        self.assertFalse(by_mon["DP-1"]["active"])
        self.assertEqual(by_mon["DP-1"]["state"], "failed")
        self.assertEqual(by_mon["eDP-1"]["state"], "inactive")
        self.assertEqual(d["monitors"], ["HDMI-A-1", "DP-1"])
        self.assertTrue(d["installed"])
        self.assertEqual(d["speed_spec"]["min"], 0.1)
        self.assertTrue(d["music_supported"])

    def test_status_json_survives_missing_hyprctl(self):
        env = dict(self.env, HYPRGLAZE_HYPRCTL="/nonexistent/hyprctl")
        env.pop("HYPRGLAZE_MONITORS", None)
        r = subprocess.run([WRAPPER, "status", "--json"], env=env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)
        self.assertEqual(d["monitors"], [])
        self.assertFalse(d["layer"])

    def test_scoped_off_skips_reload_while_another_monitor_runs(self):
        self.set_units({
            "hyprglaze@HDMI-A-1.service": ["active", "running"],
            "hyprglaze@DP-1.service": ["active", "running"],
        }, layer=True)
        r = self.omarchy("off", "HDMI-A-1")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.units()["hyprglaze@HDMI-A-1.service"][0], "inactive")
        self.assertEqual(self.reloads(), [], "reload must wait for the last instance")
        r = self.omarchy("off")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(self.reloads()), 1)

    def test_on_failure_does_not_abort_remaining_monitors(self):
        self.set_units({}, fail_enable=["hyprglaze@HDMI-A-1.service"])
        r = self.omarchy("on")
        self.assertEqual(r.returncode, 1)
        self.assertIn("FAILED: hyprglaze@HDMI-A-1.service", r.stderr)
        self.assertIn("started: hyprglaze@DP-1.service", r.stdout)

    def test_off_reports_failed_disable(self):
        self.set_units({"hyprglaze@HDMI-A-1.service": ["active", "running"]},
                       fail_disable=["hyprglaze@HDMI-A-1.service"])
        r = self.omarchy("off")
        self.assertEqual(r.returncode, 1)
        self.assertIn("FAILED to stop", r.stderr)

    def test_toggle_recovers_failed_instance(self):
        # A failed-but-known unit: toggle must try ON (like the panel's
        # master switch), not switch it "off" again.
        self.write_cfg('effect = "coral"\n')
        self.set_units({"hyprglaze@HDMI-A-1.service": ["failed", "failed"]})
        r = self.omarchy("toggle")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("started: hyprglaze@HDMI-A-1.service", r.stdout)
        self.assertEqual(self.units()["hyprglaze@HDMI-A-1.service"][0], "active")
        self.assertEqual(self.reloads(), [])

    def test_toggle_turns_off_when_active(self):
        self.write_cfg('effect = "coral"\n')
        self.set_units({
            "hyprglaze@HDMI-A-1.service": ["active", "running"],
            "hyprglaze@DP-1.service": ["active", "running"],
        }, layer=True)
        r = self.omarchy("toggle")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.units()["hyprglaze@HDMI-A-1.service"][0], "inactive")
        self.assertEqual(self.units()["hyprglaze@DP-1.service"][0], "inactive")
        self.assertEqual(len(self.reloads()), 1)


class QmlAndDriftTests(unittest.TestCase):
    def test_qml_has_no_scratch_scripts_and_parses_if_possible(self):
        for junk in ("checkbalance.py", "checkbraces.py"):
            self.assertFalse(os.path.exists(os.path.join(PLUGIN_DIR, junk)), junk)
        qmllint = shutil.which("qmllint")
        if not qmllint:
            self.skipTest("qmllint not installed")
        shell_import = "/usr/share/omarchy/shell"
        cmd = [qmllint]
        if os.path.isdir(shell_import):
            cmd += ["-I", shell_import]
        cmd.append(QML)
        r = subprocess.run(cmd, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr + r.stdout)

    def test_music_sections_match_upstream_source(self):
        src = os.environ.get("HYPRGLAZE_SRC") or os.path.expanduser("~/hyprglaze")
        upstream = upstream_music_sections(src)
        if upstream is None:
            self.skipTest(f"no hyprglaze source at {src} (set HYPRGLAZE_SRC)")
        sys.path.insert(0, os.path.dirname(CONF))
        listed = set(subprocess.run([CONF, "sections-music"], capture_output=True, text=True).stdout.split())
        self.assertEqual(upstream - listed, set(), "audio effects missing from MUSIC_SECTIONS")
        self.assertEqual(listed - upstream, set(), "MUSIC_SECTIONS lists non-audio sections")

    def test_speed_specs_match_upstream_source(self):
        src = os.environ.get("HYPRGLAZE_SRC") or os.path.expanduser("~/hyprglaze")
        upstream = upstream_speed_specs(src)
        if upstream is None:
            self.skipTest(f"no hyprglaze source at {src} (set HYPRGLAZE_SRC)")
        import importlib.machinery, importlib.util
        loader = importlib.machinery.SourceFileLoader("hyprglaze_conf", CONF)
        module_spec = importlib.util.spec_from_loader("hyprglaze_conf", loader)
        conf_mod = importlib.util.module_from_spec(module_spec)
        loader.exec_module(conf_mod)
        specs = conf_mod.SPEED_SPECS
        self.assertEqual(set(upstream), set(specs),
                         "sections reading `speed` have drifted from upstream")
        for section, up in upstream.items():
            spec = specs[section]
            self.assertEqual(spec["default"], up["default"], f"{section} default")
            if up["min"] is not None:
                self.assertEqual(spec["min"], up["min"], f"{section} min")
                self.assertEqual(spec["max"], up["max"], f"{section} max")


if __name__ == "__main__":
    unittest.main(verbosity=2)
