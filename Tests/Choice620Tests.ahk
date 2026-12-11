#Requires AutoHotkey v2.0 64-bit
#SingleInstance Off
#Warn All, Off
#Include ..\Lib\Core.ahk
#Include ..\Lib\RoundModel.ahk
#Include ..\Lib\Rounds.ahk
#Include ..\Lib\WheelChoice.ahk
#Include ..\Lib\ChoiceDraw.ahk
#Include ..\Lib\Draw.ahk
#Include ..\Lib\ActiveGlass.ahk
#Include ..\Lib\EffectLabels.ahk
#Include ..\Lib\InteractionPointer.ahk
#Include ..\Lib\ChatPolicy.ahk
#Include ..\Lib\ChatControl.ahk
#Include ..\Lib\MicReaction.ahk
#Include ..\Lib\OutputState.ahk

OnError((err, mode) => (FileAppend(err.Message " (" err.File ":" err.Line ")`n", "*"), ExitApp(1)))
Clock := ActivityClock()
AppGui := Gui(, "Choice test target")
AppGui.Show("w800 h500")
WinActivate("ahk_id " AppGui.Hwnd)
Require(WinWaitActive("ahk_id " AppGui.Hwnd,, 3), "Choice test target has focus")
Rounds := RoundCycle("choice")
Rounds.BonusPunishment := true
Rounds.BonusChance := 100
effects := []
Queue := SpinQueue()
Now := NowMs()
pool := [{Name: "Lights Out", Action: "Lights Out", Weight: 1}, {Name: "Screen Shuffle", Action: "Screen Shuffle", Weight: 1}]
Require(Rounds.ChoiceSeconds = 3 && Rounds.ChoiceMouse && Rounds.ChoiceLock, "Choice defaults")
Require(!RollBonusPunishment(Rounds, 0), "Choice excludes 2x bonuses")
Require(!ChoiceKeys(["J", "j", "L"]).Length && ChoiceKeys(["j", "l", "k"]).Length = 3, "Key validation")
Require(ChoiceHit(65, 180) = 1 && ChoiceHit(530, 206) = 2 && ChoiceHit(730, 206) = 3 && !ChoiceHit(500, 100), "Card hit boxes")
Require(ResolveChoice(2, 1)[1] = 1 && ResolveChoice(2, 3)[1] = 3, "Both random outcomes")
try {
    for selection in [1, 2, 3, 0] {
        Require(Queue.Accept("mock-" selection, true, Now, "example_viewer", true) = 1, "Viewer roll queued")
        job := Queue.Take(Now)
        PrepareSpin(job, pool, Now)
        Require(job.ChoiceRoll && job.Spins = 2 && !job.BonusRoll, "Prepared two choice rolls")
        LandSpin(job, Now + 8000)
        Require(job.Phase = "spin" && job.FirstResult.Name != job.P.Name && !effects.Length, "First land never starts effects")
        LandSpin(job, NowMs())
        choice := job.Choice
        Require(job.Phase = "choice" && !effects.Length && choice.Active && choice.Displayed, "Second land shows decision overlay")
        Require(choice.MouseHook && choice.KeyHook && !choice.Block, "Preview registers input without keyboard block")
        choice.Refresh(NowMs() + 100)
        if selection = 1 {
            key := Buffer(24, 0)
            NumPut("UInt", GetKeyVK(choice.Keys[1]), key, 0)
            Require(choice.Key(0, 0x100, key) = 1 && choice.Selection = 1, "Choice keyboard selects and suppresses key")
        } else if selection = 3 {
            mouse := Buffer(32, 0)
            NumPut("Int", Round(choice.X + 750 * choice.Scale), "Int", Round(choice.Y + 185 * choice.Scale), mouse)
            Require(choice.Click(0, 0x201, mouse) = 1 && choice.Selection = 3, "Choice mouse selects and suppresses click")
        } else if selection = 2 {
            Require(choice.Select(2, choice.Start + 500), "Choice accepts random")
        } else {
            Require(!choice.Select(1, choice.Deadline), "Choice deadline cannot be bypassed")
        }
        AdvanceWheelChoice(job, selection ? choice.Start + 600 : choice.Deadline)
        Require(job.Phase = "result" && !choice.Active && !choice.KeyHook && !choice.MouseHook, "Choice cleans up window and hooks")
        Require(effects.Length = (selection ? 1 : 2), "Correct number of effects")
        if selection = 1
            Require(effects[1].Name = job.FirstResult.Name, "Left applies first result")
        if !selection
            Require(effects[1].Start = effects[2].Start && effects[1].Name != effects[2].Name, "Timeout starts both simultaneously")
        effects := []
        Queue.Finish()
    }
    rounds.ChoiceMouse := false
    Queue.Accept("keyboard-only", false, Now, "", false)
    job := Queue.Take(Now)
    PrepareSpin(job, pool, Now)
    LandSpin(job, Now + 8000)
    LandSpin(job, NowMs())
    choice := job.Choice
    Require(choice.Block && choice.KeyHook && !choice.MouseHook, "Gameplay lock can be used without mouse selection")
    key := Buffer(24, 0)
    NumPut("UInt", GetKeyVK("W"), key, 0)
    Require(choice.Key(0, 0x100, key) = 1 && !choice.Selection, "Choice blocks game movement")
    CancelWheelChoice()
    Require(!choice.KeyHook && !IsObject(Queue.Active), "Cancelling choice unwinds the block")
} finally {
    if IsObject(Queue.Active) && Queue.Active.HasOwnProp("Choice")
        Queue.Active.Choice.Close()
    AppGui.Destroy()
}
empty := Line("meta", 1, 1, Now) Line("status", 0, 0, 0) Line("slots", "idle", "", 0, 0, 0, 0, 0, "", "", "", "")
empty .= Line("timer", "idle", 0, 0, 0) Line("active", "", 0, "", 0) Line("wheel", "idle", "", 0, 0, "", 0, 0)
state := ParseOutputState(empty Line("choice", "Lights Out", "Screen Shuffle", "example_viewer", Now, Now + 3000, "J", "L", "K"))
Require(state.Choice[4] = "example_viewer" && OutputPanelKeys(state, Now)[1] != OutputPanelKeys(state, Now + 170)[1], "Stream choice countdown invalidates its panel")
chat := ChatPolicy()
for i, key in ["Escape", "Enter"] {
    tick := Now + i * 1000
    token := i = 1 ? "esc" : "enter"
    Require(chat.Accept("chat" i, "example_viewer", ChatRelayAction("!chat " token), tick, tick, Now), "Accept " token)
    command := chat.Take(tick)
    Require(command.Key = key && !command.Hold && command.Duration = 90, "Chat " token " is one key press")
}

chatTarget := Gui(, "Chat game")
otherWindow := Gui(, "Other application")
try {
    chatTarget.Show("w240 h140")
    otherWindow.Show("w240 h140")
    WinActivate("ahk_id " otherWindow.Hwnd)
    Require(WinWaitActive("ahk_id " otherWindow.Hwnd,, 3), "Game is in background for chat fixture")
    ChatGameExe := WinGetProcessName("ahk_id " chatTarget.Hwnd)
    ChatEnabled := true, WheelControllerEnabled := true, AltTabActive := false
    Chat := ChatPolicy()
    ChatEffect := {Target: chatTarget.Hwnd, Phase: "running", Preview: false, P: {Action: "Chat Control"}, Start: NowMs(), End: NowMs() + 5000}
    DestinyOnlyMode := false
    Require(!ChatForegroundAllowed(chatTarget.Hwnd), "Background keystrokes remain blocked")
    Require(ReceiveChatInput("background", "example_viewer", "esc", NowMs()) = 1, "Relaxed scope accepts a command for background Destiny")
    DestinyOnlyMode := true
    Require(ReceiveChatInput("strict", "different_viewer", "enter", NowMs()) = -4, "Strict scope still requires the configured game to be focused")
} finally {
    otherWindow.Destroy()
    chatTarget.Destroy()
}

r := {LastSample: 0, Level: 0, Threshold: -21, Attack: 0, Active: false, Inhibit: 0, LastLoud: 0}
Require(ApplyMicLevel(r, "1000|0.3", 1000) && !MicGate(r, true, 1000), "Short transient cannot trigger")
Require(!ApplyMicLevel(r, "1000|0.3", 1250) && !MicGate(r, false, 1250), "Stale or repeated data cannot trigger")
for t in [1300, 1390, 1480, 1570, 1660] {
    fresh := ApplyMicLevel(r, t "|0.3", t)
    MicGate(r, fresh, t)
    if t = 1300
        Require(!r.Active, "A sample gap restarts the attack window")
}
Require(r.Active && MicGate(r, true, 1660), "Sustained loud microphone starts reaction")
Require(!MicGate(r, false, 2100), "Lost mic samples release reaction")
FileAppend("PASS choice settings, two distinct lands, live overlay and selection, simultaneous timeout, stream state, chat keys and mic gate`n", "*")
ExitApp(0)

Require(result, message) {
    if !result
        throw Error(message)
}

ForegroundTarget() {
    global AppGui
    return AppGui.Hwnd
}

StartEffect(p, preview, now, owner) {
    global effects
    effects.Push({Name: p.Name, Start: now, Owner: owner})
}

EffectsConflict(a, b) {
    return a = b
}

SonionGlitchRoom(count) {
    return true
}

PublishState(*) {
}

EmergencyStop(*) {
    ExitApp(2)
}

PermittedGameWindow(hwnd) {
    return hwnd
}

ClearHeldGameBindings() {
}
