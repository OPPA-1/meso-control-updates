LoadChoiceSettings(rounds) {
    global ConfigFile
    duration := IniRead(ConfigFile, "Rounds", "ChoiceSeconds", "3")
    if IsNumber(duration)
        rounds.ChoiceSeconds := Max(1, Min(30, Float(duration)))
    rounds.ChoiceMouse := IniRead(ConfigFile, "Rounds", "ChoiceMouse", "1") = "1"
    rounds.ChoiceLock := IniRead(ConfigFile, "Rounds", "ChoiceLock", "1") = "1"
    keys := ChoiceKeys(StrSplit(IniRead(ConfigFile, "Rounds", "ChoiceKeys", "J|L|K"), "|"))
    if keys.Length
        rounds.ChoiceKeys := keys
}

ChoiceKeys(values) {
    result := [], used := Map()
    if values.Length != 3
        return result
    for value in values {
        key := GetKeyName(Trim(value))
        if !RegExMatch(key, "i)^(?:[a-z0-9]|F(?:[1-9]|1[0-9]|2[0-4])|(?:Left|Right|Up|Down)|Numpad[0-9]|Space|Tab|Enter)$")
            return []
        vk := GetKeyVK(key)
        if !vk || used.Has(vk)
            return []
        used[vk] := true
        result.Push(key)
    }
    return result
}

OpenChoiceSettings(owner, *) {
    global Rounds, ChoiceSettingsWindow
    if IsSet(ChoiceSettingsWindow) && GuiHwndSafe(ChoiceSettingsWindow) {
        ChoiceSettingsWindow.Show()
        return
    }
    panel := Gui("+Owner" owner.Hwnd " -MaximizeBox -MinimizeBox", "Meso Control | Player choice")
    ChoiceSettingsWindow := panel
    panel.BackColor := "15101D"
    panel.SetFont("s11 Bold cF4EDF9", "Segoe UI")
    panel.AddText("x24 y20 w320 h26", "PLAYER CHOICE")
    panel.SetFont("s10 Norm cD6C9E7")
    panel.AddText("x24 y62 w168 h26", "Time to choose (sec)")
    duration := panel.AddEdit("x204 y57 w146 h29 Background241B30 cFFFFFF", Rounds.ChoiceSeconds)
    edits := []
    for i, label in ["Left", "Random", "Right"] {
        x := 24 + (i - 1) * 112
        panel.AddText("x" x " y104 w100 h23", label)
        edits.Push(panel.AddEdit("x" x " y128 w102 h29 Background241B30 cFFFFFF", Rounds.ChoiceKeys[i]))
    }
    mouse := panel.AddCheckbox("x24 y175 w326 h26", "Allow mouse selection")
    mouse.Value := Rounds.ChoiceMouse
    lock := panel.AddCheckbox("x24 y208 w326 h26", "Block gameplay keyboard")
    lock.Value := Rounds.ChoiceLock
    notice := panel.AddText("x24 y242 w334 h29 cD3B7F3")
    panel.AddButton("x224 y278 w126 h32 Default", "Save").OnEvent("Click", SaveChoiceSettings.Bind(duration, edits, mouse, lock, notice))
    panel.OnEvent("Close", CloseChoiceSettings)
    panel.OnEvent("Escape", CloseChoiceSettings)
    ApplyGuiIcon(panel)
    panel.Show("w374 h329")
}

SaveChoiceSettings(duration, edits, mouse, lock, notice, *) {
    global ConfigFile, Rounds
    seconds := Trim(duration.Value)
    keys := ChoiceKeys([edits[1].Value, edits[2].Value, edits[3].Value])
    if !IsNumber(seconds) || seconds < 1 || seconds > 30 || !keys.Length {
        SetText(notice, "Use 1–30 seconds and three distinct keys.")
        return
    }
    try {
        staged := StageIniFile(ConfigFile)
        try {
            IniWrite(seconds, staged, "Rounds", "ChoiceSeconds")
            IniWrite(mouse.Value, staged, "Rounds", "ChoiceMouse")
            IniWrite(lock.Value, staged, "Rounds", "ChoiceLock")
            IniWrite(keys[1] "|" keys[2] "|" keys[3], staged, "Rounds", "ChoiceKeys")
            CommitIniFile(staged, ConfigFile)
        } finally {
            if FileExist(staged)
                try FileDelete(staged)
        }
    } catch as err {
        SetText(notice, "Could not save choice settings.")
        LogEvent("Choice settings: " err.Message)
        return
    }
    Rounds.ChoiceSeconds := Float(seconds)
    Rounds.ChoiceMouse := mouse.Value = 1
    Rounds.ChoiceLock := lock.Value = 1
    Rounds.ChoiceKeys := keys
    CloseChoiceSettings()
}

CloseChoiceSettings(*) {
    global ChoiceSettingsWindow
    if IsSet(ChoiceSettingsWindow) && GuiHwndSafe(ChoiceSettingsWindow)
        ChoiceSettingsWindow.Destroy()
    ChoiceSettingsWindow := 0
}

ChoiceSecondPool(pool, first) {
    compatible := [], different := []
    for p in pool {
        if p.Name = first.Name
            continue
        different.Push(p)
        if CompatibleWheelPick(p, [first])
            compatible.Push(p)
    }
    return compatible.Length ? compatible : different.Length ? different : pool
}

ResolveChoice(selection, randomSide := 0) {
    switch selection {
        case 1: return [1]
        case 2: return [randomSide ? randomSide : (Random(0, 1) ? 3 : 1)]
        case 3: return [3]
        default: return [1, 3]
    }
}

BeginWheelChoice(job, now) {
    global AppGui, Rounds
    target := job.Preview ? WinExist("A") : ForegroundTarget()
    if !target && GuiHwndSafe(AppGui)
        target := AppGui.Hwnd
    job.Choice := WheelChoice(job, Rounds, target, now)
    job.Phase := "choice"
    try job.Choice.Open()
    catch as err {
        job.Choice.Close()
        LogEvent("Player choice overlay: " err.Message)
    }
    PublishState(true)
}

AdvanceWheelChoice(job, now) {
    choice := job.Choice
    if !choice.Decided {
        if !choice.Selection && now < choice.Deadline {
            choice.Refresh(now)
            return
        }
        choice.Outcomes := ResolveChoice(choice.Selection)
        choice.Decided := true
        choice.Close()
        PublishState(true)
    }
    if !SonionGlitchRoom(choice.Outcomes.Length)
        return
    job.Phase := "result"
    job.VisualUntil := now + 3000
    right := job.P
    if choice.Outcomes.Length = 1 && choice.Outcomes[1] = 1
        job.P := job.FirstResult, job.Pool := job.FirstPool, job.Index := job.FirstIndex, job.Angle := job.FirstAngle, job.Start := job.FirstStart
    for index in choice.Outcomes
        StartEffect(index = 1 ? job.FirstResult : right, job.Preview, now, job.Id)
    LogEvent("Player choice | viewer=" job.Viewer " | " (choice.Outcomes.Length = 2 ? "both" : job.P.Name))
    PublishState(true)
}

CancelWheelChoice() {
    global Queue
    if IsSet(Queue) && IsObject(Queue.Active) && Queue.Active.Phase = "choice" {
        Queue.Active.Choice.Close()
        Queue.Finish()
    }
}

class WheelChoice {
    __New(job, rounds, target, now) {
        this.Start := now
        this.Deadline := now + Round(rounds.ChoiceSeconds * 1000)
        this.Keys := rounds.ChoiceKeys.Clone()
        this.Mouse := rounds.ChoiceMouse
        this.Target := target
        this.Block := rounds.ChoiceLock && !job.Preview && target && target = ForegroundTarget()
        this.Left := job.FirstResult.Name
        this.Right := job.P.Name
        this.Viewer := job.Viewer
        this.Selection := 0
        this.Decided := false
        this.Panel := 0, this.Canvas := 0, this.Token := 0
        this.KeyProc := 0, this.KeyHook := 0, this.MouseProc := 0, this.MouseHook := 0
        this.NextFrame := 0, this.Active := false, this.Displayed := false
        this.Mods := Map()
        for vk in [0xA2, 0xA3, 0xA4, 0xA5]
            this.Mods[vk] := DllCall("user32\GetAsyncKeyState", "Int", vk, "Short") < 0
        this.KeySlots := Map()
        for i, key in this.Keys
            this.KeySlots[GetKeyVK(key)] := i
    }

    Open() {
        MonitorGet(MonitorGetPrimary(), &left, &top, &right, &bottom)
        if this.Target {
            WinGetPos(&x, &y, &w, &h, "ahk_id " this.Target)
            Loop MonitorGetCount() {
                MonitorGet(A_Index, &l, &t, &r, &b)
                if x + w / 2 >= l && x + w / 2 < r && y + h / 2 >= t && y + h / 2 < b {
                    left := l, top := t, right := r, bottom := b
                    break
                }
            }
        }
        this.Scale := Min(1, (right - left - 36) / 1074, (bottom - top - 36) / 428)
        this.W := Round(1074 * this.Scale), this.H := Round(428 * this.Scale)
        this.X := left + (right - left - this.W) // 2, this.Y := top + (bottom - top - this.H) // 2
        this.Token := GdipStart()
        this.Canvas := Surface(this.W, this.H)
        this.Panel := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08080020 -DPIScale", "Meso Player Choice")
        module := DllCall("kernel32\GetModuleHandleW", "Ptr", 0, "Ptr")
        this.KeyProc := CallbackCreate(ObjBindMethod(this, "Key"), "", 3)
        this.KeyHook := DllCall("user32\SetWindowsHookExW", "Int", 13, "Ptr", this.KeyProc, "Ptr", module, "UInt", 0, "Ptr")
        if !this.KeyHook
            throw Error("Choice keyboard hook could not start")
        if this.Mouse {
            this.MouseProc := CallbackCreate(ObjBindMethod(this, "Click"), "", 3)
            this.MouseHook := DllCall("user32\SetWindowsHookExW", "Int", 14, "Ptr", this.MouseProc, "Ptr", module, "UInt", 0, "Ptr")
            if !this.MouseHook
                LogEvent("Choice mouse hook could not start")
        }
        if this.Block
            ClearHeldGameBindings()
        this.Active := true
        this.Refresh(NowMs())
    }

    Focused() {
        return this.Active && this.Target && DllCall("user32\GetForegroundWindow", "Ptr") = this.Target
    }

    Key(code, message, data) {
        if code >= 0 && this.Focused() {
            flags := NumGet(data, 8, "UInt")
            if !(flags & 0x10) {
                vk := NumGet(data, 0, "UInt"), up := flags & 0x80
                if this.Mods.Has(vk)
                    this.Mods[vk] := !up
                if !up && vk = 0x7B && (this.Mods[0xA2] || this.Mods[0xA3]) && (this.Mods[0xA4] || this.Mods[0xA5]) {
                    SetTimer(EmergencyStop, -1)
                    return 1
                }
                if this.KeySlots.Has(vk) {
                    if !up && !this.Mods[0xA2] && !this.Mods[0xA3] && !this.Mods[0xA4] && !this.Mods[0xA5]
                        this.Select(this.KeySlots[vk], NowMs())
                    if !up
                        return 1
                }
                if this.Block && !up
                    return 1
            }
        }
        return ChoiceNextHook(code, message, data)
    }

    Click(code, message, data) {
        if code >= 0 && message = 0x201 && this.Focused() && !(NumGet(data, 12, "UInt") & 1) {
            index := this.Hit(NumGet(data, 0, "Int"), NumGet(data, 4, "Int"))
            if index && this.Select(index, NowMs())
                return 1
        }
        return ChoiceNextHook(code, message, data)
    }

    Select(index, now) {
        if this.Selection || now >= this.Deadline
            return false
        this.Selection := index
        return true
    }

    Hit(x, y) {
        return ChoiceHit((x - this.X) / this.Scale, (y - this.Y) / this.Scale)
    }

    Refresh(now) {
        if !this.Active || now < this.NextFrame
            return
        this.NextFrame := now + 33
        if !this.Focused() {
            if this.Displayed {
                this.Panel.Hide()
                this.Displayed := false
            }
            CloseInteractionPointer(this)
            return
        }
        hover := 0
        if this.Mouse && this.MouseHook {
            point := Buffer(8, 0)
            if DllCall("user32\GetCursorPos", "Ptr", point, "Int")
                hover := this.Hit(NumGet(point, 0, "Int"), NumGet(point, 4, "Int"))
        }
        c := this.Canvas
        c.Clear(0xFF00FF00)
        saved := c.Push()
        try {
            DllCall("gdiplus\GdipScaleWorldTransform", "Ptr", c.G, "Float", this.Scale, "Float", this.Scale, "Int", 0)
            DrawChoice(c, this.Left, this.Right, this.Viewer, this.Keys, this.Start, this.Deadline, now, hover)
        } finally c.Pop(saved)
        c.Flush()
        destination := Buffer(8, 0), size := Buffer(8, 0), source := Buffer(8, 0)
        NumPut("Int", this.X, "Int", this.Y, destination)
        NumPut("Int", this.W, "Int", this.H, size)
        if !DllCall("user32\UpdateLayeredWindow", "Ptr", this.Panel.Hwnd, "Ptr", 0, "Ptr", destination, "Ptr", size,
            "Ptr", c.DC, "Ptr", source, "UInt", 0x0000FF00, "Ptr", 0, "UInt", 1, "Int")
            throw Error("Choice overlay could not be painted (" A_LastError ")")
        if !this.Displayed {
            this.Panel.Show("NA x" this.X " y" this.Y " w" this.W " h" this.H)
            this.Displayed := true
        }
        if this.Mouse && this.MouseHook
            UpdateInteractionPointer(this)
    }

    Close() {
        this.Active := false
        if this.KeyHook
            DllCall("user32\UnhookWindowsHookEx", "Ptr", this.KeyHook)
        if this.MouseHook
            DllCall("user32\UnhookWindowsHookEx", "Ptr", this.MouseHook)
        if this.KeyProc
            CallbackFree(this.KeyProc)
        if this.MouseProc
            CallbackFree(this.MouseProc)
        this.KeyHook := 0, this.MouseHook := 0, this.KeyProc := 0, this.MouseProc := 0
        try CloseInteractionPointer(this)
        if GuiHwndSafe(this.Panel)
            this.Panel.Destroy()
        this.Panel := 0
        if IsObject(this.Canvas)
            this.Canvas.Dispose()
        this.Canvas := 0
        token := this.Token
        GdipStop(&token)
        this.Token := 0
    }
}

ChoiceNextHook(code, message, data) {
    return DllCall("user32\CallNextHookEx", "Ptr", 0, "Int", code, "UPtr", message, "Ptr", data, "Ptr")
}
