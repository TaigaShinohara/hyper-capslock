#Requires AutoHotkey v2.0
#SingleInstance Force

; ハイパーCapsLock — Windows 用 AutoHotkey v2
; 割り当て表の正本は docs/keymap.md。Kanata と同時には使わない。
;
; CapsLock の位置（スキャンコード 03A）を押しているあいだだけ、
; 下のキーが別のショートカットを送る。
; Ctrl+Alt+Shift+Win は押した瞬間にも、離したときにも送らない。
;
; ドキュメント:
;   https://www.autohotkey.com/docs/v2/KeyList.htm
;   https://www.autohotkey.com/docs/v2/lib/KeyWait.htm
;   https://www.autohotkey.com/docs/v2/lib/InputHook.htm
;   https://www.autohotkey.com/docs/v2/FAQ.htm

; 200 と 60 秒はこちらの選択。OS が決めた秒数ではない。
; 60 秒は、キーを離した通知が来ない配列で Hyper が戻らなくなるのを防ぐ上限。
global TapMs := 200
global HoldCapMs := 60000
global Phase2 := false
global hyperDown := false
global hyperUsed := false
global blockedEnters := Map()
global priorEnters := Map()

kanataHit := ""
; この手順の kanata.exe と公式 v1.12.0 の x64 / arm64 バイナリを確認する。
kanataNames := ["kanata.exe"]
for arch in ["x64", "arm64"] {
    for frontend in ["gui", "tty"] {
        for variant in ["winIOv2", "winIOv2_cmd_allowed", "wintercept", "wintercept_cmd_allowed"] {
            kanataNames.Push("kanata_windows_" frontend "_" variant "_" arch ".exe")
        }
    }
}
for name in kanataNames {
    if ProcessExist(name) {
        kanataHit := name
        break
    }
}
if (kanataHit != "") {
    MsgBox "Kanata（" kanataHit "）が動いています。`nCapsLock はどちらか一方だけにしてください。このスクリプトは終了します。"
    ExitApp
}

InstallKeybdHook
SetCapsLockState "AlwaysOff"

*sc03A::HyperCapsDown()

#HotIf ShouldBlockEnter("Enter")
*Enter::BlockEnter("Enter")
#HotIf ShouldBlockEnter("NumpadEnter")
*NumpadEnter::BlockEnter("NumpadEnter")

#HotIf blockedEnters.Has("Enter")
*Enter Up::blockedEnters.Delete("Enter")
#HotIf blockedEnters.Has("NumpadEnter")
*NumpadEnter Up::blockedEnters.Delete("NumpadEnter")

#HotIf priorEnters.Has("Enter")
~*Enter Up::priorEnters.Delete("Enter")
#HotIf priorEnters.Has("NumpadEnter")
~*NumpadEnter Up::priorEnters.Delete("NumpadEnter")

#HotIf hyperDown
*1:: {
    HyperSend("#1")
}
*2:: {
    HyperSend("#2")
}
*3:: {
    HyperSend("#3")
}
*q:: {
    HyperSend("#{Left}")
}
*w:: {
    HyperSend("#{Right}")
}
*c:: {
    HyperEditorShortcut("c")
}
*t:: {
    HyperEditorShortcut("t")
}
#HotIf

; 第2弾。最初は Phase2 が false なので動かない。
; 足すときは true にして、いらない行をコメントにしてから、スクリプトを読み込み直す。
#HotIf hyperDown && Phase2
*h:: {
    HyperSend("{Left}")
}
*j:: {
    HyperSend("{Down}")
}
*k:: {
    HyperSend("{Up}")
}
*l:: {
    HyperSend("{Right}")
}
*a:: {
    HyperSend("{Home}")
}
*e:: {
    HyperSend("{End}")
}
*b:: {
    HyperSend("^{Left}")
}
*f:: {
    HyperSend("^{Right}")
}
#HotIf

; CapsLock 以外のキーが押されたら、離したときの Esc は出さない。
; 割り当てたキーだけでなく、Space や、第2弾を入れる前の H も対象。
; V はキーをアプリへ届ける。L0 は文字を溜めない。I1 はスクリプト自身の Send を数えない。
; https://www.autohotkey.com/docs/v2/lib/InputHook.htm
NoteOtherKey(ih, vk, sc) {
    global hyperUsed
    if (sc = 0x3A || vk = 0x14)
        return
    hyperUsed := true
}

ShouldBlockEnter(key) {
    return blockedEnters.Has(key) || (hyperDown && !priorEnters.Has(key))
}

BlockEnter(key) {
    global hyperUsed
    hyperUsed := true
    blockedEnters[key] := true
}

HyperCapsDown() {
    global hyperDown, hyperUsed, TapMs, HoldCapMs
    priorEnters.Clear()
    for key in ["Enter", "NumpadEnter"] {
        if GetKeyState(key, "P") && !blockedEnters.Has(key)
            priorEnters[key] := true
    }
    hyperUsed := priorEnters.Count > 0
    hyperDown := true
    watch := InputHook("V L0 I1")
    watch.OnKeyDown := NoteOtherKey
    watch.NotifyNonText := true
    watch.KeyOpt("{All}", "N")
    watch.Start()
    start := A_TickCount
    released := KeyWait("sc03A", "T" . (HoldCapMs // 1000))
    watch.Stop()
    hyperDown := false
    if (released && !hyperUsed && (A_TickCount - start) < TapMs)
        Send "{Esc}"
}

HyperSend(keys) {
    global hyperUsed := true
    Send keys
}

HyperEditorShortcut(key) {
    global hyperUsed := true
    keys := EditorShortcut(key, WinActive)
    if (keys != "")
        Send keys
}

EditorShortcut(key, isActive) {
    if (key = "c")
        return isActive("ahk_exe Cursor.exe") ? "^{l}" : "#1"
    if (key = "t" && (isActive("ahk_exe Cursor.exe") || isActive("ahk_exe Code.exe")))
        return "^{j}"
    return ""
}
