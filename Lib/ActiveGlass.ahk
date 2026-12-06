DrawActiveGlass(canvas, rows, now) {
    items := []
    bonus := false
    for row in rows {
        if now >= row[3] + 0
            continue
        items.Push(row)
        bonus := bonus || (row.Length >= 6 && row[6] = "1")
    }
    if !items.Length
        return

    x := 823, y := 493, w := 1074, h := 154
    canvas.RoundRect(x + 1, y + 4, w - 2, h + 2, 28, 0x77100A1B)
    ActiveGlassPanel(canvas, x, y, w, h, 27)
    cooldown := items.Length = 1 && items[1][2] = "COOLDOWN"
    title := cooldown ? "COOLDOWN" : items.Length = 1 ? "ACTIVE PUNISHMENT" : "ACTIVE PUNISHMENTS"
    canvas.Ellipse(x + 26, y + 21, 7, 7, 0xFFD3A9FF)
    canvas.TextNoWrap(title, x + 44, y + 9, 540, 30, 16, 0xFFF0E4FF, true, 0)
    if bonus {
        badgeX := x + w - 163
        canvas.RoundRect(badgeX, y + 10, 137, 27, 13, 0x6967449B, 0x669FC1FF)
        canvas.TextNoWrap("2× BONUS", badgeX, y + 9, 137, 29, 14, 0xFFF0DBFF, true)
    }
    if items.Length > 3
        canvas.TextNoWrap("+" (items.Length - 3), x + w - (bonus ? 217 : 73), y + 9, 36, 29, 13, 0xFFE2CEF9, true)

    count := Min(3, items.Length)
    gap := 11, cellW := (w - 42 - gap * (count - 1)) / count
    loop count {
        index := A_Index
        cellX := x + 21 + (index - 1) * (cellW + gap)
        DrawLiquidEffectTimer(canvas, items[index], cellX, y + 47, cellW, 91, now, index, count)
    }
}

ActiveGlassPanel(c, x, y, w, h, radius) {
    path := GlassRoundPath(x, y, w, h, radius)
    state := c.Push()
    try {
        DllCall("gdiplus\GdipSetClipPath", "Ptr", c.G, "Ptr", path, "Int", 1)
        GlassGradient(c, path, x, y, w, h, 0xFF443060, 0xFF1B102F)
        GlassGradient(c, path, x, y, w, h, 0x6678469F, 0x101A1035, 0)
        GlassGradient(c, path, x, y, w, h, 0x20E4C6FF, 0x001B0D35)
    } finally c.Pop(state)
    try {
        DllCall("gdiplus\GdipDrawPath", "Ptr", c.G, "Ptr", c.Pen(0x9AB8A3D0, 1.3), "Ptr", path)
        inner := GlassRoundPath(x + 2, y + 2, w - 4, h - 4, radius - 2)
        try DllCall("gdiplus\GdipDrawPath", "Ptr", c.G, "Ptr", c.Pen(0x31FFF2FF), "Ptr", inner)
        finally DllCall("gdiplus\GdipDeletePath", "Ptr", inner)
    } finally DllCall("gdiplus\GdipDeletePath", "Ptr", path)
}

DrawLiquidEffectTimer(c, item, x, y, w, h, now, index, count) {
    note := CompactEffectNote(item[4])
    cooldown := item[2] = "COOLDOWN"
    waiting := note = "Focus game" || note = "Queued" || InStr(note, "Solve puzzle")
    remaining := Max(0, item[3] + 0 - now)
    ratio := waiting ? 0 : ActiveGlassRatio(item[5] + 0, item[3] + 0, now)
    path := GlassRoundPath(x, y, w, h, 19)
    saved := c.Push()
    try {
        DllCall("gdiplus\GdipSetClipPath", "Ptr", c.G, "Ptr", path, "Int", 1)
        GlassGradient(c, path, x, y, w, h, 0x58221833, 0x82130D21)
        if ratio > 0
            PaintPurpleLiquid(c, x, y, w, h, ratio, now, index)
    } finally c.Pop(saved)
    try DllCall("gdiplus\GdipDrawPath", "Ptr", c.G, "Ptr", c.Pen(0x756F5988, 1.15), "Ptr", path)
    finally DllCall("gdiplus\GdipDeletePath", "Ptr", path)

    label := cooldown ? "Next round" : ActiveEffectLabel(item[2])
    timer := waiting ? (InStr(note, "Solve puzzle") ? "Solve" : note) : cooldown ? TimeText(remaining) : Format("{:.1f}s", remaining / 1000)
    timeW := count = 1 ? 190 : waiting ? 94 : 86
    inset := timeW + 18
    labelX := x + inset
    labelW := w - 2 * inset
    details := !cooldown && !waiting && note != ""
    textY := y + (details ? 10 : 0)
    textH := details ? 42 : h
    titleSize := count = 1 ? 34 : count = 2 ? 26 : 22
    titleSize := Min(titleSize, titleSize * (labelW - 5) / Max(1, c.MeasureText(label, titleSize, true).W))
    if titleSize < 15
        c.Text(label, labelX, textY, labelW, textH, 15, 0xFFF9F1FF, true)
    else {
        c.TextNoWrap(label, labelX, textY + 1, labelW, textH, titleSize, 0xA0090515, true)
        c.TextNoWrap(label, labelX, textY, labelW, textH, titleSize, 0xFFF9F1FF, true)
    }
    if details
        c.Text(note, labelX, y + 55, labelW, 23, count = 1 ? 17 : 13, 0xFFF0DFFF)
    timerSize := waiting ? (count = 1 ? 23 : 14) : count = 1 ? (cooldown ? 52 : 44) : 29
    timerX := x + w - timeW - 14
    c.TextNoWrap(timer, timerX + 1, y + 1, timeW, h, timerSize, 0xB012071F, true, 2)
    c.TextNoWrap(timer, timerX, y, timeW, h, timerSize, 0xFFFFFFFF, true, 2)
}

ActiveGlassRatio(start, finish, now) {
    return finish > start ? Max(0.0, Min(1.0, (finish - now) / (finish - start))) : 0.0
}

PaintPurpleLiquid(c, x, y, w, h, ratio, now, index) {
    edge := x + w * ratio
    phase := Mod(now, 4300) / 4300 * 6.283185 + index * 1.77
    swell := Min(11, w * ratio * 0.36, w * (1 - ratio) * 0.36)
    a := edge + swell * Sin(phase)
    b := edge + swell * Sin(phase + 2.3)
    m := edge + swell * 0.35 * Sin(phase + 1.1)
    path := 0
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    try {
        DllCall("gdiplus\GdipAddPathBezier", "Ptr", path,
            "Float", a, "Float", y, "Float", m - swell, "Float", y + h * 0.30,
            "Float", m + swell, "Float", y + h * 0.69, "Float", b, "Float", y + h)
        body := 0
        DllCall("gdiplus\GdipClonePath", "Ptr", path, "Ptr*", &body)
        if !body
            return
        try {
            DllCall("gdiplus\GdipAddPathLine", "Ptr", body, "Float", b, "Float", y + h, "Float", x, "Float", y + h)
            DllCall("gdiplus\GdipAddPathLine", "Ptr", body, "Float", x, "Float", y + h, "Float", x, "Float", y)
            DllCall("gdiplus\GdipClosePathFigure", "Ptr", body)
            GlassGradient(c, body, x, y, w, h, 0x9D8653BC, 0xCC4A1E79)
            GlassGradient(c, body, x, y, Max(1, edge - x + swell), h, 0x140F001C, 0x49BB77FA, 0)
        } finally DllCall("gdiplus\GdipDeletePath", "Ptr", body)
        if ratio < 0.998 {
            DllCall("gdiplus\GdipDrawPath", "Ptr", c.G, "Ptr", c.Pen(0x59C181FF, 6), "Ptr", path)
            DllCall("gdiplus\GdipDrawPath", "Ptr", c.G, "Ptr", c.Pen(0xB5EACBFF, 1.4), "Ptr", path)
        }
    } finally DllCall("gdiplus\GdipDeletePath", "Ptr", path)
}

GlassRoundPath(x, y, w, h, r) {
    path := 0, d := 2 * r
    DllCall("gdiplus\GdipCreatePath", "Int", 0, "Ptr*", &path)
    for arc in [[x, y, 180], [x + w - d, y, 270], [x + w - d, y + h - d, 0], [x, y + h - d, 90]]
        DllCall("gdiplus\GdipAddPathArc", "Ptr", path, "Float", arc[1], "Float", arc[2], "Float", d, "Float", d, "Float", arc[3], "Float", 90)
    DllCall("gdiplus\GdipClosePathFigure", "Ptr", path)
    return path
}

GlassGradient(c, path, x, y, w, h, start, finish, direction := 1) {
    rect := Buffer(16), brush := 0
    NumPut("Float", x, "Float", y, "Float", w, "Float", h, rect)
    if DllCall("gdiplus\GdipCreateLineBrushFromRect", "Ptr", rect, "UInt", start, "UInt", finish, "Int", direction, "Int", 3, "Ptr*", &brush)
        return
    try DllCall("gdiplus\GdipFillPath", "Ptr", c.G, "Ptr", brush, "Ptr", path)
    finally DllCall("gdiplus\GdipDeleteBrush", "Ptr", brush)
}
