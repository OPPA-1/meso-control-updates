#Requires AutoHotkey v2.0 64-bit
#SingleInstance Off
#Warn All, Off
#Include ..\Lib\Core.ahk
#Include ..\Lib\PunishmentOptions.ahk
#Include ..\Lib\ReplayModel.ahk
#Include ..\Lib\ScreenFilter.ahk
#Include ..\Lib\ScareAssets.ahk
#Include ..\Lib\ReverseTimeAudio.ahk

OnError((err, mode) => (FileAppend(err.Message Chr(10), "*"), ExitApp(1)))

for seconds in [30,60,90,120]
    Assert615(ReplayLength(seconds) = seconds, "Replay slider stop was lost")
Assert615(ReplayLength(0) = 30 && ReplayLength(185) = 120, "Replay length must be bounded")
Assert615(ReplayLength("bad") = 60, "Invalid setting should use the default")
source := ReplayVideoProfile("Source", 2560,1440)
lower := ReplayVideoProfile("720p", 2560,1440)
Assert615(source.W = 2560 && source.H = 1440 && lower.W = 1280 && lower.H = 720, "Replay scaling is wrong")
Assert615(lower.Megabits < source.Megabits, "Lower quality must reduce the file size estimate")
Assert615(ReplayNormalizeBind("^o") = "^o" && ReplayBindName("^o") = "Ctrl + O", "Ctrl+O failed to round trip")
Assert615(ReplayNormalizeBind("!^vk4Fsc018") != "" && ReplayNormalizeBind("o up") = "", "Keybind validation failed")
wash := {Action: "Washing Machine", Value: 60, Vary: false}
Assert615(VisualStrength(wash, 0) = 120, "Washing Machine lacks a speed floor")
wash.Vary := true
loop 32 {
    speed := VisualStrength(wash, 0)
    Assert615(speed >= 150 && speed <= 480, "Random speed is out of range")
}
rewind := {Action: "Back in Time", Value: 0}
Assert615(FixedPunishmentValue(rewind) = 10, "Wrong Back in Time default")
rewind.Value := 99
Assert615(FixedPunishmentValue(rewind) = 15, "Wrong Back in Time limit")
m := ScreenRotationTransform(1920,1080,90)
Assert615(Abs(NumGet(m,0,"Float")) < 0.001 && Abs(NumGet(m,4,"Float") - 1) < 0.001, "90 degree screen rotation matrix is incorrect")
for angle in [0, 23, 45, 90, 135, 215] {
    matrix := ScreenRotationTransform(1920,1080,angle)
    c := NumGet(matrix,0,"Float"), s := NumGet(matrix,4,"Float")
    Assert615(Abs(c*c + s*s - 1) < 0.001, "Washing Machine changed scale at angle " angle)
}
mx := NumGet(m,0,"Float")*960 + NumGet(m,8,"Float")*540 + NumGet(m,16,"Float")
my := NumGet(m,4,"Float")*960 + NumGet(m,12,"Float")*540 + NumGet(m,20,"Float")
Assert615(Abs(mx-960) < 0.01 && Abs(my-540) < 0.01, "Rotation moved the midpoint")
audio := A_Temp "\Meso-Replay-Test-" NewId() ".mp3"
try {
    DecodeScareAudio(audio, ReverseTimeAudioData())
    Assert615(FileGetSize(audio) = 111732, "Bundled audio extraction changed the byte count")
} finally {
    try FileDelete(audio)
}
FileAppend("PASS replay length, resolution, size estimate, modifier bind, wheel ranges, centered rotation and bundled audio`n","*")
ExitApp()

Assert615(condition, note) {
    if !condition
        throw Error(note)
}
