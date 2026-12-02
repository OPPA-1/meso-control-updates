IsNew600Action(action) {
    return InStr("|Turn Keyboard Off|Alt+Enter|Wide View|Change Mouse Sensitivity|", "|" action "|") > 0
}

PunishmentVaries(p) {
    return p.HasOwnProp("Vary") ? p.Vary : (p.Action = "Change Mouse Sensitivity" || p.Action = "Invert Screen")
}

PunishmentGridChoices() {
    return ["2x3", "3x4", "4x5", "5x6"]
}

PunishmentGrid(value) {
    return RegExMatch(value, "^[2-5]x[2-6]$") ? value : "2x3"
}

PunishmentValueRange(action) {
    switch action {
        case "Lights Out": return {Min: 100, Max: 240, Default: 210, Label: "100 to 240"}
        case "Tunnel Vision": return {Min: 1.1, Max: 8.0, Default: 2.0, Label: "1.1x to 8x"}
        case "Wide View": return {Min: 0.05, Max: 0.25, Default: 0.25, Label: "0.05x to 0.25x"}
        case "Drunk Vision": return {Min: 1, Max: 5, Default: 3, Label: "1 to 5"}
        case "Washing Machine": return {Min: 120, Max: 540, Default: 180, Label: "120 to 540 deg/sec"}
        case "Back in Time": return {Min: 5, Max: 15, Default: 10, Label: "5 to 15 sec"}
        case "Hazy Vision": return {Min: 1, Max: 40, Default: 12, Label: "1 to 40"}
        case "Alt+Enter": return {Min: 0.1, Max: 10, Default: 1, Label: "0.1 to 10 sec"}
        case "Change Mouse Sensitivity": return {Min: 0.1, Max: 5.0, Default: 0.5, Label: "0.1x to 5.0x"}
    }
    return 0
}

FixedPunishmentValue(p) {
    limits := PunishmentValueRange(p.Action)
    if !IsObject(limits)
        return p.Value
    return Max(limits.Min, Min(limits.Max, p.Value > 0 ? p.Value : limits.Default))
}

VisualStrength(p, hit) {
    switch p.Action {
        case "Lights Out": return hit ? Min(240, 155 + (hit - 1) * 22) : FixedPunishmentValue(p)
        case "Tunnel Vision": return hit ? Min(8.0, 3.0 + (hit - 1) * 0.75) : FixedPunishmentValue(p)
        case "Wide View": return hit ? Max(0.05, 0.25 - (hit - 1) * 0.05) : FixedPunishmentValue(p)
        case "Drunk Vision": return FixedPunishmentValue(p)
        case "Hazy Vision": return PunishmentVaries(p) ? Random(6, 40) : FixedPunishmentValue(p)
        case "Mirror Screen": return 1
        case "Washing Machine": return PunishmentVaries(p) ? Random(150, 480) : FixedPunishmentValue(p)
        case "Invert Screen":
            return PunishmentVaries(p) ? Random(1,3) : p.HasOwnProp("Flip") ? FlipChoicesIndex(p.Flip) : 1
        case "Screen Shuffle":
            options := PunishmentGridChoices()
            return PunishmentVaries(p) ? options[Random(1, options.Length)] : p.HasOwnProp("Grid") ? p.Grid : "2x3"
        default: return p.Value > 0 ? p.Value : 210
    }
}

FlipChoices() {
    return ["Horizontal", "Vertical", "Both"]
}
FlipChoicesIndex(value) {
    for i, name in FlipChoices()
        if name = value
            return i
    return 1
}
