' ============================================================================
'  INSTALAR-1-CLIQUE.vbs — entry point
'  Duplo clique aqui: abre o INSTALAR.ps1 numa janela VISIVEL, com o
'  progresso rolando em tempo real ("Executando instalacao...") e
'  "pressione qualquer tecla para fechar" no fim. O UAC aparece uma vez
'  (obrigatorio para instalar o servico do agente) e o resultado abre no
'  Bloco de Notas dizendo CLARAMENTE se CONCLUIU ou FALHOU.
' ============================================================================
Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")

dir = FSO.GetParentFolderName(WScript.ScriptFullName)
ps  = dir & "\INSTALAR.ps1"

If Not FSO.FileExists(ps) Then
    WScript.Quit 1
End If

' 1 = janela NORMAL VISIVEL: o usuario pediu ver o progresso no cmd
' ("Executando instalacao...") e o "pressione qualquer tecla para fechar"
' no fim. O -Oculto saiu de circulacao justamente porque escondia tudo.
' False = nao prende o WScript (o PowerShell segue sozinho).
cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & ps & """"
WshShell.Run cmd, 1, False
