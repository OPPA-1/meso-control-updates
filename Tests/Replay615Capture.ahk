#Requires AutoHotkey v2.0 64-bit
#SingleInstance Off
#Warn All, Off
#Include ..\Lib\Core.ahk
#Include ..\Lib\Replay.ahk
OnError((err, mode) => (FileAppend(err.Message " (" err.File ":" err.Line ")" Chr(10), "*"), ExitApp(1)))

folder := A_Args[1], tools := A_Args[2]
DirCreate(folder)
game := Gui("-Caption -DPIScale", "Replay capture fixture")
game.BackColor := "17D468"
game.Show("x80 y80 w640 h480")
gameTitle := "ahk_id " game.Hwnd
WinActivate(gameTitle)
WinWaitActive(gameTitle, , 2)
WinGetClientPos(&x, &y, &w, &h, gameTitle)
source := ReplayDesktopSource(x, y, w, h)
ps := A_WinDir "\System32\WindowsPowerShell\v1.0\powershell.exe"
worker := A_ScriptDir "\..\Lib\ReplayWorker.ps1"
command := ReplayQuote(ps) " -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File " ReplayQuote(worker)
    . " -Mode Capture -Folder " ReplayQuote(folder) " -Tools " ReplayQuote(tools)
    . " -OwnerPid " ProcessExist() " -Target " game.Hwnd " -Width " w " -Height " h
    . " -OutputIndex " source.Index " -CaptureX " source.X " -CaptureY " source.Y " -Retention 19"
pid := 0
try {
    Run(command, folder, "Hide", &pid)
    deadline := NowMs() + 17500
    while ProcessExist(pid) && NowMs() < deadline {
        if ReplayCompletedSeconds({Folder: folder}) >= 3
            break
        Sleep(90)
    }
    if ReplayCompletedSeconds({Folder: folder}) < 3 {
        detail := ""
        for logfile in ["error.log", "ffmpeg.log"]
            try detail .= " " Trim(FileRead(folder "\" logfile, "UTF-8"))
        throw Error("Windows capture did not produce completed game frames." detail)
    }
    other := Gui("+ToolWindow", "Replay focus test")
    other.Show("x110 y110 w175 h100")
    WinActivate("ahk_id " other.Hwnd)
    if ProcessWaitClose(pid, 4)
        throw Error("Game capture did not stop after losing focus")
    FileAppend("PASS live Windows window capture and focus loss" Chr(10), "*")
} finally {
    if pid && ProcessExist(pid) {
        try FileAppend("", folder "\cancel")
        if ProcessWaitClose(pid, 3)
            ProcessClose(pid)
    }
    game.Destroy()
}
ExitApp()
