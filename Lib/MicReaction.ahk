InitMicReaction() {
    global ConfigFile, MicReaction
    threshold := IniRead(ConfigFile, "Replay", "VoiceThreshold", "-21")
    MicReaction := {
        Enabled: IniRead(ConfigFile, "Replay", "VoiceReaction", 1) = 1,
        Threshold: IsNumber(threshold) ? Max(-36, Min(-6, Round(threshold + 0))) : -21,
        Worker: 0, NextWorker: 0, Request: "", Level: 0,
        Target: 0, Voice: 0, NextSpeech: 0, Attack: 0, LastLoud: 0, Active: false,
        Shake: 0, NextShake: 0, Inhibit: 0
    }
    SetTimer(MicReactionTick, 90)
}

MicReactionTick(*) {
    global MicReaction, Replay, WheelControllerEnabled, AltTabActive
    r := MicReaction
    now := NowMs()
    try {
        target := r.Enabled && WheelControllerEnabled && !AltTabActive && !Replay.ReverseJobs ? ForegroundTarget() : 0
        if !IsObject(r.Worker) || !ProcessExist(r.Worker.Pid) {
            if IsObject(r.Worker) {
                ReplayLogFailure(r.Worker)
                try DirDelete(r.Worker.Folder, true)
                r.Worker := 0, r.Request := ""
            }
            if (target || IsObject(Replay.Controls)) && now >= r.NextWorker {
                r.NextWorker := now + 5000
                r.Worker := ReplayRun("Monitor", Replay.Root "\mic-" NewId())
            }
        }
        if IsObject(r.Worker) {
            request := target ? target "|" Replay.MicId : ""
            if request != r.Request {
                WriteAtomic(r.Worker.Folder "\microphone.request", request)
                r.Request := request
                StopMicReaction()
            }
        }
        if !target || !IsObject(r.Worker) {
            StopMicReaction()
            return
        }
        r.Target := target
        sample := ""
        try sample := FileRead(r.Worker.Folder "\microphone.level", "UTF-8")
        fields := StrSplit(Trim(sample), "|")
        valid := fields.Length = 2 && IsNumber(fields[1]) && IsNumber(fields[2])
            && now - (fields[1] + 0) <= 450 && (fields[1] + 0) <= now + 20
        r.Level := valid ? Max(0, fields[2] + 0) : 0
        UpdateMicReaction(r, target, now)
    } catch as err {
        StopMicReaction()
        r.Inhibit := now + 2500
        static nextLog := 0
        if now >= nextLog {
            nextLog := now + 5000
            LogEvent("Mic reaction: " err.Message)
        }
    }
}

UpdateMicReaction(r, target, now) {
    loud := 10 ** (r.Threshold / 20)
    quiet := loud * 0.52
    if now < r.Inhibit
        return
    if !r.Active {
        if r.Level < loud {
            r.Attack := 0
            return
        }
        if !r.Attack
            r.Attack := now
        if now - r.Attack < 180
            return
        r.Active := true
        r.LastLoud := now
    }
    if r.Level >= quiet
        r.LastLoud := now
    if now - r.LastLoud >= 650 {
        StopMicReaction()
        return
    }

    if IsObject(r.Shake) && !ProcessExist(r.Shake.Pid) {
        try FileDelete(r.Shake.File)
        r.Shake := 0
    }
    if !IsObject(r.Shake) && now >= r.NextShake {
        r.NextShake := now + 5000
        try r.Shake := StartMicShake(target)
        catch as err
            LogEvent("Mic screen shake: " err.Message)
    }
    if now >= r.NextSpeech {
        r.NextSpeech := now + 2200
        try {
            if !IsObject(r.Voice) {
                r.Voice := ComObject("SAPI.SpVoice")
                r.Voice.Volume := 86
                r.Voice.Rate := 1
                r.Voice.Speak("Yo Don't Get Mad Bro", 3)
            } else if r.Voice.WaitUntilDone(0)
                r.Voice.Speak("Yo Don't Get Mad Bro", 3)
        } catch as err {
            r.Voice := 0
            r.NextSpeech := now + 8000
            LogEvent("Voice reaction TTS: " err.Message)
        }
    }
}

StartMicShake(target) {
    global RuntimeDir
    stateFile := RuntimeDir "\mic-shake-" NewId() ".state"
    command := ReplayQuote(A_AhkPath) " " ReplayQuote(A_ScriptDir "\Meso_Visual_Effect.ahk") " shake " target
        . " 3600000 1 " ProcessExist() " " ReplayQuote(stateFile)
    Run(command, A_ScriptDir, "", &pid)
    return {File: stateFile, Pid: pid}
}

StopMicReaction(inhibit := false) {
    global MicReaction
    if !IsSet(MicReaction)
        return
    r := MicReaction
    if r.Active && IsObject(r.Voice)
        try r.Voice.Speak("", 3)
    if IsObject(r.Shake) {
        worker := r.Shake
        try WriteAtomic(worker.File ".cancel", "cancel")
        SetTimer(CleanMicShakeFile.Bind(worker), -1800)
        r.Shake := 0
        r.NextShake := NowMs() + 150
    }
    r.Level := 0, r.Active := false, r.Target := 0, r.Attack := 0, r.LastLoud := 0, r.NextSpeech := 0
    if inhibit
        r.Inhibit := NowMs() + 1500
}

CleanMicShakeFile(worker) {
    if !ProcessExist(worker.Pid) {
        try FileDelete(worker.File)
        try FileDelete(worker.File ".cancel")
    }
}

CloseMicReaction() {
    global MicReaction
    SetTimer(MicReactionTick, 0)
    StopMicReaction()
    if IsSet(MicReaction) && IsObject(MicReaction.Worker)
        try FileAppend("", MicReaction.Worker.Folder "\cancel")
}

ReplayMicrophones() {
    global MicReaction
    devices := [{Id: "", Name: "Windows default"}]
    if !IsSet(MicReaction) || !IsObject(MicReaction.Worker)
        return devices
    list := ""
    try list := FileRead(MicReaction.Worker.Folder "\microphones.txt", "UTF-8")
    for row in StrSplit(list, "`n", "`r") {
        fields := StrSplit(row, "`t")
        if fields.Length = 2 && fields[1] != "" && fields[2] != ""
            devices.Push({Id: fields[1], Name: fields[2]})
    }
    return devices
}
