' EXECUTAR-REDE.vbs — dispara pelo evento de rede (conectou/desconectou)
Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")
dir = FSO.GetParentFolderName(WScript.ScriptFullName)
ps  = dir & "\auto-heal.ps1"
If Not FSO.FileExists(ps) Then WScript.Quit 1
cmd = "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & ps & """ -Evento REDE"
WshShell.Run cmd, 0, True
