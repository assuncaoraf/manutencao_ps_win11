# ==============================================================================
# MANUTENCAO AVANCADA PROFISSIONAL
# Versao 5.9 - Execucao manual com controles mensais e logs estruturados
# ==============================================================================

param(
    [string]$LogFileParam   = "",
    [string]$StartTimeParam = "",
    [switch]$ForceMonthly         # Opcional: forca etapas mensais manualmente
)

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding              = [System.Text.Encoding]::UTF8

$ErrorActionPreference = 'Continue'
$WarningPreference     = 'SilentlyContinue'

trap {
    $msg = "[ERRO NAO TRATADO] $($_.Exception.Message) | Linha: $($_.InvocationInfo.ScriptLineNumber)"
    Write-Host $msg -ForegroundColor Red
    if ($script:LogWriter) {
        try {
            $script:LogWriter.WriteLine($msg)
            $script:LogWriter.Flush()
        }
        catch { }
    }
    continue
}

$scriptVersion = "5.9"
$BaseFolder    = "C:\Manutencao"
$LogFolder     = "$BaseFolder\Logs"
$ptBR          = [cultureinfo]::GetCultureInfo("pt-BR")

New-Item -ItemType Directory -Force -Path $LogFolder | Out-Null

if ($LogFileParam -ne "" -and (Test-Path -LiteralPath $LogFileParam)) {
    $LogFile = $LogFileParam
}
else {
    $LogFile = "$LogFolder\manutencao_$(Get-Date -Format 'dd-MM-yyyy_HH-mm-ss').log"
}

$script:LogWriter = [System.IO.StreamWriter]::new(
    $LogFile,
    $true,
    [System.Text.UTF8Encoding]::new($false)
)

$WingetDateFile = "$BaseFolder\last_winget_run.txt"
$CleanFile      = "$BaseFolder\last_cleanmgr_run.txt"
$DismFile       = "$BaseFolder\last_dism_run.txt"
$SfcFile        = "$BaseFolder\last_sfc_run.txt"

$ResumoEtapas = [System.Collections.Generic.List[string]]::new()

# ==============================================================================
# LOG E FORMATACAO
# ==============================================================================

function Log {
    param([string]$msg)

    $time = Get-Date -Format "dd/MM/yyyy HH:mm:ss"
    $line = "[$time][INFO] $msg"

    Write-Host $line
    $script:LogWriter.WriteLine($line)
    $script:LogWriter.Flush()
}

function LogCMD {
    param([string]$msg)

    $script:LogWriter.WriteLine($msg)
    $script:LogWriter.Flush()
}

function Format-Size {
    param([double]$Bytes)

    $abs = [math]::Abs($Bytes)
    if ($abs -ge 1GB) {
        [string]::Format($ptBR, "{0:N2} GB", ($Bytes / 1GB))
    }
    else {
        [string]::Format($ptBR, "{0:N1} MB", ($Bytes / 1MB))
    }
}

# ==============================================================================
# ADMIN E CONTROLE MENSAL
# ==============================================================================

function Test-Admin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
}

function Elevate-Admin {
    Log "Elevando script para modo ADMIN..."
    $script:LogWriter.Close()

    $startIso = $startTime.ToString("o")
    $argList  = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -LogFileParam `"$LogFile`" -StartTimeParam `"$startIso`""
    if ($ForceMonthly) {
        $argList += " -ForceMonthly"
    }

    Start-Process powershell -ArgumentList $argList -Verb RunAs
    exit
}

function ShouldRunMonthly {
    param([string]$file)

    if ($ForceMonthly) { return $true }
    if (!(Test-Path -LiteralPath $file)) { return $true }

    try {
        $content = (Get-Content -LiteralPath $file -Raw).Trim()
        $lastRun = [datetime]::ParseExact($content, "yyyy-MM-dd", $null)
        return ((Get-Date) - $lastRun).TotalDays -ge 30
    }
    catch {
        Log "Arquivo de controle invalido ($file), forcando execucao."
        return $true
    }
}

function MarkRun {
    param([string]$file)
    Get-Date -Format "yyyy-MM-dd" | Out-File -FilePath $file -Force -Encoding ascii
}

# ==============================================================================
# BARRA DE PROGRESSO INLINE E EXECUCAO NATIVA
# ==============================================================================

function Show-ProgressBar {
    param(
        [int]   $Percent,
        [string]$Label,
        [string]$Status   = "",
        [string]$Elapsed  = "",
        [string]$ExitCode = ""
    )

    $safePct  = [int][math]::Max(0, [math]::Min(100, $Percent))
    $barWidth = 30
    $filled   = [int][math]::Max(0, [math]::Min($barWidth, [math]::Round($barWidth * $safePct / 100)))
    $empty    = [int][math]::Max(0, ($barWidth - $filled))

    if ($Status -eq "") {
        $bar    = ('#' * $filled) + ('-' * $empty)
        $suffix = if ($Elapsed -ne "") { "  $Elapsed" } else { "      " }
        $line   = "`r  $Label  [$bar] $safePct%$suffix  "
        Write-Host $line -NoNewline -ForegroundColor Cyan
    }
    elseif ($Status -eq "OK") {
        $clear = "`r" + (" " * 110) + "`r"
        Write-Host $clear -NoNewline
        $time  = Get-Date -Format "dd/MM/yyyy HH:mm:ss"
        $total = if ($Elapsed -ne "") { "  [$Elapsed]" } else { "" }
        Write-Host "  [$time][INFO] $Label  [" -NoNewline
        Write-Host ('#' * $barWidth) -NoNewline -ForegroundColor Green
        Write-Host "] 100% - Concluido$total" -ForegroundColor Green
    }
    else {
        $clear = "`r" + (" " * 110) + "`r"
        Write-Host $clear -NoNewline
        $time = Get-Date -Format "dd/MM/yyyy HH:mm:ss"
        $codeLabel = if ($ExitCode -ne "") { $ExitCode } else { "$Percent" }
        Write-Host "  [$time][INFO] $Label  [" -NoNewline
        Write-Host ('!' * $barWidth) -NoNewline -ForegroundColor Red
        Write-Host "] ERRO (codigo: $codeLabel)" -ForegroundColor Red
    }
}

function Run-CaptureOutput {
    param(
        [string]  $Executable,
        [string[]]$Arguments,
        [string]  $Activity,
        [string]  $ControlFile = ""
    )

    Log "Iniciando : $Activity"
    $proc = Start-Process `
        -FilePath      $Executable `
        -ArgumentList  $Arguments `
        -WindowStyle   Hidden `
        -PassThru

    $pct                  = 0
    $stopwatch            = [System.Diagnostics.Stopwatch]::StartNew()
    $warningBackup        = $WarningPreference
    $WarningPreference    = 'SilentlyContinue'

    while (!$proc.WaitForExit(1000)) {
        $pct = [math]::Min(95, ($pct + 2))
        $e   = $stopwatch.Elapsed
        $el  = "{0:D2}:{1:D2}:{2:D2}" -f $e.Hours, $e.Minutes, $e.Seconds
        Show-ProgressBar -Percent $pct -Label $Activity -Elapsed $el
    }

    $WarningPreference = $warningBackup
    $stopwatch.Stop()

    $exitCode = $proc.ExitCode
    $proc.Dispose()

    $e        = $stopwatch.Elapsed
    $totalStr = "{0:D2}:{1:D2}:{2:D2}" -f $e.Hours, $e.Minutes, $e.Seconds

    switch -Wildcard ($Executable) {
        "*sfc*" {
            $cbsLog = "C:\Windows\Logs\CBS\CBS.log"
            if (Test-Path -LiteralPath $cbsLog) {
                LogCMD "--- Extrato CBS.log (SFC) ---"
                Get-Content -LiteralPath $cbsLog -Tail 120 -Encoding UTF8 -ErrorAction SilentlyContinue |
                    Where-Object {
                        $_ -match '\[SR\]' -and
                        $_ -notmatch 'Verifying \d+ components' -and
                        $_ -notmatch 'Beginning Verify and Repair transaction' -and
                        $_ -notmatch 'Verify complete'
                    } |
                    ForEach-Object { LogCMD $_ }
            }
        }
        "*dism*" {
            $dismLog = "C:\Windows\Logs\DISM\dism.log"
            if (Test-Path -LiteralPath $dismLog) {
                $dismLines = Get-Content -LiteralPath $dismLog -Tail 40 -Encoding UTF8 -ErrorAction SilentlyContinue |
                    Where-Object {
                        $_ -match 'Error|Warning|Cleanup|component|succeed|fail|Reboot' -and
                        $_ -notmatch 'Initialized Panther' -and
                        $_ -notmatch 'Shim considered'
                    }
                if ($dismLines) {
                    LogCMD "--- Extrato dism.log ---"
                    $dismLines | ForEach-Object { LogCMD $_ }
                }
                else {
                    LogCMD "--- DISM: nenhum componente para limpar nesta execucao ---"
                }
            }
        }
    }

    if ($ControlFile -ne "") {
        MarkRun $ControlFile
    }

    if ($exitCode -eq 0) {
        Show-ProgressBar -Percent 100 -Label $Activity -Status "OK" -Elapsed $totalStr
        Log "Concluido : $Activity -- tempo: $totalStr"
        $script:ResumoEtapas.Add("$Activity : OK ($totalStr)")
    }
    else {
        Show-ProgressBar -Percent 100 -Label $Activity -Status "ERRO" -Elapsed $totalStr -ExitCode "$exitCode"
        Log "Encerrado : $Activity -- codigo: $exitCode -- tempo: $totalStr"
        $script:ResumoEtapas.Add("$Activity : ERRO $exitCode ($totalStr)")
    }
}

# ==============================================================================
# INICIO E COLETA DE METRICAS INICIAIS
# ==============================================================================

$drive = Get-PSDrive C

if ($StartTimeParam -ne "") {
    try   { $startTime = [datetime]::Parse($StartTimeParam) }
    catch { $startTime = Get-Date }
    Log "Sessao elevada iniciada -- continuando execucao como ADMIN"
}
else {
    $sysUsuario  = $env:USERNAME
    $sysPC       = $env:COMPUTERNAME
    $sysOS       = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $sysNomeOS   = if ($sysOS) { $sysOS.Caption } else { "Desconhecido" }
    $sysVersaoOS = if ($sysOS) { "$($sysOS.Version) (Build $($sysOS.BuildNumber))" } else { "Desconhecido" }
    $startTime   = Get-Date

    Log "================================================="
    Log "MANUTENCAO AVANCADA PROFISSIONAL V$scriptVersion"
    Log "Inicio    : $($startTime.ToString('dd/MM/yyyy HH:mm:ss'))"
    Log "Usuario   : $sysUsuario"
    Log "Computador: $sysPC"
    Log "SO        : $sysNomeOS"
    Log "Versao SO : $sysVersaoOS"
    Log "================================================="
    Log "Espaco ocupado antes: $(Format-Size $drive.Used)"
}

# ==============================================================================
# WINGET (USUARIO COMUM) - MENSAL
# ==============================================================================

if ($StartTimeParam -eq "") {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        if (ShouldRunMonthly $WingetDateFile) {
            Log "============================================="
            Log "INICIO PROCESSO WINGET"
            Log "============================================="

            $bloco  = [char]0x2588
            $mbloco = [char]0x2592
            $WingetFilter = {
                $_ -notmatch '^\s*[-\\|/]\s*$' -and
                $_ -notmatch "^[\s$bloco$mbloco]+\d" -and
                $_.Trim() -ne ''
            }

            Log "Atualizando fontes do winget..."
            winget source update 2>&1 | Where-Object $WingetFilter | ForEach-Object { LogCMD $_ }

            Log "Verificando pacotes fixados (pinned)..."
            $PinnedPackages = @()

            try {
                $PinnedRaw  = winget pin list --output json 2>$null
                if ($LASTEXITCODE -eq 0 -and $PinnedRaw) {
                    $PinnedData = $PinnedRaw | ConvertFrom-Json -ErrorAction Stop
                    $PinnedPackages = @(
                        if     ($PinnedData.Data) { $PinnedData.Data }
                        elseif ($PinnedData)       { $PinnedData }
                    )
                }
                else {
                    throw "JSON indisponivel"
                }
            }
            catch {
                $textPins = winget pin list 2>$null | Where-Object {
                    $_ -and ($_ -notmatch '^\s*-+\s*$') -and ($_ -notmatch '^\s*(Nome|Name)\s+')
                }
                foreach ($line in $textPins) {
                    $parts = ($line -split '\s{2,}')
                    if ($parts.Count -ge 2) {
                        $PinnedPackages += [PSCustomObject]@{
                            PackageName       = $parts[0].Trim()
                            PackageIdentifier = $parts[1].Trim()
                            InstalledVersion  = if ($parts.Count -ge 3) { $parts[2].Trim() } else { "?" }
                        }
                    }
                }
            }

            if ($PinnedPackages.Count -gt 0) {
                foreach ($pkg in $PinnedPackages) {
                    $Name    = $pkg.PackageName
                    $Id      = $pkg.PackageIdentifier
                    $Version = $pkg.InstalledVersion
                    Log "Pacote fixado: $Name ($Id) - Versao $Version"

                    $resp = Read-Host "Deseja remover o pin e atualizar este pacote? (s/N)"
                    if ($resp -match '^(s|S)$') {
                        Log "Removendo pin de: $Id"
                        winget pin remove --id $Id --force 2>&1 | ForEach-Object { LogCMD $_ }

                        Log "Atualizando $Id..."
                        winget upgrade --id $Id `
                            --accept-package-agreements `
                            --accept-source-agreements `
                            --nowarn 2>&1 | Where-Object $WingetFilter | ForEach-Object { LogCMD $_ }
                    }
                    else {
                        Log "Mantendo pin para: $Id"
                    }
                }
            }
            else {
                Log "Nenhum pacote fixado encontrado."
            }

            Log "Executando winget upgrade --all --include-unknown..."
            winget upgrade --all `
                --include-unknown `
                --accept-package-agreements `
                --accept-source-agreements 2>&1 | Where-Object $WingetFilter | ForEach-Object { LogCMD $_ }

            MarkRun $WingetDateFile
            $script:ResumoEtapas.Add("Winget : Concluido (mensal)")
            Log "FIM PROCESSO WINGET"
        }
        else {
            Log "Winget ja executado nos ultimos 30 dias. Pulando."
            $script:ResumoEtapas.Add("Winget : Pulado (<30 dias)")
        }
    }
    else {
        Log "Winget nao encontrado no sistema."
        $script:ResumoEtapas.Add("Winget : Nao encontrado")
    }
}

# ==============================================================================
# ELEVAR PARA ADMIN
# ==============================================================================

if (!(Test-Admin)) {
    Log "Modo usuario detectado - solicitando elevacao para ADMIN..."
    Elevate-Admin
}

Log "Modo ADMIN confirmado."

# ==============================================================================
# LIMPEZA PROFUNDA E MANUTENCAO DE SISTEMA
# ==============================================================================

Log "Limpando TEMP e Recent de todos os usuarios..."
Get-ChildItem "C:\Users" -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    foreach ($sub in @("AppData\Local\Temp", "AppData\Roaming\Microsoft\Windows\Recent")) {
        $target = Join-Path $_.FullName $sub
        if (Test-Path -LiteralPath $target) {
            Log "  Limpando: $target"
            Get-ChildItem -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue |
                Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
        }
    }
}

Log "Limpando C:\Windows\Temp..."
Get-ChildItem -LiteralPath "C:\Windows\Temp" -Recurse -Force -ErrorAction SilentlyContinue |
    Remove-Item -Force -Recurse -ErrorAction SilentlyContinue

$PrefetchPath  = "C:\Windows\Prefetch"
$PrefetchBytes = (Get-ChildItem -LiteralPath $PrefetchPath -Recurse -Force -ErrorAction SilentlyContinue |
    Measure-Object -Property Length -Sum).Sum
$PrefetchMB    = [math]::Round(($PrefetchBytes / 1MB), 1)

if ($PrefetchMB -ge 100) {
    Log "Prefetch ocupa $PrefetchMB MB -- limpando..."
    Get-ChildItem -LiteralPath $PrefetchPath -Recurse -Force -ErrorAction SilentlyContinue |
        Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
}
else {
    Log "Prefetch ocupa $PrefetchMB MB -- abaixo de 100 MB, pulando limpeza."
}

Log "Limpando Lixeira..."
Clear-RecycleBin -Force -ErrorAction SilentlyContinue | Out-Null

Log "Limpando cache do Windows Update e Delivery Optimization..."
$wuServices = @("wuauserv", "bits", "cryptsvc", "DoSvc")
$runningSvc = foreach ($s in $wuServices) {
    $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') {
        $s
        Stop-Service -Name $s -Force -ErrorAction SilentlyContinue
    }
}
Start-Sleep -Seconds 3

foreach ($cacheDir in @(
    "C:\Windows\SoftwareDistribution\Download",
    "C:\Windows\System32\catroot2",
    "C:\Windows\SoftwareDistribution\DeliveryOptimization"
)) {
    if (Test-Path -LiteralPath $cacheDir) {
        Get-ChildItem -LiteralPath $cacheDir -Recurse -Force -ErrorAction SilentlyContinue |
            Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
    }
}

foreach ($s in $runningSvc) {
    Start-Service -Name $s -ErrorAction SilentlyContinue
}

$script:ResumoEtapas.Add("Limpeza profunda : Concluida")

if (ShouldRunMonthly $CleanFile) {
    Log "Executando limpeza mensal de sistema..."
    $monthlyTargets = @(
        "$env:LOCALAPPDATA\Microsoft\Windows\Fonts",
        "$env:LOCALAPPDATA\Microsoft\Windows\WER",
        "$env:ProgramData\Microsoft\Windows\WER\ReportQueue",
        "$env:ProgramData\Microsoft\Windows\WER\ReportArchive",
        "C:\Windows\Logs\WindowsUpdate",
        "$env:LOCALAPPDATA\D3DSCache",
        "C:\Windows\Minidump",
        "C:\Windows\MEMORY.DMP",
        "C:\Windows\Temp"
    )

    $thumb = "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
    if (Test-Path -LiteralPath $thumb) {
        Get-ChildItem -LiteralPath $thumb -Filter "thumbcache_*.db" -Force -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }

    foreach ($p in $monthlyTargets) {
        if (Test-Path -LiteralPath $p) {
            Get-ChildItem -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue |
                Remove-Item -Force -Recurse -ErrorAction SilentlyContinue
        }
    }

    MarkRun $CleanFile
    $script:ResumoEtapas.Add("Limpeza mensal : Concluida")
}
else {
    Log "Limpeza mensal ja executada nos ultimos 30 dias. Pulando."
    $script:ResumoEtapas.Add("Limpeza mensal : Pulada (<30 dias)")
}

if (ShouldRunMonthly $DismFile) {
    Run-CaptureOutput `
        -Executable  "dism.exe" `
        -Arguments   @("/Online", "/Cleanup-Image", "/StartComponentCleanup") `
        -Activity    "DISM Cleanup" `
        -ControlFile $DismFile
}
else {
    Log "DISM executado nos ultimos 30 dias. Pulando."
    $script:ResumoEtapas.Add("DISM Cleanup : Pulado (<30 dias)")
}

if (ShouldRunMonthly $SfcFile) {
    Run-CaptureOutput `
        -Executable  "sfc.exe" `
        -Arguments   @("/scannow") `
        -Activity    "SFC Verificacao de Integridade" `
        -ControlFile $SfcFile
}
else {
    Log "SFC executado nos ultimos 30 dias. Pulando."
    $script:ResumoEtapas.Add("SFC Scan : Pulado (<30 dias)")
}

Run-CaptureOutput `
    -Executable "chkdsk.exe" `
    -Arguments  @("C:", "/scan") `
    -Activity   "CHKDSK Analise Online"

# ==============================================================================
# OTIMIZACAO DE DISCO E SAUDE SMART
# ==============================================================================

Log "Otimizando disco C:..."
if (Get-Volume -DriveLetter C -ErrorAction SilentlyContinue) {
    try {
        $diskNumber = Get-Partition -DriveLetter C -ErrorAction Stop | Select-Object -ExpandProperty DiskNumber
        $diskMedia  = Get-PhysicalDisk -ErrorAction Stop |
                      Where-Object { $_.DeviceId -eq $diskNumber } |
                      Select-Object -ExpandProperty MediaType

        if ($diskMedia -eq "SSD") { Log "  SSD detectado -- executando TRIM" }
        elseif ($diskMedia -eq "HDD") { Log "  HDD detectado -- executando desfragmentacao" }
        else { Log "  Tipo de disco nao identificado -- executando otimizacao padrao" }

        Optimize-Volume -DriveLetter C -ErrorAction Stop | Out-Null
        Log "  Otimizacao de disco concluida."
        $script:ResumoEtapas.Add("Otimizacao C: : OK")
    }
    catch {
        Log "  Falha ao otimizar disco: $($_.Exception.Message)"
        $script:ResumoEtapas.Add("Otimizacao C: : ERRO")
    }
}

Log "Verificando saude dos discos fisicos..."
$discos = Get-PhysicalDisk -ErrorAction SilentlyContinue
if ($discos) {
    $discos | Where-Object { $_.MediaType -ne 'Unspecified' } | ForEach-Object {
        Log "  Disco : $($_.FriendlyName) | Tipo: $($_.MediaType) | Saude: $($_.HealthStatus) | Status: $($_.OperationalStatus)"
    }
    $discos | Where-Object { $_.MediaType -eq 'Unspecified' } | ForEach-Object {
        Log "  Removivel ignorado: $($_.FriendlyName)"
    }
}

# ==============================================================================
# RESULTADO FINAL
# ==============================================================================

$driveAfter  = Get-PSDrive C
$usedAfter   = $driveAfter.Used
$freeBytes   = $driveAfter.Free
$beforeBytes = if ($StartTimeParam -eq "") { $drive.Used } else { $usedAfter }
$freedBytes  = $beforeBytes - $usedAfter

$beforeLabel = Format-Size $beforeBytes
$afterLabel  = Format-Size $usedAfter
$freeLabel   = Format-Size $freeBytes
$freedLabel  = if ($freedBytes -le 0) { "0,0 MB" } else { Format-Size $freedBytes }
$duration    = (Get-Date) - $startTime

Log "======================================="
Log "ESPACO ANTES : $beforeLabel"
Log "ESPACO DEPOIS: $afterLabel"
Log "LIBERADO     : $freedLabel"
Log "ESPACO LIVRE : $freeLabel"
Log ("Duracao total: " + $duration.ToString("hh\:mm\:ss"))
Log "--- RESUMO DAS ETAPAS ---"
foreach ($item in $script:ResumoEtapas) {
    Log "  * $item"
}
Log "Log salvo em : $LogFile"
Log "======================================="
Log "MANUTENCAO FINALIZADA COM SUCESSO"
Log "======================================="

$script:LogWriter.Close()