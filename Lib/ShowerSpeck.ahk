ShowerChatPhrase() {
    return "What is a shower?"
}

ShowShowerSpeck(target, now) {
    global ShowerSpeck
    StopShowerSpeck()
    if !WinActive("ahk_id " target)
        return
    panel := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale", "Meso shower speck")
    panel.BackColor := "0A090B"
    ShowerSpeck := {
        Window: panel, Target: target, End: now + 30000,
        X: Random(0.39, 0.61), Y: Random(0.39, 0.61), Scale: Random(0.91, 1.08),
        Bounds: "", Visible: false
    }
    try {
        if !DllCall("user32\SetLayeredWindowAttributes", "Ptr", panel.Hwnd, "UInt", 0, "UChar", 230, "UInt", 2)
            throw Error("Speck transparency unavailable")
        ShowerSpeckTick()
        SetTimer(ShowerSpeckTick, 125)
    } catch as err {
        StopShowerSpeck()
        LogEvent("Shower speck: " err.Message)
    }
}

ShowerSpeckTick(*) {
    global ShowerSpeck
    if !IsSet(ShowerSpeck) || !IsObject(ShowerSpeck)
        return
    speck := ShowerSpeck
    if NowMs() >= speck.End || !WinExist("ahk_id " speck.Target) {
        StopShowerSpeck()
        return
    }
    if !WinActive("ahk_id " speck.Target) {
        if speck.Visible {
            speck.Window.Hide()
            speck.Visible := false
        }
        return
    }
    try {
        WinGetClientPos(&x, &y, &w, &h, "ahk_id " speck.Target)
        size := Max(5, Min(10, Round(h / 155 * speck.Scale)))
        left := Round(x + w * speck.X), top := Round(y + h * speck.Y)
        bounds := left "|" top "|" size
        if bounds != speck.Bounds {
            region := DllCall("gdi32\CreateEllipticRgn", "Int", 0, "Int", 0, "Int", size, "Int", size - 1, "Ptr")
            if region && !DllCall("user32\SetWindowRgn", "Ptr", speck.Window.Hwnd, "Ptr", region, "Int", true)
                DllCall("gdi32\DeleteObject", "Ptr", region)
            speck.Window.Show("NA x" left " y" top " w" size " h" size)
            speck.Bounds := bounds
            speck.Visible := true
        } else if !speck.Visible {
            speck.Window.Show("NA")
            speck.Visible := true
        }
    } catch as err {
        StopShowerSpeck()
        LogEvent("Shower speck: " err.Message)
    }
}

StopShowerSpeck() {
    global ShowerSpeck
    if !IsSet(ShowerSpeck) || !IsObject(ShowerSpeck)
        return
    SetTimer(ShowerSpeckTick, 0)
    panel := ShowerSpeck.Window
    ShowerSpeck := 0
    try panel.Destroy()
}
