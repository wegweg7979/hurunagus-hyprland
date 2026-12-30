import QtQuick
import QtQuick.Shapes

// The Hurunagus wordmark, shaded into seven horizontal bands from the theme's
// accent. Hurunagus replacement for the base's Logo.qml (the Omarchy wordmark,
// 1215x285 SVG path, 19 rows, five bands): the same shape of file and the same
// contract with Splash.qml: `color`, `width`/`height`, 800:188 aspect.
//
// Geometry comes from /usr/share/omarchy/logo.svg (this image's Hurunagus
// wordmark, 800x188 viewBox): 14x14 cells on a 14px pitch, inset x=29 y=45,
// seven rows, each cell one subpath. The cells are drawn sharp-cornered
// (the SVG's 1px rx is not carried over: invisible at the scaled size).
//
// /usr/share/hurunagus/changelog.md and build_files/boot-splash-branding.py
// describe the same wordmark: the plymouth boot splash's logo.png is rendered
// from that SVG with the identical seven band colours, so boot and login match.
Item {
  id: logo

  property color color

  width: 810
  height: 190

  readonly property string wordmarkPath: "M29 45h14v14h-14zM85 45h14v14h-14zM113 45h14v14h-14zM169 45h14v14h-14zM197 45h14v14h-14zM211 45h14v14h-14zM225 45h14v14h-14zM239 45h14v14h-14zM281 45h14v14h-14zM337 45h14v14h-14zM365 45h14v14h-14zM421 45h14v14h-14zM463 45h14v14h-14zM477 45h14v14h-14zM491 45h14v14h-14zM547 45h14v14h-14zM561 45h14v14h-14zM575 45h14v14h-14zM617 45h14v14h-14zM673 45h14v14h-14zM715 45h14v14h-14zM729 45h14v14h-14zM743 45h14v14h-14zM757 45h14v14h-14zM29 59h14v14h-14zM85 59h14v14h-14zM113 59h14v14h-14zM169 59h14v14h-14zM197 59h14v14h-14zM253 59h14v14h-14zM281 59h14v14h-14zM337 59h14v14h-14zM365 59h14v14h-14zM379 59h14v14h-14zM421 59h14v14h-14zM449 59h14v14h-14zM505 59h14v14h-14zM533 59h14v14h-14zM589 59h14v14h-14zM617 59h14v14h-14zM673 59h14v14h-14zM701 59h14v14h-14zM29 73h14v14h-14zM85 73h14v14h-14zM113 73h14v14h-14zM169 73h14v14h-14zM197 73h14v14h-14zM253 73h14v14h-14zM281 73h14v14h-14zM337 73h14v14h-14zM365 73h14v14h-14zM379 73h14v14h-14zM421 73h14v14h-14zM449 73h14v14h-14zM505 73h14v14h-14zM533 73h14v14h-14zM617 73h14v14h-14zM673 73h14v14h-14zM701 73h14v14h-14zM29 87h14v14h-14zM43 87h14v14h-14zM57 87h14v14h-14zM71 87h14v14h-14zM85 87h14v14h-14zM113 87h14v14h-14zM169 87h14v14h-14zM197 87h14v14h-14zM211 87h14v14h-14zM225 87h14v14h-14zM239 87h14v14h-14zM281 87h14v14h-14zM337 87h14v14h-14zM365 87h14v14h-14zM393 87h14v14h-14zM421 87h14v14h-14zM449 87h14v14h-14zM463 87h14v14h-14zM477 87h14v14h-14zM491 87h14v14h-14zM505 87h14v14h-14zM533 87h14v14h-14zM561 87h14v14h-14zM575 87h14v14h-14zM589 87h14v14h-14zM617 87h14v14h-14zM673 87h14v14h-14zM715 87h14v14h-14zM729 87h14v14h-14zM743 87h14v14h-14zM29 101h14v14h-14zM85 101h14v14h-14zM113 101h14v14h-14zM169 101h14v14h-14zM197 101h14v14h-14zM225 101h14v14h-14zM281 101h14v14h-14zM337 101h14v14h-14zM365 101h14v14h-14zM407 101h14v14h-14zM421 101h14v14h-14zM449 101h14v14h-14zM505 101h14v14h-14zM533 101h14v14h-14zM589 101h14v14h-14zM617 101h14v14h-14zM673 101h14v14h-14zM757 101h14v14h-14zM29 115h14v14h-14zM85 115h14v14h-14zM113 115h14v14h-14zM169 115h14v14h-14zM197 115h14v14h-14zM239 115h14v14h-14zM281 115h14v14h-14zM337 115h14v14h-14zM365 115h14v14h-14zM407 115h14v14h-14zM421 115h14v14h-14zM449 115h14v14h-14zM505 115h14v14h-14zM533 115h14v14h-14zM589 115h14v14h-14zM617 115h14v14h-14zM673 115h14v14h-14zM757 115h14v14h-14zM29 129h14v14h-14zM85 129h14v14h-14zM127 129h14v14h-14zM141 129h14v14h-14zM155 129h14v14h-14zM197 129h14v14h-14zM253 129h14v14h-14zM295 129h14v14h-14zM309 129h14v14h-14zM323 129h14v14h-14zM365 129h14v14h-14zM421 129h14v14h-14zM449 129h14v14h-14zM505 129h14v14h-14zM547 129h14v14h-14zM561 129h14v14h-14zM575 129h14v14h-14zM631 129h14v14h-14zM645 129h14v14h-14zM659 129h14v14h-14zM701 129h14v14h-14zM715 129h14v14h-14zM729 129h14v14h-14zM743 129h14v14h-14z"

  // The seven bands, top row lightest, bottom darkest: the Omarchy five-step
  // lightness and saturation curve with the rows between the five anchors
  // stepped (0, 1, 2, 3, 4, 5, 6) so a 7-row grid still shades top to bottom.
  // boot-splash-branding.py's band_colors() computes these same colours for
  // the plymouth logo.png; keep the two in step.
  readonly property var bands: {
    const h = color.hslHue < 0 ? 0 : color.hslHue
    const l = color.hslLightness
    const s = color.hslSaturation
    const mid = Math.max(0.45, Math.min(0.72, l))
    return [
      { row: 0, color: Qt.hsla(h, s, Math.min(0.92, mid + (1 - mid) * 0.62), 1) },
      { row: 1, color: Qt.hsla(h, s, Math.min(0.88, mid + (1 - mid) * 0.45), 1) },
      { row: 2, color: Qt.hsla(h, s, Math.min(0.84, mid + (1 - mid) * 0.30), 1) },
      { row: 3, color: Qt.hsla(h, s, mid, 1) },
      { row: 4, color: Qt.hsla(h, s * 0.85, Math.max(0.28, mid * 0.84), 1) },
      { row: 5, color: Qt.hsla(h, s * 0.65, Math.max(0.24, mid * 0.66), 1) },
      { row: 6, color: Qt.hsla(h, s * 0.50, Math.max(0.18, mid * 0.45), 1) }
    ]
  }

  Repeater {
    model: logo.bands

    Item {
      required property var modelData

      x: 0
      y: logo.height * (45 + 14 * modelData.row) / 188
      width: logo.width
      height: logo.height * 14 / 188
      clip: true

      Shape {
        y: -parent.y
        width: logo.width
        height: logo.height

        ShapePath {
          fillColor: modelData.color
          strokeColor: "transparent"
          fillRule: ShapePath.OddEvenFill
          scale: Qt.size(logo.width / 800, logo.height / 188)

          PathSvg {
            path: logo.wordmarkPath
          }
        }
      }
    }
  }
}
