ReplayLength(value) {
    return IsNumber(value) ? 30 * Max(1, Min(4, Round(value / 30))) : 60
}

ReplayQualityNames() {
    return ["Source", "1080p", "720p", "480p"]
}

ReplayQualityIndex(name) {
    for i, choice in ReplayQualityNames()
        if name = choice
            return i
    return 1
}

ReplayVideoProfile(name, w, h) {
    quality := ReplayQualityIndex(name)
    cap := [h, 1080, 720, 480][quality]
    height := Max(2, (Min(h, cap) // 2) * 2)
    width := Max(2, (Round(w * height / h) // 2) * 2)
    bitrate := Max(2, Round([20, 13, 12, 10][quality] * width * height / (1920 * 1080)))
    return {W: width, H: height, Megabits: bitrate}
}

ReplayNormalizeBind(value) {
    return RegExMatch(value, "i)^[\^+!#]{0,4}(vk[0-9A-F]{2}sc[0-9A-F]{3}|[a-z0-9]|[LRM]Button|XButton[12])$") ? value : ""
}

ReplayBindName(bind) {
    if bind = ""
        return "Set keybind"
    key := RegExReplace(bind, "^[\^+!#]+")
    name := GetKeyName(key)
    if name = ""
        name := key
    return (InStr(bind, "^") ? "Ctrl + " : "") (InStr(bind, "+") ? "Shift + " : "")
        . (InStr(bind, "!") ? "Alt + " : "") (InStr(bind, "#") ? "Win + " : "") StrUpper(SubStr(name, 1, 1)) SubStr(name, 2)
}
