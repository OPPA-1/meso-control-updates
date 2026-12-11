HideVisualCursor(owner, blank := false) {
    return WithVisualCursorLock(() => ApplyVisualCursor.Hide(owner, blank))
}

MaintainVisualCursor(owner, interval := 250) {
    if owner.HasOwnProp("CursorLease") && NowMs() - owner.CursorRefresh >= interval {
        try DllCall("Magnification\MagShowSystemCursor", "Int", false, "Int")
        owner.CursorRefresh := NowMs()
    }
}

RestoreVisualCursor(owner) {
    if !owner.HasOwnProp("CursorLease")
        return false
    return WithVisualCursorLock(() => ApplyVisualCursor.Restore(owner))
}

RecoverVisualCursor() {
    global RuntimeDir
    static checked := 0
    now := NowMs()
    if now - checked < 1000
        return
    checked := now
    if FileExist(RuntimeDir "\cursor-owners\scheme.pending")
        WithVisualCursorLock(() => ApplyVisualCursor.Recover())
}

WithVisualCursorLock(action) {
    lock := DllCall("kernel32\CreateMutexW", "Ptr", 0, "Int", false, "WStr", "Local\MesoControlVisualCursor", "Ptr")
    if !lock
        return false
    previous := A_IsCritical
    Critical("On")
    acquired := false
    try {
        status := DllCall("kernel32\WaitForSingleObject", "Ptr", lock, "UInt", 250, "UInt")
        acquired := status = 0 || status = 0x80
        return acquired ? action() : false
    } finally {
        if acquired
            DllCall("kernel32\ReleaseMutex", "Ptr", lock)
        DllCall("kernel32\CloseHandle", "Ptr", lock)
        Critical(previous)
    }
}

class ApplyVisualCursor {
    static Hide(owner, blank) {
        global RuntimeDir
        folder := RuntimeDir "\cursor-owners"
        DirCreate(folder)
        owner.CursorLease := folder "\" ProcessExist() "-" NewId() (blank ? "-blank" : "") ".owner"
        WriteAtomic(owner.CursorLease, "hidden")
        marker := folder "\scheme.pending"
        desktopHidden := false
        if blank {
            if !FileExist(marker) {
                ; Record the change first so another instance can recover after a worker exits.
                WriteAtomic(marker, "restore")
                desktopHidden := ApplyVisualCursor.BlankSystemShapes()
                if !desktopHidden
                    try FileDelete(marker)
            } else
                desktopHidden := true
        }
        magnifierHidden := false
        try magnifierHidden := DllCall("Magnification\MagShowSystemCursor", "Int", false, "Int") != 0
        if desktopHidden || magnifierHidden {
            owner.CursorRefresh := NowMs()
            return true
        }
        try FileDelete(owner.CursorLease)
        owner.DeleteProp("CursorLease")
        return false
    }

    static Restore(owner) {
        try FileDelete(owner.CursorLease)
        owner.DeleteProp("CursorLease")
        return ApplyVisualCursor.Recover(true)
    }

    static Recover(force := false) {
        global RuntimeDir
        folder := RuntimeDir "\cursor-owners"
        marker := folder "\scheme.pending"
        active := false, blank := false
        loop files folder "\*.owner", "F" {
            if RegExMatch(A_LoopFileName, "^(\d+)-", &pid) && ProcessExist(pid[1]) {
                active := true
                blank := blank || InStr(A_LoopFileName, "-blank.owner")
            } else
                try FileDelete(A_LoopFileFullPath)
        }
        if FileExist(marker) && !blank {
            if DllCall("user32\SystemParametersInfoW", "UInt", 0x57, "UInt", 0, "Ptr", 0, "UInt", 0, "Int")
                try FileDelete(marker)
            force := true
        }
        if force && !active
            try return DllCall("Magnification\MagShowSystemCursor", "Int", true, "Int") != 0
        return false
    }

    static BlankSystemShapes() {
        width := 32, height := 32
        andMask := Buffer(128, 0xFF), xorMask := Buffer(128, 0)
        changed := false
        for id in [32512,32513,32514,32515,32516,32642,32643,32644,32645,32646,32648,32649,32650,32651,32652,32671,32672] {
            cursor := DllCall("user32\CreateCursor", "Ptr", 0, "Int", 0, "Int", 0, "Int", width, "Int", height,
                "Ptr", andMask, "Ptr", xorMask, "Ptr")
            if cursor
                changed := DllCall("user32\SetSystemCursor", "Ptr", cursor, "UInt", id, "Int") || changed
        }
        return changed
    }
}
