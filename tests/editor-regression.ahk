#Requires AutoHotkey v2.0
#Warn All, StdOut
OnError((problem, mode) => (FileAppend(problem.Message " at line " problem.Line "`n", "**"), ExitApp(1)))
; Exercise the production C/T dispatcher with a known foreground executable.
SetTimer TestEditor, -10
#Include ..\windows\autohotkey\HyperCapsLock.ahk

TestEditor() {
    for entry in [
        ["Cursor.exe", "^{l}", "^{j}"],
        ["Code.exe", "#1", "^{j}"],
        ["WindowsTerminal.exe", "#1", ""],
        ["chrome.exe", "#1", ""]
    ] {
        isActive := MatchesForeground.Bind(entry[1])
        if (EditorShortcut("c", isActive) != entry[2] || EditorShortcut("t", isActive) != entry[3]) {
            FileAppend "Unexpected C/T routing for " entry[1] "`n", "**"
            ExitApp 1
        }
    }
    ExitApp 0
}

MatchesForeground(executable, query) {
    return query = ("ahk_exe " executable)
}
