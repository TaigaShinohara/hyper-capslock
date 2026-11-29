#Requires AutoHotkey v2.0
#Warn All, StdOut
OnError((problem, mode) => (FileAppend(problem.Message " at line " problem.Line "`n", "**"), ExitApp(1)))

; Win+1 can switch the taskbar. Run this only on the disposable Windows CI desktop.
if (EnvGet("GITHUB_ACTIONS") != "true" || A_Args.Length != 1)
    ExitApp 2
Suspend true
RunForegroundChecks(A_Args[1])
ExitApp 0
#Include ..\..\windows\autohotkey\HyperCapsLock.ahk

RunForegroundChecks(folder) {
    SetTitleMatchMode 1
    for entry in [
        ["Cursor.exe", "^{j}", "^{l}"],
        ["Code.exe", "^{j}", "#1"],
        ["WindowsTerminal.exe", "", "#1"],
        ["chrome.exe", "", "#1"]
    ] {
        Run('"' folder '\' entry[1] '"', , , &pid)
        try {
            hwnd := WinWait("HyperCapsLock fixture ahk_pid " pid, , 5)
            if !hwnd
                throw Error("Fixture window missing for " entry[1])
            window := "ahk_id " hwnd
            chat := 0
            panel := 0
            ; C can intentionally activate the first taskbar app. Exercise it last.
            for index, key in ["t", "c"] {
                WinActivate window
                if !WinWaitActive(window, , 4)
                    throw Error("Could not focus our window for " entry[1] " before " key)
                route := EditorShortcut(key, WinActive)
                if (route != entry[index + 1])
                    throw Error("Wrong foreground route for " entry[1] " " key)
                if (WinActive(window) != hwnd)
                    throw Error("Foreground changed before test input")
                HyperEditorShortcut(key)
                if (route = "^{l}")
                    chat++
                if (route = "^{j}")
                    panel++
                title := "HyperCapsLock fixture | chat=" chat " panel=" panel
                if !WinWait(title " ahk_id " hwnd, , 3)
                    throw Error("Shortcut did not reach " entry[1] ": " key)
                ; Allow unexpected editor commands to reach the fixture, even on a blocked route.
                Sleep 150
                if (WinGetTitle(window) != title || (route = "" && !WinActive(window)))
                    throw Error("Unexpected input or focus change for " entry[1] ": " key)
                FileAppend entry[1] " Hyper+" key " -> " title "`n", "*"
            }
        } finally {
            if WinExist("ahk_pid " pid)
                WinClose "ahk_pid " pid
            ProcessWaitClose(pid, 2)
            if ProcessExist(pid)
                ProcessClose pid
        }
    }
}
