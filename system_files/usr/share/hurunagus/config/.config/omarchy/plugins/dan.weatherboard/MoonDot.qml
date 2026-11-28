import QtQuick
import qs.Commons
import "WeatherModel.js" as Wx

// The moon drawn at its current phase: a faint full disc so it stays findable at
// new moon, with the lit part filled solid on top. Ported from Omarchy's own
// elsewhen panel (MoonDot.qml), so the board's night sky matches the shell's; the
// outline maths lives in this plugin's WeatherModel.js.
Item {
  id: root

  property real phase: 0            // 0 new, 0.25 first quarter, 0.5 full, 0.75 last
  property color color: Commons.Color.foreground

  onPhaseChanged: canvas.requestPaint()
  onColorChanged: canvas.requestPaint()
  onWidthChanged: canvas.requestPaint()
  onHeightChanged: canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    renderStrategy: Canvas.Cooperative

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var r = Math.min(width, height) / 2
      if (r <= 0) return
      ctx.translate(width / 2, height / 2)
      var c = root.color

      ctx.beginPath()
      ctx.arc(0, 0, r, 0, Math.PI * 2)
      ctx.fillStyle = Util.alpha(c, 0.22)
      ctx.fill()

      var lit = Wx.moonLitOutline(root.phase, r, 24)
      if (lit.length > 2) {
        ctx.beginPath()
        ctx.moveTo(lit[0].x, lit[0].y)
        for (var i = 1; i < lit.length; i++) ctx.lineTo(lit[i].x, lit[i].y)
        ctx.closePath()
        ctx.fillStyle = c
        ctx.fill()
      }
    }
  }
}
