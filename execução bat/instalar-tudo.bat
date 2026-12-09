@echo off
REM ============================================================================
REM  INSTALADOR UNICO - Zabbix Agent 2 + IP Adaptativo (SILENCIOSO)
REM  Inventario TI - Monitoramento de TI
REM
REM  Uso: clique com botao direito -> Executar como administrador
REM  Tambem roda sozinho no boot via tarefa agendada (sem janela).
REM
REM  Arquivo UNICO e autocontido: o MSI oficial e baixado da CDN do Zabbix.
REM  A configuracao e gravada pelo gravar-config.ps1 (PowerShell normal,
REM  legivel e validavel - nada de base64 embutido no cmd).
REM
REM  ---------------------------------------------------------------------------
REM  REGRA DE OURO DESTE ARQUIVO: NAO USAR BLOCOS "if ... ( ... )".
REM
REM  O cmd casa os parenteses de forma textual. Uma linha comum como
REM      echo   Host: X  ^|  Servidor: Y
REM      echo   Zabbix: http://x  (Admin / zabbix)
REM  fecha o bloco ANTES do fim. Tudo que vem depois passa a rodar
REM  INCONDICIONALMENTE - inclusive "pause". Com /silent isso deixava o
REM  instalador TRAVADO para sempre esperando tecla (e o instalador elevado
REM  morria junto), e fazia "schtasks" serem pulados enquanto o :log ainda
REM  reportava sucesso. Diagnosticado e reproduzido em 25/11/2026.
REM  Por isso TODO o fluxo aqui usa GOTO no nivel de topo, onde parenteses
REM  e pipe sao texto puro.
REM  ---------------------------------------------------------------------------

setlocal
chcp 65001 >nul 2>&1

set "SILENT=0"
if /i "%~1"=="/silent" set "SILENT=1"
REM Flag REAL de sucesso: so vira 1 quando o cadastro no painel for confirmado.
set "REGISTRO_OK=0"

REM ---- Logfile/titulo (antes: bloco if/else) ----
if "%SILENT%"=="1" goto :cfg_silent
set "LOGFILE="
title Instalador Zabbix Agent 2 - Inventario TI
color 0A
goto :cfg_fim
:cfg_silent
set "LOGFILE=%TEMP%\zabbix-install.log"
:cfg_fim

REM IP do servidor e DETECTADO automaticamente pelo detect-server.ps1 (DHCP-safe).
REM Se o admin quiser fixar, crie server-ip.txt ao lado deste bat.
set "ZBX_CONF_DIR=C:\Program Files\Zabbix Agent 2"
set "ZBX_EXE=%ZBX_CONF_DIR%\zabbix_agent2.exe"
set "SCRIPT_DIR=%~dp0"
set "ZBX_SCRIPT_DIR=%SCRIPT_DIR%"
REM Porta do painel: padrão 5903. server-port.txt permite 4598 (servidor .94).
set "ZBX_PORT=5903"
if exist "%SCRIPT_DIR%server-port.txt" for /f "usebackq delims=" %%P in ("%SCRIPT_DIR%server-port.txt") do set "ZBX_PORT=%%P"
REM remove espacos (inclusive finais) para nao quebrar a URL http://IP:PORTA/...
set "ZBX_PORT=%ZBX_PORT: =%"
REM Senha do Zabbix do servidor oficial .94.
REM zabbix-senha.txt permite sobrescrever sem editar o .bat.
set "ZBX_SENHA=zabbix"
if exist "%SCRIPT_DIR%zabbix-senha.txt" for /f "usebackq delims=" %%S in ("%SCRIPT_DIR%zabbix-senha.txt") do set "ZBX_SENHA=%%S"
set "ZBX_SENHA=%ZBX_SENHA: =%"
set "MSI_PATH=%SCRIPT_DIR%zabbix_agent2-7.0.31-windows-amd64-openssl.msi"
set "MSI_URL=https://cdn.zabbix.com/zabbix/binaries/stable/7.0/7.0.31/zabbix_agent2-7.0.31-windows-amd64-openssl.msi"
set "VBS_PATH=%SCRIPT_DIR%instalar-silencioso.vbs"

goto :main

:log
REM Fluxo com GOTO (sem bloco if/else): mensagens com PARENTESES, como
REM "(encoded)...", quebram o parse do cmd quando expandidas via %%~1 dentro
REM de um bloco "if ( ... )". No nivel de topo os parenteses sao texto puro.
if "%SILENT%"=="1" goto :log_silent
echo %~1
goto :eof
:log_silent
echo [%date% %time%] %~1 >> "%LOGFILE%"
goto :eof

:ehAdmin
REM Deteccao CONFIARVEL de admin (WindowsPrincipal). Sai com 0=admin, 1=nao-admin.
powershell -NoProfile -WindowStyle Hidden -Command "if ((New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 0 } else { exit 1 }"
exit /b %errorlevel%

:main

REM ---- Banner (antes: bloco if com parenteses no texto) ----
if "%SILENT%"=="1" goto :banner_fim
echo.
echo  ============================================================
echo   INSTALADOR UNICO - Zabbix Agent 2 + IP Adaptativo
echo   Host: %COMPUTERNAME%  (IP do servidor detectado automaticamente)
echo  ============================================================
echo.
:banner_fim

REM Deteccao CONFIARVEL de admin: WindowsPrincipal via PowerShell.
REM (evitamos "net session", que e instavel e pode retornar 0 sem admin)
call :ehAdmin
if errorlevel 1 goto :nao_admin
call :log "[OK] Administrador confirmado."
goto :admin_ok

:nao_admin
call :log "[ERRO] Execute como Administrador (botao direito -> Executar como administrador)"
if "%SILENT%"=="0" pause
exit /b 1

:admin_ok

REM ---- Detecta o IP do servidor UMA vez (vale para MSI, conf e validacao) ----
REM Ordem: INV_SERVER_IP (fixo) -> server-ip.txt via detect-server.ps1 -> 127.0.0.1
set "ZBX_SERVER="
if defined INV_SERVER_IP set "ZBX_SERVER=%INV_SERVER_IP%"
if defined ZBX_SERVER goto :ip_srv_pronto
for /f "usebackq delims=" %%I in (`powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%detect-server.ps1" 2^>nul ^| findstr /r "[0-9][0-9]*\.[0-9]"`) do if not defined ZBX_SERVER set "ZBX_SERVER=%%I"
:ip_srv_pronto
if not defined ZBX_SERVER set "ZBX_SERVER=127.0.0.1"
call :log "[INFO] Servidor detectado: %ZBX_SERVER%"

REM ---- Modo silencioso: se o PC ja esta saudavel, sai SEM reinstalar ----
REM A tarefa ZabbixAgent-SilentInstall roda este bat em TODO boot/logon.
REM Sem este trato, cada ligacao baixava o MSI (17.6 MB) e reinstalava tudo:
REM boot lento + RISCO real de DUAS instalacoes simultaneas (tarefa silenciosa
REM x instalacao manual) -> erro 1618/1603. So pula em modo silencioso e so
REM quando o servico esta rodando E o cadastro no painel esta confirmado.
if not "%SILENT%"=="1" goto :ja_instalado_fim
sc query "Zabbix Agent 2" | findstr /i "RUNNING" >nul 2>&1
if errorlevel 1 goto :ja_instalado_fim
REM Exit codes do PowerShell: 0=cadastrado | 1=painel respondeu mas o PC nao
REM esta la | 2=painel INACESSIVEL (rede/servidor fora). Antes qualquer codigo
REM != 0 caia em :ja_instalado_fim e o MSI era reinstalado A CADA BOOT com o
REM servidor desligado (boot lento + risco real de 1618/1603). Com a rede fora
REM reinstalando nao registraria nada - o auto-heal faz o auto-registro assim
REM que a rede voltar, entao aqui a postura certa e NAO reinstalar.
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$ok=$false; $alcancou=$false; try { $s=$null; $b=@{username='admin';senha='admin123'}|ConvertTo-Json -Compress; $null=Invoke-WebRequest -SessionVariable s -Uri ('http://%ZBX_SERVER%:%ZBX_PORT%/api/auth/login') -Method Post -ContentType 'application/json' -Body $b -TimeoutSec 8; $d=Invoke-RestMethod -WebSession $s -Uri ('http://%ZBX_SERVER%:%ZBX_PORT%/api/data') -TimeoutSec 8; $alcancou=$true; $ok=@($d.computadores | Where-Object {$_.nomePc -eq $env:COMPUTERNAME}).Count -gt 0 } catch { }; if($ok){exit 0}; if($alcancou){exit 1}; exit 2"
set "CHK_RC=%errorlevel%"
if "%CHK_RC%"=="0" goto :ja_instalado_ok
if "%CHK_RC%"=="2" goto :ja_instalado_sem_rede
goto :ja_instalado_fim
:ja_instalado_ok
call :log "[OK] Ja instalado e cadastrado - pulando reinstalacao da tarefa silenciosa."
exit /b 0
:ja_instalado_sem_rede
call :log "[INFO] Servidor do painel indisponivel agora - servico OK, sem reinstalar nada."
exit /b 0
:ja_instalado_fim

REM ---- Baixa o MSI oficial se faltar ----
REM (fluxo com goto: evita if/else aninhado que causa erro de parse no cmd)
if exist "%MSI_PATH%" goto :msi_presente
call :log "[INFO] Baixando MSI oficial do Zabbix (17.6 MB, aguarde)..."
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $ok=$false; for($i=1; $i -le 3; $i++){ try { Invoke-WebRequest -Uri '%MSI_URL%' -OutFile '%MSI_PATH%' -TimeoutSec 300 -ErrorAction Stop; $ok=$true; break } catch { if($i -lt 3){ Start-Sleep -Seconds 3 } } }; if(-not $ok){ exit 1 }; if((Get-Item -LiteralPath '%MSI_PATH%').Length -lt 1000000){ exit 1 }; exit 0"
if errorlevel 1 goto :msi_falhou
call :log "[OK] MSI baixado."
goto :msi_fim

:msi_falhou
call :log "[ERRO] Falha ao baixar o MSI. Verifique a internet."
if "%SILENT%"=="0" pause
exit /b 1

:msi_presente
call :log "[OK] MSI ja presente."

:msi_fim

REM ---- Instala via instalar-msi.ps1 (espera Installer + retry 1618/1603) ----
REM O .ps1 para o servico, mata o processo, apaga o servico, remove o diretorio,
REM desinstala o produto anterior (msiexec /x), espera o Windows Installer
REM ficar livre e tenta com SERVER / sem SERVER com retry para 1618.
if not exist "%SCRIPT_DIR%instalar-msi.ps1" goto :msi_ps_ausente
call :log "[INFO] Instalando Zabbix Agent 2 via instalar-msi.ps1 (SERVER=%ZBX_SERVER%)..."
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%instalar-msi.ps1" -MsiPath "%MSI_PATH%" -Server "%ZBX_SERVER%" -LogPath "%TEMP%\zabbix-install.log" -ConfDir "%ZBX_CONF_DIR%"
set "MSI_RC=%errorlevel%"
if "%MSI_RC%"=="0" goto :inst_ok
if "%MSI_RC%"=="3010" goto :inst_ok
goto :msi_erro

:msi_ps_ausente
call :log "[ERRO] instalar-msi.ps1 ausente na pasta do instalador."
if "%SILENT%"=="0" pause
exit /b 1

:msi_erro
call :log "[ERRO] Falha no MSI. Codigo %MSI_RC%. Log: %TEMP%\zabbix_msi.log"
REM Motivo TECNICO extraido do log verbose do proprio MSI pelo instalar-msi.ps1.
REM Sem isto o suporte teria que pedir %TEMP%\zabbix_msi.log em TODA visita.
if not exist "%TEMP%\zabbix-msi-motivo.txt" goto :msi_erro_sem_motivo
call :log "[ERRO] Motivo tecnico do MSI:"
for /f "usebackq delims=" %%L in ("%TEMP%\zabbix-msi-motivo.txt") do call :log "[ERRO]   %%L"
:msi_erro_sem_motivo
if "%SILENT%"=="0" pause
exit /b 1

:inst_ok
call :log "[OK] Instalacao concluida."
ping -n 4 127.0.0.1 >nul 2>&1

call :log "[INFO] Gravando configuracao do agente..."
REM ---- Grava conf + script PowerShell (gravar-config.ps1) ----
REM (antes usavamos -EncodedCommand com base64: excedia o limite de 8191 chars do cmd)
if not exist "%SCRIPT_DIR%gravar-config.ps1" goto :cfg_ausente
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%gravar-config.ps1" -Server %ZBX_SERVER%
if errorlevel 1 goto :cfg_falhou
goto :cfg_ok

:cfg_ausente
call :log "[ERRO] gravar-config.ps1 nao encontrado ao lado do instalador."
if "%SILENT%"=="0" pause
exit /b 1

:cfg_falhou
call :log "[ERRO] Falha ao gravar configuracao."
if "%SILENT%"=="0" pause
exit /b 1

:cfg_ok
call :log "[OK] Configuracao gravada (HostMetadata com IP real + auto-heal)."
REM le o IP do servidor que foi detectado e gravado no conf (para exibicao)
for /f "usebackq tokens=1,2 delims==" %%A in ("%ZBX_CONF_DIR%\zabbix_agent2.conf") do (
    if "%%A"=="Server" set "ZBX_SERVER=%%B"
)
if not defined ZBX_SERVER set "ZBX_SERVER=(detectado)"

REM ---- Auto-cadastro do PC no Inventario TI (dados REAIS do Windows) ----
REM O script descobre o servidor sozinho e preenche somente campos vazios,
REM preservando o que o suporte ja digitou na aba Computadores.
if not exist "%SCRIPT_DIR%registrar-pc.ps1" goto :registro_fim
call :log "[INFO] Cadastrando o PC no Inventario TI (servidor %ZBX_SERVER%:%ZBX_PORT%)..."
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%registrar-pc.ps1" -Servidor %ZBX_SERVER%
if errorlevel 1 goto :registro_retry
goto :registro_verificar
:registro_retry
call :log "[AVISO] Auto-cadastro falhou - tentando novamente em 5s."
ping -n 6 127.0.0.1 >nul 2>&1
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%registrar-pc.ps1" -Servidor %ZBX_SERVER%
if errorlevel 1 goto :registro_aviso
:registro_verificar
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "$sess=$null; $cred=@{username='admin';senha='admin123'}|ConvertTo-Json -Compress; $null=Invoke-WebRequest -SessionVariable sess -Uri ('http://%ZBX_SERVER%:%ZBX_PORT%/api/auth/login') -Method Post -ContentType 'application/json' -Body $cred -TimeoutSec 10; $d=Invoke-RestMethod -WebSession $sess -Uri ('http://%ZBX_SERVER%:%ZBX_PORT%/api/data') -TimeoutSec 15; $c=@($d.computadores | Where-Object {$_.nomePc -eq $env:COMPUTERNAME}); if($c.Count -gt 0){exit 0}else{exit 1}"
if errorlevel 1 goto :registro_aviso
set "REGISTRO_OK=1"
call :log "[OK] PC cadastrado e confirmado no painel: %COMPUTERNAME%"
goto :registro_fim
:registro_aviso
call :log "[ERRO] Auto-cadastro NAO confirmado no painel - veja %TEMP%\zabbix-registro-pc.log."
:registro_fim

REM ---- Atalhos na Area de Trabalho (abram painel sem depender de IP) ----
if not exist "%SCRIPT_DIR%CRIAR-ATALHOS.ps1" goto :atalhos_fim
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%CRIAR-ATALHOS.ps1"
if errorlevel 1 goto :atalhos_erro
call :log "[OK] Atalhos 'INVENTARIO TI' e 'ZABBIX' criados na Area de Trabalho."
goto :atalhos_fim

:atalhos_erro
call :log "[AVISO] Falha ao criar atalhos (veja CRIAR-ATALHOS.ps1). O painel abre ao final da instalacao."

:atalhos_fim

REM ---- Tarefas agendadas: AUTO-HEAL (boot + a cada 5 min) ----
REM Erro do schtasks AGORA e reportado de verdade (antes o :log dizia "criadas"
REM mesmo quando o schtasks falhava, porque estava dentro de bloco if).
set "HEAL_PATH=%SCRIPT_DIR%auto-heal.ps1"
if not exist "%HEAL_PATH%" goto :heal_ausente
schtasks /create /tn "ZabbixAgent-AutoHeal-Boot" /tr "wscript.exe \"%SCRIPT_DIR%EXECUTAR-BOOT.vbs\"" /sc onstart /ru SYSTEM /rl HIGHEST /f > "%TEMP%\zbx-schtasks.log" 2>&1
if errorlevel 1 goto :heal_erro
schtasks /create /tn "ZabbixAgent-AutoHeal-5min" /tr "wscript.exe \"%SCRIPT_DIR%EXECUTAR-AUTO-HEAL.vbs\"" /sc minute /mo 5 /ru SYSTEM /rl HIGHEST /f >> "%TEMP%\zbx-schtasks.log" 2>&1
if errorlevel 1 goto :heal_erro
call :log "[OK] Auto-heal ativo (boot + a cada 5 min): reinicia agente e corrige IP/config."
REM Evento de rede: dispara auto-heal quando conecta/desconecta (tudo oculto)
if not exist "%SCRIPT_DIR%registrar-tarefa-rede.ps1" goto :rede_fim
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%SCRIPT_DIR%registrar-tarefa-rede.ps1" >nul 2>&1
if errorlevel 1 goto :rede_aviso
call :log "[OK] Tarefa de rede ativa (registra eventos de conexao no painel)."
goto :rede_fim
:rede_aviso
call :log "[AVISO] Tarefa de rede nao registrada - eventos de conexao nao serao capturados."
:rede_fim
goto :heal_fim

:heal_erro
call :log "[ERRO] schtasks nao criou o auto-heal. Detalhe: %TEMP%\zbx-schtasks.log"
goto :heal_fim

:heal_ausente
call :log "[AVISO] auto-heal.ps1 ausente - autocorrecao desativada."

:heal_fim

REM ---- Tarefas agendadas: instalador silencioso no boot/logon (VBS) ----
if not exist "%VBS_PATH%" goto :vbs_fim
schtasks /create /tn "ZabbixAgent-SilentInstall" /tr "wscript.exe \"%VBS_PATH%\"" /sc onstart /ru SYSTEM /rl HIGHEST /f >> "%TEMP%\zbx-schtasks.log" 2>&1
if errorlevel 1 goto :vbs_erro
schtasks /create /tn "ZabbixAgent-SilentLogon" /tr "wscript.exe \"%VBS_PATH%\"" /sc onlogon /ru SYSTEM /rl HIGHEST /f >> "%TEMP%\zbx-schtasks.log" 2>&1
if errorlevel 1 goto :vbs_erro
call :log "[OK] Tarefas agendadas (boot + logon) criadas."
goto :vbs_fim

:vbs_erro
call :log "[AVISO] schtasks nao criou as tarefas do instalador silencioso. Detalhe: %TEMP%\zbx-schtasks.log"

:vbs_fim

REM ---- Inicia o servico ----
call :log "[INFO] (Re)iniciando servico Zabbix Agent 2..."
net stop "Zabbix Agent 2" >nul 2>&1
ping -n 3 127.0.0.1 >nul 2>&1
net start "Zabbix Agent 2" >nul 2>&1
ping -n 4 127.0.0.1 >nul 2>&1

sc query "Zabbix Agent 2" | findstr /i "RUNNING" >nul 2>&1
if errorlevel 1 goto :svc_erro
call :log "[OK] Servico Zabbix Agent 2 rodando."
goto :svc_fim

:svc_erro
call :log "[ERRO] Servico NAO esta rodando - nao concluir como sucesso."
if "%SILENT%"=="0" pause
exit /b 1

:svc_fim

REM ---- Validacao REAL de comunicacao (evita falso "Concluido") ----
call :log "[INFO] Validando agente (agent.ping + HostMetadata)..."
"%ZBX_EXE%" -c "%ZBX_CONF_DIR%\zabbix_agent2.conf" -t "agent.ping" 2>&1 | findstr /i "ZBX_NOTSUPPORTED" >nul
if errorlevel 1 goto :ping_ok
call :log "[ERRO] agent.ping NAO respondeu - agente nao funcional."
if "%SILENT%"=="0" pause
exit /b 1

:ping_ok
call :log "[OK] agent.ping responde."
REM IP adaptativo: HostMetadata estatico reescrito pelo auto-heal.
REM (antes validavamos -t inv.meta, mas o Agent 2 nao executa cmd.exe aqui)
findstr /i /c:"HostMetadata=inventario-ti" "%ZBX_CONF_DIR%\zabbix_agent2.conf" >nul 2>&1
if errorlevel 1 goto :meta_aviso
call :log "[OK] HostMetadata com IP adaptativo gravado (auto-heal atualiza em 5 min)."
goto :meta_fim

:meta_aviso
call :log "[AVISO] HostMetadata ausente - IP adaptativo pode nao funcionar."

:meta_fim

REM ---- Testa conectividade com o servidor Zabbix (porta 10051) ----
REM (fluxo com goto: %errorlevel% avaliado em tempo de execucao, nao no parse)
if not defined ZBX_SERVER goto :zbx_srv_indef
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "try { $c = New-Object Net.Sockets.TcpClient; $iar = $c.BeginConnect('%ZBX_SERVER%',10051,$null,$null); $ok = $iar.AsyncWaitHandle.WaitOne(3000); if ($ok) { exit 0 } else { exit 1 } } catch { exit 1 }"
if %errorlevel% equ 0 goto :zbx_10051_ok
call :log "[AVISO] Nao foi possivel contatar %ZBX_SERVER%:10051 - verifique rede/firewall."
goto :zbx_10051_fim

:zbx_10051_ok
call :log "[OK] Servidor Zabbix %ZBX_SERVER%:10051 alcancavel."
goto :zbx_10051_fim

:zbx_srv_indef
call :log "[AVISO] Servidor Zabbix indefinido - pulando teste 10051."

:zbx_10051_fim

REM ---- Monitoramento em tempo real: mostra os KPIs do PC no final ----
REM Dados REAIS lidos da propria aplicacao (sem senha, somente leitura).
call :log "[INFO] Consultando monitoramento em tempo real..."
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command "try { $pc='http://%ZBX_SERVER%:%ZBX_PORT%'; $sess=$null; $body=@{username='admin';senha='admin123'}|ConvertTo-Json -Compress; $null=Invoke-WebRequest -SessionVariable sess -Uri ($pc+'/api/auth/login') -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 10; $s=Invoke-RestMethod -WebSession $sess -Uri ($pc+'/api/monitor/sistema') -TimeoutSec 10; $z=Invoke-RestMethod -WebSession $sess -Uri ($pc+'/api/zabbix/resumo') -TimeoutSec 10; $pct=[char]37; $cpu=if($null -ne $s.cpu.usoPct){[string]$s.cpu.usoPct+$pct}else{'?'}; $ram=if($null -ne $s.memoria.usoPct){[string]$s.memoria.usoPct+$pct}else{'?'}; $dd=($s.disco.discos | Select-Object -First 1); $disco=if($dd -and $null -ne $dd.usoPct){[string]$dd.usoPct+$pct}else{'?'}; $ip=($s.rede | Select-Object -First 1).ip; Write-Output ('  PC: '+$s.hostname+'  IP: '+$ip); Write-Output ('  CPU: '+$cpu+'   RAM: '+$ram+'   Disco: '+$disco+'   Uptime: '+$s.uptime.uptimeHumano); Write-Output ('  Zabbix: '+$z.zabbix.disponiveis+' disponiveis / '+$z.zabbix.totalHosts+' hosts  |  '+$z.problemas.total+' problemas ('+$z.problemas.criticos+' criticos)'); Write-Output ('  Painel em tempo real: '+$pc+'/acesso-automatico.html') } catch { Write-Output ('  Monitoramento indisponivel: '+$_.Exception.Message) }"

if "%REGISTRO_OK%"=="1" goto :fim_log_ok
call :log "[FIM] FALHOU: PC nao cadastrado. Host=%COMPUTERNAME% Server=%ZBX_SERVER%"
goto :fim_log
:fim_log_ok
call :log "[FIM] Concluido. Host=%COMPUTERNAME% Server=%ZBX_SERVER%"
:fim_log

REM ---- Resumo / abertura do painel (antes: bloco if que quebrava e rodava
REM      "pause" mesmo em modo silencioso -> travava para sempre) ----
if "%SILENT%"=="1" goto :fim_silent
echo.
echo  ============================================================
if "%REGISTRO_OK%"=="1" goto :resumo_ok
echo   INSTALACAO FALHOU - PC NAO CADASTRADO NO PAINEL!
echo   Veja %TEMP%\zabbix-registro-pc.log e %TEMP%\zabbix-install.log
echo   O instalador de 1 clique abrira o motivo no Bloco de Notas.
echo  ============================================================
echo.
pause
exit /b 1
:resumo_ok
echo   INSTALACAO CONCLUIDA!
echo   Host: %COMPUTERNAME%  ^|  Servidor detectado: %ZBX_SERVER%
echo   Zabbix:  http://%ZBX_SERVER%:8081  (Admin / %ZBX_SENHA%)
echo   Inventario: http://%ZBX_SERVER%:%ZBX_PORT%  (admin / admin123)
echo  ============================================================
echo.
start "" "http://%ZBX_SERVER%:%ZBX_PORT%/acesso-automatico.html"
pause
:fim_silent

REM Codigo REAL: cadastro confirmado -> 0; sem cadastro -> 1 (FALHOU).
if "%REGISTRO_OK%"=="1" exit /b 0
call :log "[ERRO] PC NAO cadastrado no painel - instalacao NAO concluida."
exit /b 1
