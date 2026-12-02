BuildReplaySettings(gui) {
    global Replay
    gui.SetFont("s11 Bold cF1E7F8", "Segoe UI")
    gui.AddText("x40 y135 w680 h28", "REPLAY")
    gui.SetFont("s10 Norm cD6C9E7", "Segoe UI")
    enabled := gui.AddCheckbox("x40 y175 w365 h27", "Save replays")
    enabled.Value := Replay.Enabled
    gui.AddText("x40 y224 w140 h25", "Clip length")
    length := gui.AddSlider("x195 y215 w340 h34 Range1-4 TickInterval1 Page1 ToolTip", Replay.Seconds // 30)
    lengthText := gui.AddText("x554 y224 w218 h25")
    gui.AddText("x40 y272 w140 h25", "Quality")
    quality := gui.AddDropDownList("x195 y266 w170", ReplayQualityNames())
    quality.Choose(ReplayQualityIndex(Replay.Quality))
    estimate := gui.AddText("x385 y272 w385 h25")
    gui.AddText("x40 y319 w140 h25", "Save keybind")
    bind := gui.AddButton("x195 y311 w250 h32", ReplayBindName(Replay.Bind))
    gui.AddText("x40 y365 w140 h25", "Save folder")
    path := gui.AddEdit("x195 y357 w471 h32 ReadOnly Background241B30 cF7EEFF", Replay.Path)
    browse := gui.AddButton("x678 y357 w96 h32", "Browse")
    status := gui.AddText("x195 y411 w575 h28")
    Replay.Controls := {Enabled: enabled, Length: length, LengthText: lengthText, Quality: quality, Estimate: estimate, Bind: bind, Path: path, Browse: browse, Status: status}
    enabled.OnEvent("Click", ReplaySaveOptions)
    length.OnEvent("Change", ReplaySaveOptions)
    quality.OnEvent("Change", ReplaySaveOptions)
    browse.OnEvent("Click", ReplayPickFolder)
    bind.OnEvent("Click", BeginReplayKeyCapture)
    ReplayRefreshControls()
}

ReplaySaveOptions(*) {
    global Replay, ConfigFile
    c := Replay.Controls
    if !IsObject(c)
        return
    Replay.Enabled := c.Enabled.Value = 1
    Replay.Seconds := ReplayLength(c.Length.Value * 30)
    Replay.Quality := c.Quality.Text
    try {
        MesoIniWrite(Replay.Enabled ? 1 : 0, ConfigFile, "Replay", "Enabled")
        MesoIniWrite(Replay.Seconds, ConfigFile, "Replay", "Seconds")
        MesoIniWrite(Replay.Quality, ConfigFile, "Replay", "Quality")
    } catch as err {
        LogEvent("Replay settings: " err.Message)
        Replay.Status := "Could not save settings"
    }
    ReplayRefreshControls()
}

ReplayPickFolder(*) {
    global Replay, ConfigFile
    path := DirSelect(DirExist(Replay.Path) ? Replay.Path : A_ScriptDir, 3, "Choose replay folder")
    if path = ""
        return
    try {
        MesoIniWrite(path, ConfigFile, "Replay", "Path")
        Replay.Path := path
        Replay.Controls.Path.Value := path
    } catch as err {
        LogEvent("Replay folder: " err.Message)
        Replay.Status := "Could not save folder"
    }
}

ReplayRefreshControls() {
    global Replay
    if !IsObject(Replay.Controls)
        return
    c := Replay.Controls
    profile := ReplayVideoProfile(Replay.Quality, Replay.LastWidth, Replay.LastHeight)
    estimate := Round(profile.Megabits * Replay.Seconds / 8)
    SetText(c.LengthText, Replay.Seconds " sec")
    SetText(c.Estimate, "About " estimate " MB  ·  " profile.W " × " profile.H)
    status := Replay.Status
    if !Replay.Enabled
        status := "Off"
    else if status = "" {
        buffered := Min(Replay.Seconds, ReplayCompletedSeconds(Replay.Capture))
        status := IsObject(Replay.Capture) ? (buffered >= Replay.Seconds ? "Ready" : "Buffering " buffered " / " Replay.Seconds " sec")
            : "Waiting for game focus"
    }
    SetText(c.Status, status)
}

BeginReplayKeyCapture(*) {
    global Replay
    StopSharedKeyCapture()
    StopEditorKeyCapture()
    StopReplayKeyCapture()
    hook := InputHook("L0 T8 I1")
    hook.KeyOpt("{All}", "NS")
    hook.OnKeyDown := ReplayKeyCaptured
    hook.OnEnd := ReplayKeyCaptureEnded
    Replay.Hook := hook
    Replay.Controls.Bind.Text := "Waiting for input"
    hook.Start()
}

ReplayKeyCaptured(hook, vk, sc) {
    global Replay, SettingsGui, ConfigFile
    if Replay.Hook != hook
        return
    if !GuiHwndSafe(SettingsGui) || !WinActive("ahk_id " SettingsGui.Hwnd) || vk = 0x1B {
        StopReplayKeyCapture()
        return
    }
    if vk = 0x10 || vk = 0x11 || vk = 0x12 || vk = 0x5B || vk = 0x5C || (vk >= 0xA0 && vk <= 0xA5)
        return
    mods := (GetKeyState("Ctrl", "P") ? "^" : "") (GetKeyState("Shift", "P") ? "+" : "")
        . (GetKeyState("Alt", "P") ? "!" : "") (GetKeyState("LWin", "P") || GetKeyState("RWin", "P") ? "#" : "")
    key := vk >= 0x41 && vk <= 0x5A || vk >= 0x30 && vk <= 0x39 ? StrLower(Chr(vk)) : Format("vk{:02X}sc{:03X}", vk, sc)
    bind := mods key
    if bind != Replay.Bind {
        previous := Replay.Bind
        try {
            ReplayRegisterBind(bind, "On")
            MesoIniWrite(bind, ConfigFile, "Replay", "Bind")
            Replay.Bind := bind
            ReplayRegisterBind(previous, "Off")
        } catch as err {
            try ReplayRegisterBind(bind, "Off")
            LogEvent("Replay keybind: " err.Message)
            Replay.Status := "Keybind unavailable"
        }
    }
    StopReplayKeyCapture()
}

ReplayKeyCaptureEnded(hook) {
    global Replay
    if Replay.Hook = hook
        StopReplayKeyCapture()
}

StopReplayKeyCapture() {
    global Replay
    if !IsSet(Replay) || !IsObject(Replay.Hook)
        return
    hook := Replay.Hook, Replay.Hook := 0
    hook.Stop()
    try Replay.Controls.Bind.Text := ReplayBindName(Replay.Bind)
}

CloseReplaySettings() {
    global Replay
    StopReplayKeyCapture()
    if IsSet(Replay)
        Replay.Controls := 0
}
