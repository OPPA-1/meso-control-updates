#Requires AutoHotkey v2.0 64-bit
#SingleInstance Off
#Warn All, Off
#Include Lib\Core.ahk
#Include Lib\PunishmentOptions.ahk
#Include Lib\ReplayModel.ahk
#Include Lib\Replay.ahk
#Include Lib\ReplaySettings.ahk
#Include Lib\MicReaction.ahk
#Include Lib\ScareAssets.ahk
#Include Lib\ReverseTimeAudio.ahk
#Include Lib\VisualCursor.ahk
OnError((err, mode) => (FileAppend(err.Message " (" err.File ":" err.Line ")" Chr(10), "*"), ExitApp(1)))

folder := A_Args[1], tools := A_Args[2]
DirCreate(folder)
ConfigFile := folder "\settings.ini"
RuntimeDir := folder
Punishments := []
IniWrite(1, ConfigFile, "Replay", "Enabled")
IniWrite(1, ConfigFile, "Replay", "DesktopAudio")
IniWrite(1, ConfigFile, "Replay", "MicAudio")
InitReplay()
if Replay.Bind != ""
    throw Error("A fresh profile unexpectedly registered a replay hotkey")
Replay.Tools := tools
Replay.Root := folder
if !DirExist(A_ScriptDir "\Replays")
    throw Error("The default Replays folder was not created when enabled")

game := Gui("-Caption -DPIScale", "Replay capture fixture")
game.BackColor := "17D468"
game.Show("x80 y80 w640 h480")
gameTitle := "ahk_id " game.Hwnd
WinActivate(gameTitle)
WinWaitActive(gameTitle, , 2)
p := {Action: "Back in Time", Value: 5}

try {
    WaitFor616(() => BackInTimeReady(p, game.Hwnd), 20000, "Windows capture did not build a 5-second buffer")
    capture := Replay.Capture
    count := ReplayRefreshBuffer(capture, true)
    if count >= Replay.Seconds
        throw Error("The capture fixture did not test a partial save")
    SaveReplay()
    WaitFor616(() => Replay.Status = "Replay saved", 8000, "The application could not save a partial clip")
    clip := ""
    loop files Replay.Path "\*.mp4", "F"
        clip := A_LoopFileFullPath
    if clip = "" || !FileGetSize(clip)
        throw Error("The partial replay is missing")
    FileAppend(clip, folder "\clip.txt", "UTF-8-RAW")

    other := Gui("+ToolWindow", "Replay focus test")
    other.Show("x110 y110 w175 h100")
    WinActivate("ahk_id " other.Hwnd)
    WaitFor616(() => ReplayWorkerStatus(capture) = "paused", 4000, "Game capture did not pause after losing focus")
    count := ReplayRefreshBuffer(capture, true)
    Sleep(1150)
    if ReplayRefreshBuffer(capture, true) != count || count < 5
        throw Error("Changing focus lost the buffer or kept recording another window")
    WinActivate(gameTitle)
    WaitFor616(() => Replay.Capture = capture && ReplayRefreshBuffer(capture, true) > count, 4500, "Capture did not resume in the same buffer")

    item := {P: p, Target: game.Hwnd, End: 0, Note: ""}
    rewindStarted := NowMs()
    StartBackInTime(item, rewindStarted)
    game.BackColor := "09051D"
    CoordMode("Pixel", "Screen")
    WaitFor616(() => ReplayWorkerStatus(item.BackInTime) = "playing" || !ProcessExist(item.BackInTime.Pid), 15000, "Back in Time did not reach playback")
    if ReplayWorkerStatus(item.BackInTime) != "playing"
        throw Error("Back in Time could not display the captured replay: " ReplayWorkerStatus(item.BackInTime))
    elapsed := NowMs() - rewindStarted
    if elapsed > 3500
        throw Error("The buffered rewind took too long to start: " elapsed " ms")
    WaitFor616(() => (PixelGetColor(240,200) & 0x00FF00) >= 0x00A000, 1800, "The rewind overlay did not display captured game pixels")
    if !item.BackInTime.CursorOwner.HasOwnProp("CursorLease") || !FileExist(RuntimeDir "\cursor-owners\scheme.pending")
        throw Error("Back in Time did not own a hidden cursor during playback")
    WaitFor616(() => !ProcessExist(item.BackInTime.Pid) && !Replay.ReverseJobs, 10000, "Back in Time did not complete")
    if item.BackInTime.CursorOwner.HasOwnProp("CursorLease") || FileExist(RuntimeDir "\cursor-owners\scheme.pending")
        throw Error("Back in Time did not restore the cursor after playback")
    if DirExist(item.BackInTime.Folder) || Replay.Capture != capture
        throw Error("Rewind did not clean up media or restore the same capture session")
    FileAppend("Back in Time activation to playback: " elapsed " ms" Chr(10), "*")
    FileAppend("PASS Windows replay capture, default folder, partial MP4, focus pause and resume, and live Back in Time playback" Chr(10), "*")
} finally {
    if IsObject(Replay.Capture) {
        capture := Replay.Capture
        FileAppend(capture.Folder, folder "\capture-dir.txt", "UTF-8-RAW")
        StopReplay()
        ProcessWaitClose(capture.Pid, 4)
    }
    game.Destroy()
}
ExitApp()

ForegroundTarget() {
    global game
    return IsSet(game) && WinActive("ahk_id " game.Hwnd) ? game.Hwnd : 0
}

WaitFor616(condition, timeout, failure) {
    global folder, Replay
    deadline := NowMs() + timeout
    while NowMs() < deadline {
        if condition()
            return
        Sleep(80)
    }
    details := ""
    if IsObject(Replay.Capture) {
        for name in ["status", "error.log", "ffmpeg.log"]
            try details .= " " Trim(FileRead(Replay.Capture.Folder "\" name, "UTF-8"))
    }
    throw Error(failure "." details)
}
