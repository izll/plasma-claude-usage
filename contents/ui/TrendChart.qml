/*
    SPDX-FileCopyrightText: 2026 Hody
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick

// Sparkline (line + soft area fill) of weekly-usage samples.
// samples: array of {t: ms-epoch, session: percent, weekly: percent}
Canvas {
    id: chart

    property var samples: []
    property color lineColor: "#D97757"
    // Weekly reset time (Date). When set, a dashed line shows the even pace:
    // 0% at the start of each 7-day window, 100% at its reset. Usage above the
    // line is faster than the limit allows; below it is slower. null hides it.
    property var resetTime: null
    property color paceColor: "#808080"

    readonly property real periodMs: 604800000

    onSamplesChanged: requestPaint()
    onResetTimeChanged: requestPaint()
    onPaceColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        if (!samples || samples.length < 2) {
            return
        }

        var pad = 2
        var t0 = samples[0].t
        var span = Math.max(samples[samples.length - 1].t - t0, 1)

        function px(s) { return pad + (width - 2 * pad) * (s.t - t0) / span }
        function py(s) { return height - pad - (height - 2 * pad) * Math.min(s.weekly !== undefined ? s.weekly : s.session, 100) / 100 }
        function pxT(t) { return pad + (width - 2 * pad) * (t - t0) / span }
        function pyPct(p) { return height - pad - (height - 2 * pad) * p / 100 }

        // Area fill
        ctx.beginPath()
        ctx.moveTo(px(samples[0]), height)
        for (var i = 0; i < samples.length; i++) {
            ctx.lineTo(px(samples[i]), py(samples[i]))
        }
        ctx.lineTo(px(samples[samples.length - 1]), height)
        ctx.closePath()
        ctx.fillStyle = Qt.alpha(chart.lineColor, 0.15)
        ctx.fill()

        // Line
        ctx.beginPath()
        ctx.moveTo(px(samples[0]), py(samples[0]))
        for (var j = 1; j < samples.length; j++) {
            ctx.lineTo(px(samples[j]), py(samples[j]))
        }
        ctx.strokeStyle = chart.lineColor
        ctx.lineWidth = 2
        ctx.lineJoin = "round"
        ctx.stroke()

        // Even-pace reference: a sawtooth that restarts at each weekly reset
        if (chart.resetTime && chart.resetTime.getTime) {
            var reset = chart.resetTime.getTime()
            var tEnd = t0 + span
            var P = chart.periodMs
            ctx.beginPath()
            var t = t0
            while (t < tEnd) {
                var elapsed = ((t - reset) % P + P) % P
                var boundary = t + (P - elapsed)
                var segEnd = Math.min(boundary, tEnd)
                ctx.moveTo(pxT(t), pyPct(elapsed / P * 100))
                ctx.lineTo(pxT(segEnd), pyPct((elapsed + segEnd - t) / P * 100))
                t = boundary
            }
            ctx.strokeStyle = chart.paceColor
            ctx.lineWidth = 1
            ctx.setLineDash([4, 3])
            ctx.stroke()
            ctx.setLineDash([])
        }
    }
}
