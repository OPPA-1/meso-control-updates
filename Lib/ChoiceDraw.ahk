ChoiceCards() {
    static cards := [[44, 139, 392, 149], [464, 156, 146, 115], [638, 139, 392, 149]]
    return cards
}

ChoiceHit(x, y) {
    for i, rect in ChoiceCards()
        if x >= rect[1] && x < rect[1] + rect[3] && y >= rect[2] && y < rect[2] + rect[4]
            return i
    return 0
}

DrawChoice(c, left, right, viewer, keys, start, deadline, now, hovered := 0) {
    ratio := ActiveGlassRatio(start, deadline, now)
    c.RoundRect(7, 9, 1060, 410, 33, 0xFF0B0612)
    ChoiceGradient(c, 8, 4, 1058, 409, 32, 0xFF241437, 0xFF110A1E)
    c.RoundRect(8, 4, 1058, 409, 32, 0, 0xFF5D407C, 1.5)
    c.RoundRect(461, 29, 152, 25, 12, 0xFF432C5C)
    c.TextNoWrap("PLAYER CHOICE", 461, 29, 152, 25, 13, 0xFFEAD9FF, true)
    c.TextNoWrap("Choose your punishment", 36, 58, 1002, 62, 43, 0xFFFAF0FF, true)
    titles := [left, "Random", right]
    for i, rect in ChoiceCards()
        DrawChoiceCard(c, rect, titles[i], keys[i], i, hovered = i)
    c.TextNoWrap("Both play if time runs out", 45, 307, 760, 29, 19, 0xFFE1CEF6, false, 0)
    c.TextNoWrap(Format("{:.1f}s", Max(0, deadline - now) / 1000), 863, 301, 165, 36, 24, 0xFFF6E9FF, true, 2)
    c.RoundRect(45, 342, 984, 12, 6, 0xFF372448)
    if ratio > 0.004 {
        width := Max(12, 984 * ratio)
        ChoiceGradient(c, 45, 342, width, 12, 6, 0xFFEA9BEE, 0xFF955AE7, 0)
        c.Ellipse(45 + width - 9, 344, 7, 7, 0xFFF3DEFF)
    }
    credit := viewer = "" ? "LOCAL ROLL" : "Rolled by @" viewer
    c.TextNoWrap(credit, 48, 365, 978, 33, 17, 0xFFC9A6EA, true)
}

DrawChoiceCard(c, rect, title, key, index, hovered) {
    x := rect[1], y := rect[2], w := rect[3], h := rect[4]
    palette := index = 1 ? [0xFF582634, 0xFF27151F, 0xFFFF8C9F, 0xFF773A4C]
        : index = 3 ? [0xFF254866, 0xFF132237, 0xFF85CCFF, 0xFF365C87]
        : [0xFF573B75, 0xFF271B3E, 0xFFE1ADFF, 0xFF674987]
    c.RoundRect(x - 3, y + 4, w + 6, h + 2, 25, 0xFF100B18)
    ChoiceGradient(c, x, y, w, h, 23, palette[1], palette[2])
    c.RoundRect(x, y, w, h, 23, 0, hovered ? palette[3] : palette[4], hovered ? 3 : 1.5)
    c.RoundRect(x + 13, y + 12, 25, 5, 2.5, palette[3])
    c.RoundRect(x + w - 78, y + 12, 65, 26, 9, 0xFF160F25, palette[4])
    keySize := Min(15, 15 * 57 / Max(1, c.MeasureText(key, 15, true).W))
    c.TextNoWrap(key, x + w - 77, y + 12, 63, 26, keySize, 0xFFF9F0FF, true)
    if index = 2 {
        c.TextNoWrap(title, x + 5, y + 45, w - 10, 39, 25, 0xFFF7ECFF, true)
        return
    }
    c.TextNoWrap(index = 1 ? "LEFT" : "RIGHT", x + 22, y + 34, w - 45, 24, 15, palette[3], true, 0)
    font := Min(34, 34 * (w - 44) / Max(1, c.MeasureText(title, 34, true).W))
    if font >= 21
        c.TextNoWrap(title, x + 22, y + 65, w - 44, 63, font, 0xFFF9F1FF, true, 0)
    else
        c.Text(title, x + 22, y + 58, w - 44, 77, 23, 0xFFF9F1FF, true, 0)
}

ChoiceGradient(c, x, y, w, h, radius, from, to, direction := 1) {
    path := GlassRoundPath(x, y, w, h, radius)
    try GlassGradient(c, path, x, y, w, h, from, to, direction)
    finally DllCall("gdiplus\GdipDeletePath", "Ptr", path)
}
