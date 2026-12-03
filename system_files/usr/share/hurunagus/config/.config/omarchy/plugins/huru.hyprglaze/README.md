# huru.hyprglaze — shader wallpaper on the bar

A bar widget for [hyprglaze](https://github.com/slastra/hyprglaze), the Wayland
shader-wallpaper daemon Hurunagus ships. It shows whether the wallpaper is
running and opens a popup with the switches and pickers.

```
 ▍  Shader wallpaper                    [ ●]      <- click the glyph, or right-click to toggle
   2 MONITORS · nebula
   ─────────────────────────────────
   MONITORS
   HDMI-A-1                          [ ●]
   DP-1                              [ ○]
   ─────────────────────────────────
   EFFECT
   Effect            [ coral        ▾]      <- a built-in effect
   THEME
   Theme             [ Rosé Pine    ▾]
   SPEED
   ─────────────────●─────────────   speed 1.00
   ─────────────────────────────────
   SHADER
   Shader            [ nebula       ▾]      <- custom .frag, or a built-in effect
   ─────────────────────────────────
   AUDIO
   Music reactivity                  [ ●]
   Turn it off for every audio effect too   [⟳]
   ─────────────────────────────────
   ~/.config/hypr/hyprglaze.toml
```

## What it drives

Nothing here reimplements hyprglaze. Every control is a call to the
`omarchy-hyprglaze` command shipped in the image, so the panel and a terminal
do exactly the same thing:

| Control | Command |
| --- | --- |
| master switch, right-click the glyph | `omarchy-hyprglaze on` / `off` |
| a monitor's switch | `omarchy-hyprglaze toggle <monitor>` |
| effect picker | `omarchy-hyprglaze set effect <name>` |
| shader picker — a custom `.frag` | `omarchy-hyprglaze set shader <name>` |
| shader picker — a built-in effect | `omarchy-hyprglaze set effect <name>` |
| theme picker | `omarchy-hyprglaze set theme <name>` |
| speed slider | `omarchy-hyprglaze set speed <0-8>` |
| music switch | `omarchy-hyprglaze set music on\|off` |
| the ⟳ button | `omarchy-hyprglaze set music on\|off --all` |

State comes from `omarchy-hyprglaze status --json`, polled every 20 s when the
popup is closed and every 4 s while it is open. The shader list comes from
`omarchy-hyprglaze shaders --json` — the user's own `.frag` files in
`~/.local/share/hyprglaze/shaders` plus the built-in effects — and the theme list
from `hyprglaze --list-themes`, so the pickers are never stale relative to the
binary in the image.

**One picker, two verbs, on purpose.** A shader can only be selected correctly
through the verb that matches it: a built-in effect renders its own fragment and
needs that effect's own uniforms, so it is picked as `set effect <name>` — which
*also clears any custom `shader` override*, because an override left in place
would silently win and the effect would look like it did nothing. A custom
`.frag` uses only the standard uniforms, works under any effect, and is picked as
`set shader <path>`. The row's description in the list says which kind it is.

**Speed is per effect, and 0 means frozen.** The slider writes the *current*
effect's `speed` key in `~/.config/hypr/hyprglaze.toml` (`[coral] speed = 0.417`),
so every effect keeps its own pace and picking another one brings that one's back.
The range is 0–8 in 0.25 steps and the value reads to two decimals; 0 freezes the
animation in place rather than hiding it, which is the useful way to park a
wallpaper you like. An effect with no `speed` in the file shows the daemon's own
default (1.00), and writing one edits the file line by line through
`hyprglaze-conf`, so comments and spacing survive.

hyprglaze hot-reloads its config, so changing a shader, an effect, a theme or a
speed lands on every running instance at once without restarting anything.
Switching a monitor on or off starts/stops that monitor's
`hyprglaze@<monitor>.service` and takes the wallpaper back to Omarchy's own
background when the last one stops.

## Interactions

- **Left-click** the glyph: open the popup.
- **Right-click** the glyph: turn the wallpaper on/off — the shortcut worth
  knowing, since the daemon costs GPU time and is the thing people forget is running.
- **Scroll** over the glyph: step to the next/previous shader.
- The glyph dims when nothing is running.

`showLabel` (widget settings) puts the current shader's name beside the glyph
instead of just the brush icon.

## Files

- `manifest.json` — the bar-widget declaration, `defaultSection: "right"`.
- `Hyprglaze.qml` — the widget and its popup.

The widget also carries an `IpcHandler` (from `Panel`), so
`omarchy-shell huru.hyprglaze open|close|toggle` works from a keybinding or script.

## Notes for whoever edits this

- `Panel` (in `qs.Ui`) is the base item: the bar draws `visible` BarIconButton
  children and the same item owns the `KeyboardPanel` popup, which is why the
  glyph and the popup live in one file. The audio and monitor panels in
  `/usr/share/omarchy/shell/plugins/panels/` are the reference for the
  vocabulary (`ToggleSwitch`, `SearchableDropdown`, `PanelSectionHeader`,
  `PanelSeparator`, `PanelActionButton`, `PanelToolTip`).
- Trailing controls (a switch, a button) cannot be anchored inside a `Row` —
  QtQuick refuses it and the row silently lays out wrong. Use an `Item` with
  `anchors.right` children, as the hero does.
- Inside a `ScrollView`, a child's `parent.width` is the flickable's *content*
  width, not the viewport. Use `scrollArea.availableWidth` or the column
  collapses to its own implicit width and every label truncates.
- Glyphs must be `\uXXXX` escapes with `textFormat: Text.PlainText`; literal
  characters get mangled through the payload.
- Test without an image build: the shell's PATH has `~/.local/bin` ahead of
  `/usr/bin`, so `scp` this directory to `~/.config/omarchy/plugins/huru.hyprglaze/`
  and a current `omarchy-hyprglaze` to `~/.local/bin/`, then
  `omarchy plugin enable huru.hyprglaze && omarchy-restart-shell`. Remove the
  `~/.local/bin` copies afterwards — they shadow the image's own command.
