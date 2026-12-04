Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")

dir = FSO.GetParentFolderName(WScript.ScriptFullName)
ps  = dir & "\desinstalar.ps1"

If Not FSO.FileExists(ps) Then
    WScript.Quit 1
End If

cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & ps & """ -Oculto"
WshShell.Run cmd, 0, False
