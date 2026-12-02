ScreenFilterBounds(mode, x, y, w, h) {
    width := mode = "split" ? w//2 : w
    return {X: x, Y: y, W: width, H: h, SourceX: mode = "split" ? x+w-width : x, SourceY: y}
}

ScreenFilterCall(interfacePtr, index, args*) {
    callArgs := [index, interfacePtr]
    callArgs.Push(args*)
    callArgs.Push("Int")
    return ComCall(callArgs*)
}

ScreenFilterCheck(result, operation) {
    if result < 0
        throw Error(operation " failed (" Format("0x{:08X}", result & 0xFFFFFFFF) ")")
}

ScreenFilterGuid(value) {
    guid := Buffer(16, 0)
    ScreenFilterCheck(DllCall("ole32\CLSIDFromString", "WStr", value, "Ptr", guid, "Int"), "Composition GUID")
    return guid
}

ScreenFilterRelease(&value) {
    if value {
        ptr := value, value := 0
        try ScreenFilterCall(ptr, 2)
    }
}

ScreenRotationTransform(w, h, degrees) {
    angle := degrees * 0.0174532925199433
    cx := w / 2, cy := h / 2
    c := Cos(angle), s := Sin(angle)
    ; Fit the rotated image into the game frame without stretching it.
    zoom := Min(w / (Abs(c) * w + Abs(s) * h), h / (Abs(s) * w + Abs(c) * h))
    c *= zoom, s *= zoom
    transform := Buffer(24, 0)
    NumPut("Float", c, "Float", s, "Float", -s, "Float", c,
        "Float", cx - c * cx + s * cy, "Float", cy - s * cx - c * cy, transform)
    return transform
}
