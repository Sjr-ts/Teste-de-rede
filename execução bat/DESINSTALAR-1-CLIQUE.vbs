' ============================================================================
'  DESINSTALAR-1-CLIQUE.vbs — entry point
'  Duplo clique aqui: abre o desinstalar.ps1 numa janela VISIVEL, com o
'  progresso rolando em tempo real ("Executando desinstalacao...") e
'  "pressione qualquer tecla para fechar" no fim. O resultado abre no
'  Bloco de Notas dizendo CLARAMENTE se CONCLUIU (e o que sobrou).
' ============================================================================
Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")

dir = FSO.GetParentFolderName(WScript.ScriptFullName)
ps  = dir & "\desinstalar.ps1"

If Not FSO.FileExists(ps) Then
    WScript.Quit 1
End If

' 1 = janela NORMAL VISIVEL: mostra o progresso ("Executando desinstalacao...")
' e o "pressione qualquer tecla para fechar" no fim. False = nao prende o WScript.
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & ps & """"
WshShell.Run cmd, 1, False
