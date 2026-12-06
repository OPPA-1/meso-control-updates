InitReplay() {
    global Replay, ConfigFile
    defaultPath := A_ScriptDir "\Replays"
    cacheRoot := EnvGet("LOCALAPPDATA") "\Meso Control\Replay Tools\ffmpeg-9.1"
    Replay := {
        Enabled: IniRead(ConfigFile, "Replay", "Enabled", 0) = 1,
        DesktopAudio: IniRead(ConfigFile, "Replay", "DesktopAudio", 1) = 1,
        MicAudio: IniRead(ConfigFile, "Replay", "MicAudio", 1) = 1,
        MicId: IniRead(ConfigFile, "Replay", "MicId", ""),
        Seconds: ReplayLength(IniRead(ConfigFile, "Replay", "Seconds", 60)),
        Quality: ReplayQualityNames()[ReplayQualityIndex(IniRead(ConfigFile, "Replay", "Quality", "Source"))],
        Bind: ReplayNormalizeBind(IniRead(ConfigFile, "Replay", "Bind", "")),
        Path: IniRead(ConfigFile, "Replay", "Path", defaultPath),
        Root: A_Temp "\MesoReplay-" ProcessExist() "-" NewId(),
        Tools: cacheRoot,
        Status: "", FolderError: false, Capture: 0, Installer: 0, Jobs: [], Retired: [], ReverseJobs: 0,
        NextStart: 0, InstallAfter: 0, LastWidth: A_ScreenWidth, LastHeight: A_ScreenHeight,
        Hook: 0, Controls: 0
    }
    if Replay.Enabled
        ReplayEnsureSaveFolder()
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
    try RecoverVisualCursor()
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
        if job.HasOwnProp("CursorOwner") && ProcessExist(job.Pid)
            try MaintainVisualCursor(job.CursorOwner)
        if !ProcessExist(job.Pid) {
            job.Result := ReplayWorkerStatus(job)
            if job.Kind = "export" {
                Replay.Status := job.Result = "saved" ? "Replay saved" : "Could not save replay"
                if job.Result = "saved"
                    ReplayToast("Replay saved")
            } else if job.Kind = "reverse" {
                try RestoreVisualCursor(job.CursorOwner)
                Replay.ReverseJobs := Max(0, Replay.ReverseJobs - 1)
                try FileDelete(job.CaptureFolder "\pause")
            }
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
    if !target
        return
    if WinGetMinMax("ahk_id " target) = -1
        return
    WinGetClientPos(&x, &y, &w, &h, "ahk_id " target)
    if w < 160 || h < 120
        return
    w := w - Mod(w, 2), h := h - Mod(h, 2)
    Replay.LastWidth := w, Replay.LastHeight := h
    retention := Replay.Enabled ? 124 : 19
    desktopAudio := Replay.Enabled && Replay.DesktopAudio
    micAudio := Replay.Enabled && Replay.MicAudio
    micId := micAudio ? Replay.MicId : ""
    key := target "|" x "|" y "|" w "|" h "|" retention "|" desktopAudio "|" micAudio "|" micId
    if IsObject(Replay.Capture) {
        if Replay.Capture.Key = key && ProcessExist(Replay.Capture.Pid) {
            ReplayRefreshBuffer(Replay.Capture)
            return
        }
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
    args .= desktopAudio ? " -DesktopAudio" : ""
    args .= micAudio ? " -MicAudio" (micId = "" ? "" : " -MicId " ReplayQuote(micId)) : ""
    Replay.Capture := ReplayRun("Capture", Replay.Root "\capture-" NewId(), args)
    Replay.Capture.Key := key, Replay.Capture.Target := target
    Replay.Capture.W := w, Replay.Capture.H := h
    Replay.Capture.Seconds := 0, Replay.Capture.Cutoff := -1, Replay.Capture.ReadAt := 0
    Replay.Status := ""
}

ReplayDesktopSource(x, y, w, h) {
    MonitorGet(MonitorGetPrimary(), &left, &top, &right, &bottom)
    primary := x >= left && y >= top && x + w <= right && y + h <= bottom
    ; DXGI enumerates the primary display as output zero. Use the client rectangle
    ; with the desktop capture fallback for other monitors or spanning windows.
    return {Index: primary ? 0 : -1, X: x, Y: y}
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

ReplayEnsureSaveFolder() {
    global Replay
    try {
        DirCreate(Replay.Path)
        Replay.FolderError := false
        return true
    } catch as err {
        if !Replay.FolderError
            LogEvent("Replay save folder: " err.Message)
        Replay.FolderError := true
        return false
    }
}

ReplayCompletedSeconds(capture, &last := 0) {
    last := -1
    if !IsObject(capture)
        return 0
    count := 0
    loop files capture.Folder "\part-*.ts", "F" {
        if !RegExMatch(A_LoopFileName, "^part-([0-9]{8})\.ts$", &part)
            continue
        count += 1
        last := Max(last, part[1] + 0)
    }
    return count
}

ReplayRefreshBuffer(capture, force := false) {
    now := NowMs()
    if force || now >= capture.ReadAt {
        capture.Seconds := ReplayCompletedSeconds(capture, &last)
        capture.Cutoff := last
        capture.ReadAt := now + 800
    }
    return capture.Seconds
}

ReplayCaptureMessage() {
    global Replay
    if !FileExist(Replay.Tools "\ffmpeg.exe")
        return Replay.Status != "" ? Replay.Status : "Preparing replay tools"
    capture := Replay.Capture
    if !IsObject(capture)
        return Replay.Status != "" ? Replay.Status : "Waiting for game focus"
    worker := ReplayWorkerStatus(capture)
    seconds := ReplayRefreshBuffer(capture)
    if worker = "unavailable" && !seconds
        return "Game capture unavailable · retrying"
    if worker = "paused"
        return seconds ? "Paused · " seconds " sec buffered" : "Waiting for game focus"
    if seconds < 2
        return "Buffering replay · " seconds " sec"
    return seconds < Replay.Seconds ? "Ready to save · " seconds " / " Replay.Seconds " sec" : "Ready"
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
    if !IsObject(capture) || capture.Target != target || !ProcessExist(capture.Pid) || ReplayRefreshBuffer(capture, true) < 2 {
        ReplayToast(ReplayCaptureMessage())
        return
    }
    seconds := Min(Replay.Seconds, capture.Seconds)
    last := capture.Cutoff
    for job in Replay.Jobs
        if job.Kind = "export" {
            ReplayToast("Replay is saving")
            return
        }
    if !ReplayEnsureSaveFolder() {
        ReplayToast("Replay folder unavailable")
        return
    }
    try {
        profile := ReplayVideoProfile(Replay.Quality, capture.W, capture.H)
        output := Replay.Path "\Meso replay " FormatTime(, "yyyy-MM-dd HH-mm-ss") "-" NewId() ".mp4"
        args := " -Source " ReplayQuote(capture.Folder) " -LastPart " last " -OutputFile " ReplayQuote(output)
            . " -Seconds " seconds " -Width " profile.W " -Height " profile.H " -Rate " profile.Megabits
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
    if !IsObject(capture) || capture.Target != item.Target || ReplayRefreshBuffer(capture, true) < seconds
        throw Error("Replay buffer is filling")
    last := capture.Cutoff
    folder := Replay.Root "\reverse-" NewId()
    DirCreate(folder)
    cursorOwner := {}
    try {
        audio := DecodeScareAudio(folder "\reverse-time.mp3", ReverseTimeAudioData())
        args := " -Source " ReplayQuote(capture.Folder) " -LastPart " last " -Seconds " seconds " -Target " item.Target
            . " -Width " capture.W " -Height " capture.H " -Audio " ReplayQuote(audio)
        FileAppend("", capture.Folder "\pause")
        try HideVisualCursor(cursorOwner, true)
        job := ReplayRun("Reverse", folder, args)
    } catch as err {
        try RestoreVisualCursor(cursorOwner)
        try FileDelete(capture.Folder "\pause")
        try DirDelete(folder, true)
        LogEvent("Back in Time: " err.Message)
        throw Error("Replay unavailable")
    }
    job.Kind := "reverse"
    job.CursorOwner := cursorOwner
    job.CaptureFolder := capture.Folder
    job.Seconds := seconds
    Replay.Jobs.Push(job)
    Replay.ReverseJobs += 1
    item.BackInTime := job
    item.End := now + 45000
    item.Note := "Preparing replay"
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
    if item.HasOwnProp("BackInTime") {
        try FileAppend("", item.BackInTime.Folder "\cancel")
        try RestoreVisualCursor(item.BackInTime.CursorOwner)
    }
}

StopReplay() {
    global Replay
    if !IsSet(Replay)
        return
    SetTimer(ReplayTick, 0)
    StopReplayKeyCapture()
    ReplayStopCapture()
    for job in Replay.Jobs {
        try FileAppend("", job.Folder "\cancel")
        if job.HasOwnProp("CursorOwner")
            try RestoreVisualCursor(job.CursorOwner)
    }
    if IsObject(Replay.Installer)
        try FileAppend("", Replay.Installer.Folder "\cancel")
}

BackInTimeReady(p, target := 0) {
    global Replay
    if !IsSet(Replay) || !IsObject(Replay.Capture) || Replay.ReverseJobs
        return false
    capture := Replay.Capture
    return (!target || capture.Target = target) && ReplayRefreshBuffer(capture) >= Round(FixedPunishmentValue(p))
}
