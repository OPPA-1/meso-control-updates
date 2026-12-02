InitReplay() {
    global Replay, ConfigFile
    defaultPath := A_ScriptDir "\Replays"
    cacheRoot := EnvGet("LOCALAPPDATA") "\Meso Control\Replay Tools\ffmpeg-9.1"
    Replay := {
        Enabled: IniRead(ConfigFile, "Replay", "Enabled", 0) = 1,
        Seconds: ReplayLength(IniRead(ConfigFile, "Replay", "Seconds", 60)),
        Quality: ReplayQualityNames()[ReplayQualityIndex(IniRead(ConfigFile, "Replay", "Quality", "Source"))],
        Bind: ReplayNormalizeBind(IniRead(ConfigFile, "Replay", "Bind", "^o")),
        Path: IniRead(ConfigFile, "Replay", "Path", defaultPath),
        Root: A_Temp "\MesoReplay-" ProcessExist() "-" NewId(),
        Tools: cacheRoot,
        Status: "", Capture: 0, Installer: 0, Jobs: [], Retired: [], ReverseJobs: 0,
        NextStart: 0, InstallAfter: 0, LastWidth: A_ScreenWidth, LastHeight: A_ScreenHeight,
        Hook: 0, Controls: 0
    }
    try ReplayRegisterBind(Replay.Bind, "On")
    SetTimer(ReplayTick, 180)
}

ReplayRegisterBind(bind, state) {
    if bind = ""
        return
    HotIf(ReplayHotkeyAllowed)
    try Hotkey("$" bind, SaveReplay, state)
    finally HotIf()
}

ReplayHotkeyAllowed(*) {
    global Replay
    return IsSet(Replay) && Replay.Enabled && ForegroundTarget()
}

ReplayWanted() {
    global Replay, Punishments
    if Replay.Enabled
        return true
    for punishment in Punishments
        if punishment.Enabled && punishment.Action = "Back in Time"
            return true
    return false
}

ReplayQuote(value) {
    return '"' value '"'
}

ReplayRun(mode, folder, args := "") {
    global Replay
    DirCreate(folder)
    exe := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
    script := A_ScriptDir "\Lib\ReplayWorker.ps1"
    command := ReplayQuote(exe) " -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Sta -File "
        . ReplayQuote(script) " -Mode " mode " -Folder " ReplayQuote(folder)
        . " -Tools " ReplayQuote(Replay.Tools) " -OwnerPid " ProcessExist() " " args
    pid := 0
    Run(command, folder, "Hide", &pid)
    return {Folder: folder, Pid: pid}
}

ReplayTick(*) {
    global Replay
    try ReplayService(NowMs())
    catch as err {
        if Replay.Status != "Replay unavailable"
            LogEvent("Replay service: " err.Message)
        Replay.Status := "Replay unavailable"
        Replay.NextStart := NowMs() + 5000
    }
    try ReplayRefreshControls()
}

ReplayService(now) {
    global Replay
    i := Replay.Jobs.Length
    while i >= 1 {
        job := Replay.Jobs[i]
        if !ProcessExist(job.Pid) {
            job.Result := ReplayWorkerStatus(job)
            if job.Kind = "export" {
                Replay.Status := job.Result = "saved" ? "Replay saved" : "Could not save replay"
                if job.Result = "saved"
                    ReplayToast("Replay saved")
            } else if job.Kind = "reverse"
                Replay.ReverseJobs := Max(0, Replay.ReverseJobs - 1)
            ReplayLogFailure(job)
            try DirDelete(job.Folder, true)
            Replay.Jobs.RemoveAt(i)
        }
        i -= 1
    }
    i := Replay.Retired.Length
    while i >= 1 {
        retired := Replay.Retired[i]
        if !ProcessExist(retired.Pid) && !Replay.Jobs.Length {
            try DirDelete(retired.Folder, true)
            Replay.Retired.RemoveAt(i)
        }
        i -= 1
    }
    if IsObject(Replay.Installer) && !ProcessExist(Replay.Installer.Pid) {
        ReplayLogFailure(Replay.Installer)
        Replay.InstallAfter := now + 30000
        try DirDelete(Replay.Installer.Folder, true)
        Replay.Installer := 0
    }
    if !ReplayWanted() {
        ReplayStopCapture()
        return
    }
    if !FileExist(Replay.Tools "\ffmpeg.exe") {
        if !IsObject(Replay.Installer) && now >= Replay.InstallAfter {
            Replay.Installer := ReplayRun("Install", Replay.Root "\install")
        }
        Replay.Status := IsObject(Replay.Installer) ? "Preparing replay tools" : "Replay setup will retry"
        return
    }
    target := ForegroundTarget()
    if Replay.ReverseJobs
        return
    if !target {
        ReplayStopCapture()
        return
    }
    if WinGetMinMax("ahk_id " target) = -1
        return
    WinGetClientPos(&x, &y, &w, &h, "ahk_id " target)
    if w < 160 || h < 120
        return
    w := w - Mod(w, 2), h := h - Mod(h, 2)
    Replay.LastWidth := w, Replay.LastHeight := h
    retention := Replay.Enabled ? 124 : 19
    key := target "|" x "|" y "|" w "|" h "|" retention
    if IsObject(Replay.Capture) {
        if Replay.Capture.Key = key && ProcessExist(Replay.Capture.Pid)
            return
        if Replay.Capture.Key = key {
            ReplayLogFailure(Replay.Capture)
            Replay.Status := "Game capture unavailable"
            Replay.NextStart := now + 5000
        }
        ReplayStopCapture()
    }
    if now < Replay.NextStart
        return
    if Replay.Retired.Length && ProcessExist(Replay.Retired[-1].Pid)
        return
    bounds := ReplayDesktopSource(x, y, w, h)
    args := " -Target " target " -Width " w " -Height " h " -OutputIndex " bounds.Index
        . " -CaptureX " bounds.X " -CaptureY " bounds.Y " -Retention " retention
    Replay.Capture := ReplayRun("Capture", Replay.Root "\capture-" NewId(), args)
    Replay.Capture.Key := key, Replay.Capture.Target := target
    Replay.Capture.W := w, Replay.Capture.H := h
    Replay.Status := ""
}

ReplayDesktopSource(x, y, w, h) {
    factory := 0, adapter := 0, output := 0
    fallback := {Index: -1, X: 0, Y: 0}
    try {
        iid := Buffer(16, 0)
        DllCall("ole32\CLSIDFromString", "WStr", "{770AAE78-F26F-4DBA-A829-253C83D1B387}", "Ptr", iid, "Int")
        if DllCall("dxgi\CreateDXGIFactory1", "Ptr", iid, "Ptr*", &factory, "Int") < 0
            return fallback
        if ComCall(12, factory, "UInt", 0, "Ptr*", &adapter, "Int") < 0
            return fallback
        loop 16 {
            index := A_Index - 1
            if ComCall(7, adapter, "UInt", index, "Ptr*", &output, "Int") < 0
                break
            desc := Buffer(96, 0)
            result := ComCall(7, output, "Ptr", desc, "Int")
            ObjRelease(output), output := 0
            if result < 0 || !NumGet(desc, 80, "Int")
                continue
            left := NumGet(desc, 64, "Int"), top := NumGet(desc, 68, "Int")
            if x >= left && y >= top && x + w <= NumGet(desc, 72, "Int") && y + h <= NumGet(desc, 76, "Int")
                return {Index: index, X: x - left, Y: y - top}
        }
    } catch {
        return fallback
    } finally {
        for ptr in [output, adapter, factory]
            if ptr
                ObjRelease(ptr)
    }
    return fallback
}

ReplayStopCapture() {
    global Replay
    if !IsObject(Replay.Capture)
        return
    capture := Replay.Capture
    Replay.Capture := 0
    try FileAppend("", capture.Folder "\cancel")
    Replay.Retired.Push(capture)
}

ReplayLogFailure(job) {
    try {
        if FileExist(job.Folder "\error.log")
            LogEvent("Replay worker: " SubStr(Trim(FileRead(job.Folder "\error.log", "UTF-8")), 1, 650))
    }
}

ReplayWorkerStatus(job) {
    if job.HasOwnProp("Result")
        return job.Result
    try return Trim(FileRead(job.Folder "\status", "UTF-8"), " `r`n")
    return ""
}

ReplayCompletedSeconds(capture, &last := 0) {
    last := -1
    if !IsObject(capture)
        return 0
    count := 0
    loop files capture.Folder "\part-*.ts", "F" {
        count += 1
        last := Max(last, Integer(SubStr(A_LoopFileName, 6, 8)))
    }
    ; The highest-numbered segment is still open. Freeze the cutoff before starting the worker.
    last -= 1
    return Max(0, count - 1)
}

ReplayToast(text) {
    ToolTip(text)
    SetTimer(() => ToolTip(), -1600)
}

SaveReplay(*) {
    global Replay
    target := ForegroundTarget()
    if !Replay.Enabled || !target
        return
    capture := Replay.Capture
    if !IsObject(capture) || !ProcessExist(capture.Pid) || capture.Target != target || ReplayCompletedSeconds(capture, &last) < Replay.Seconds {
        ReplayToast("Replay buffer is filling")
        return
    }
    for job in Replay.Jobs
        if job.Kind = "export" {
            ReplayToast("Replay is saving")
            return
        }
    try {
        DirCreate(Replay.Path)
        profile := ReplayVideoProfile(Replay.Quality, capture.W, capture.H)
        output := Replay.Path "\Meso replay " FormatTime(, "yyyy-MM-dd HH-mm-ss") "-" NewId() ".mp4"
        args := " -Source " ReplayQuote(capture.Folder) " -LastPart " last " -OutputFile " ReplayQuote(output)
            . " -Seconds " Replay.Seconds " -Width " profile.W " -Height " profile.H " -Rate " profile.Megabits
            . " -Target " target " -SourceQuality " (Replay.Quality = "Source" ? 1 : 0)
        job := ReplayRun("Export", Replay.Root "\export-" NewId(), args)
        job.Kind := "export"
        Replay.Jobs.Push(job)
        Replay.Status := "Saving replay"
    } catch as err {
        LogEvent("Replay save: " err.Message)
        ReplayToast("Could not save replay")
    }
}

StartBackInTime(item, now) {
    global Replay
    seconds := Round(FixedPunishmentValue(item.P))
    capture := Replay.Capture
    if !IsObject(capture) || !ProcessExist(capture.Pid) || capture.Target != item.Target || ReplayCompletedSeconds(capture, &last) < seconds
        throw Error("Replay buffer is filling")
    folder := Replay.Root "\reverse-" NewId()
    DirCreate(folder)
    try {
        audio := DecodeScareAudio(folder "\reverse-time.mp3", ReverseTimeAudioData())
        args := " -Source " ReplayQuote(capture.Folder) " -LastPart " last " -Seconds " seconds " -Target " item.Target
            . " -Width " capture.W " -Height " capture.H " -Audio " ReplayQuote(audio)
        job := ReplayRun("Reverse", folder, args)
    } catch as err {
        try DirDelete(folder, true)
        LogEvent("Back in Time: " err.Message)
        throw Error("Replay unavailable")
    }
    job.Kind := "reverse"
    job.Seconds := seconds
    Replay.Jobs.Push(job)
    Replay.ReverseJobs += 1
    item.BackInTime := job
    item.End := now + 45000
    item.Note := "Preparing replay"
    ReplayStopCapture()
}

CheckBackInTime(item, now) {
    if !item.HasOwnProp("BackInTime")
        return
    job := item.BackInTime
    status := ReplayWorkerStatus(job)
    if status = "playing" && item.Note != "Rewinding" {
        item.Note := "Rewinding"
        item.End := now + (job.Seconds + 3) * 1000
    } else if !ProcessExist(job.Pid) || status = "unavailable" || status = "finished" {
        FinishEffect(status = "unavailable" || status = "" && item.Note = "Preparing replay" ? "Replay unavailable" : "Finished")
        return true
    }
}

StopBackInTime(item) {
    if item.HasOwnProp("BackInTime")
        try FileAppend("", item.BackInTime.Folder "\cancel")
}

StopReplay() {
    global Replay
    if !IsSet(Replay)
        return
    SetTimer(ReplayTick, 0)
    StopReplayKeyCapture()
    ReplayStopCapture()
    for job in Replay.Jobs
        try FileAppend("", job.Folder "\cancel")
    if IsObject(Replay.Installer)
        try FileAppend("", Replay.Installer.Folder "\cancel")
}

BackInTimeReady(p) {
    global Replay
    return IsSet(Replay) && ReplayCompletedSeconds(Replay.Capture) >= Round(FixedPunishmentValue(p))
}
