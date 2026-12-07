@echo off
REM ============================================================================
REM  Wrapper de compatibilidade. O lancador REAL e INSTALAR-1-CLIQUE.vbs:
REM  ele abre uma janela de console VISIVEL com o progresso da instalacao
REM  (o usuario pediu ver "Executando instalacao..." e o "pressione uma
REM  tecla para fechar" no fim).
REM ============================================================================
start "" wscript.exe "%~dp0INSTALAR-1-CLIQUE.vbs"
exit /b 0
