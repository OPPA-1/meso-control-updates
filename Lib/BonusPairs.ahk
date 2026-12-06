DefaultBonusPairs() {
    weights := Map()
    weights[BonusPairKey("Return to Orbit", "Turn Keyboard Off")] := 1.5
    weights[BonusPairKey("Wide View", "Tunnel Vision")] := 1.5
    return weights
}

BonusPairKey(a, b) {
    a := StrReplace(Pack(a), "~", "%7E"), b := StrReplace(Pack(b), "~", "%7E")
    return StrCompare(a, b, false) <= 0 ? a "|" b : b "|" a
}

BonusPairPart(value) {
    return Unpack(StrReplace(value, "%7E", "~"))
}

BonusPairId(p) {
    return p.Name = p.Action ? p.Action : "@" p.Name
}

BonusPairOptions() {
    global Punishments
    items := Map()
    for action in ActionNames()
        items[action] := {Name: action, Action: action}
    if IsSet(Punishments)
        for p in Punishments
            items[BonusPairId(p)] := p
    return items
}

DecodeBonusPairs(serialized) {
    if serialized = "default"
        return DefaultBonusPairs()
    weights := Map()
    items := BonusPairOptions()
    for entry in StrSplit(serialized, "~") {
        fields := StrSplit(entry, "|")
        if fields.Length != 3
            continue
        a := BonusPairPart(fields[1]), b := BonusPairPart(fields[2]), value := fields[3]
        if !IsNumber(value) || value < 1 || value > 2 || a = "Teleport" || b = "Teleport"
            continue
        if items.Has(a) && items.Has(b) && !CompatibleWheelPick(items[b], [items[a]])
            continue
        ; Keep weights for other profiles. Only items in the current wheel pool can roll.
        if a != b
            weights[BonusPairKey(a, b)] := Float(value)
    }
    return weights
}

EncodeBonusPairs(weights) {
    entries := ""
    for key, multiplier in weights
        entries .= (entries = "" ? "" : "~") key "|" multiplier
    return entries = "" ? "-" : entries
}

PickBonusPartner(primary, pool, weights, roll := -1.0) {
    choices := []
    for p in pool {
        if p.Weight > 0 && CompatibleWheelPick(p, [primary]) {
            key := BonusPairKey(BonusPairId(primary), BonusPairId(p))
            multiplier := weights.Get(key, weights.Get(BonusPairKey(primary.Action, p.Action), 1))
            choices.Push({Item: p, Weight: p.Weight * multiplier})
        }
    }
    index := WeightedPick(choices, roll)
    return index ? choices[index].Item : 0
}

OpenBonusPairSettings(owner, *) {
    global BonusPairWindow
    if IsSet(BonusPairWindow) && GuiHwndSafe(BonusPairWindow) {
        BonusPairWindow.Show()
        return
    }
    panel := Gui("+Owner" owner.Hwnd " -MaximizeBox -MinimizeBox", "Meso Control | 2× pairs")
    BonusPairWindow := panel
    panel.BackColor := "15101D"
    panel.SetFont("s13 Bold cF4EDF9", "Segoe UI")
    panel.AddText("x24 y17 w570 h28", "2× PAIR WEIGHTS")
    panel.SetFont("s10 Norm cD6C9E7", "Segoe UI")
    table := panel.AddListView("x24 y58 w572 h166 -Multi NoSortHdr Background201629 cEDE1F5", ["Effect", "Partner", "Weight"])
    table.ModifyCol(1, 208), table.ModifyCol(2, 238), table.ModifyCol(3, 100)
    DarkTable(table)
    panel.AddText("x24 y242 w212 h20", "First punishment")
    panel.AddText("x246 y242 w212 h20", "Second punishment")
    panel.AddText("x466 y242 w114 h20", "Weight")
    ids := [], labels := []
    for id, p in BonusPairOptions() {
        ids.Push(id)
        labels.Push(p.Name (SubStr(id, 1, 1) = "@" ? " (" p.Action ")" : ""))
    }
    first := panel.AddDropDownList("x24 y267 w212 Choose1", labels)
    second := panel.AddDropDownList("x246 y267 w212 Choose2", labels)
    multiplier := panel.AddDropDownList("x466 y267 w130 Choose3", ["Normal", "1.25×", "1.5×", "2×"])
    notice := panel.AddText("x24 y350 w572 h29 cD3B7F3", "")
    controls := {Table: table, First: first, Second: second, Multiplier: multiplier, Notice: notice, Ids: ids, Rows: []}
    panel.AddButton("x24 y305 w135 h34", "Add pair").OnEvent("Click", SaveBonusPair.Bind(controls, "add"))
    panel.AddButton("x170 y305 w135 h34", "Update weight").OnEvent("Click", SaveBonusPair.Bind(controls, "update"))
    panel.AddButton("x316 y305 w118 h34", "Remove").OnEvent("Click", SaveBonusPair.Bind(controls, "remove"))
    table.OnEvent("ItemSelect", SelectBonusPair.Bind(controls))
    panel.OnEvent("Close", CloseBonusPairSettings)
    panel.OnEvent("Escape", CloseBonusPairSettings)
    FillBonusPairs(controls)
    ApplyGuiIcon(panel)
    panel.Show("w620 h389")
}

CloseBonusPairSettings(*) {
    global BonusPairWindow
    if IsSet(BonusPairWindow) && GuiHwndSafe(BonusPairWindow) {
        panel := BonusPairWindow
        BonusPairWindow := 0
        panel.Destroy()
    }
}

FillBonusPairs(c) {
    global Rounds
    c.Table.Delete()
    c.Rows := []
    items := BonusPairOptions()
    for key, value in Rounds.PairWeights {
        names := StrSplit(key, "|")
        a := BonusPairPart(names[1]), b := BonusPairPart(names[2])
        if !items.Has(a) || !items.Has(b)
            continue
        c.Rows.Push([a, b])
        c.Table.Add("", items[a].Name, items[b].Name, value = 1 ? "Normal" : Format("{:g}×", value))
    }
}

SelectBonusPair(controls, list, row, selected) {
    if !selected || row > controls.Rows.Length
        return
    pair := controls.Rows[row]
    for i, id in controls.Ids {
        if id = pair[1]
            controls.First.Choose(i)
        if id = pair[2]
            controls.Second.Choose(i)
    }
    controls.Multiplier.Choose(list.GetText(row, 3))
}

SaveBonusPair(controls, mode, *) {
    global Rounds, ConfigFile
    row := controls.Table.GetNext()
    if mode != "add" && !row {
        SetText(controls.Notice, "Select a saved pair first.")
        return
    }
    pair := mode = "add" ? [controls.Ids[controls.First.Value], controls.Ids[controls.Second.Value]] : controls.Rows[row]
    items := BonusPairOptions()
    a := pair[1], b := pair[2]
    if mode != "remove" && (!items.Has(a) || !items.Has(b) || !CompatibleWheelPick(items[b], [items[a]])) {
        SetText(controls.Notice, "These effects cannot run together.")
        return
    }
    weights := Rounds.PairWeights.Clone()
    key := BonusPairKey(a, b)
    if mode = "add" && weights.Has(key) {
        SetText(controls.Notice, "This pair already exists. Select it to update the weight.")
        return
    }
    if mode = "remove"
        weights.Delete(key)
    else
        weights[key] := [1, 1.25, 1.5, 2][controls.Multiplier.Value]
    try MesoIniWrite(EncodeBonusPairs(weights), ConfigFile, "Rounds", "PairWeights")
    catch as err {
        LogEvent("Pair settings could not save: " err.Message)
        SetText(controls.Notice, "Could not save pair.")
        return
    }
    Rounds.PairWeights := weights
    FillBonusPairs(controls)
    SetText(controls.Notice, mode = "remove" ? "Pair removed." : mode = "add" ? "Pair added." : "Weight updated.")
}
