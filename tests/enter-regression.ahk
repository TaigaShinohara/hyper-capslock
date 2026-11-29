#Requires AutoHotkey v2.0
#Warn All, StdOut
OnError((problem, mode) => (FileAppend(problem.Message " at line " problem.Line "`n", "**"), ExitApp(1)))
; Run on the disposable Windows runner. Exercise the predicates used by #HotIf.
SetTimer TestEnter, -10
#Include ..\windows\autohotkey\HyperCapsLock.ahk

TestEnter() {
    global hyperDown, hyperUsed
    for key in ["Enter", "NumpadEnter"] {
        hyperDown := false
        if ShouldBlockEnter(key)
            ExitApp 1
        hyperDown := true
        priorEnters[key] := true
        if ShouldBlockEnter(key)
            ExitApp 2
        priorEnters.Delete(key)
        if !ShouldBlockEnter(key)
            ExitApp 3
        hyperUsed := false
        BlockEnter(key)
        hyperDown := false
        if !hyperUsed || !ShouldBlockEnter(key)
            ExitApp 4
        blockedEnters.Delete(key)
        if ShouldBlockEnter(key)
            ExitApp 5
    }
    ExitApp 0
}
