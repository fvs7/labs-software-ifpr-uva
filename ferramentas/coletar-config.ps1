<#
.SYNOPSIS
  Coleta a configuração da máquina-modelo de um laboratório (Windows) para o painel.

.DESCRIPTION
  Gera maquinas\<lab>.json com hardware, disco e programas instalados (com tamanho).
  Depois é só subir o arquivo para a pasta maquinas/ do repositório
  (GitHub: Add file -> Upload files) que o painel se atualiza sozinho.

  Rode como Administrador na máquina-modelo, de preferência logo depois de
  regravar a imagem (estado "limpo" do laboratório).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\coletar-config.ps1 -Lab lab1
#>
param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^lab\d+$')]
  [string]$Lab,
  [string]$Saida = (Join-Path (Get-Location) "$Lab.json"),
  [switch]$SemPerfis   # pula a medição de C:\Users (pode demorar em máquina com muitos perfis)
)

$ErrorActionPreference = 'SilentlyContinue'
$GB = 1GB

Write-Host "Coletando configuração para $Lab ..."

$os   = Get-CimInstance Win32_OperatingSystem
$cs   = Get-CimInstance Win32_ComputerSystem
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$bios = Get-CimInstance Win32_BIOS
$volC = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"

# Disco físico onde está o C: (tipo SSD/HDD e tamanho bruto)
$fisico = $null
try {
  $part = Get-Partition -DriveLetter C
  $pd = Get-PhysicalDisk | Where-Object { $_.DeviceId -eq [string]$part.DiskNumber }
  if ($pd) {
    $fisico = [ordered]@{
      modelo   = ($pd.FriendlyName).Trim()
      tipo     = [string]$pd.MediaType          # SSD | HDD | Unspecified
      barramento = [string]$pd.BusType          # NVMe | SATA ...
      total_gb = [math]::Round($pd.Size / $GB, 1)
    }
  }
} catch {}

# Tamanho dos perfis (C:\Users)
$perfisGB = $null
if (-not $SemPerfis) {
  Write-Host "  medindo C:\Users (pode levar alguns minutos)..."
  $soma = (Get-ChildItem 'C:\Users' -Recurse -Force -File -ErrorAction SilentlyContinue |
           Measure-Object -Property Length -Sum).Sum
  $perfisGB = [math]::Round($soma / $GB, 1)
}

# Programas instalados (máquina toda + 32 bits). Ignora componentes de sistema e atualizações.
$chaves = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$programas = Get-ItemProperty $chaves |
  Where-Object {
    $_.DisplayName -and
    $_.SystemComponent -ne 1 -and
    -not $_.ParentKeyName -and
    $_.ReleaseType -notmatch 'Update|Hotfix' -and
    $_.DisplayName -notmatch '^(Microsoft Visual C\+\+|Microsoft \.NET|Update for|Security Update|KB\d)'
  } |
  ForEach-Object {
    [ordered]@{
      nome       = $_.DisplayName.Trim()
      versao     = [string]$_.DisplayVersion
      fabricante = [string]$_.Publisher
      tamanho_mb = if ($_.EstimatedSize) { [math]::Round($_.EstimatedSize / 1024) } else { $null }
    }
  } |
  Sort-Object { $_.nome } -Unique

# Apps da Microsoft Store instalados para todos (ex.: GeoGebra via Store)
$appx = Get-AppxProvisionedPackage -Online |
  Where-Object { $_.DisplayName -notmatch '^Microsoft\.(Windows|VCLibs|NET|UI|Services|Xbox|Gaming|Bing|Zune|People|YourPhone|Getstarted|MicrosoftEdge|Sticky|Paint|Screen|Store|Desktop|HEIF|HEVC|VP9|Webp|WebMedia|RawImage|Av1|Messaging|549981C3F5F10|Todos|PowerAutomate|SecHealth|Wallet|Outlook|Copilot|MPEG2|ApplicationCompat|LanguageExperience|OneDrive)' } |
  ForEach-Object { [ordered]@{ nome = $_.DisplayName; versao = [string]$_.Version; fabricante = 'Microsoft Store'; tamanho_mb = $null } }

$dados = [ordered]@{
  lab         = $Lab
  coletado_em = (Get-Date).ToString('yyyy-MM-dd HH:mm')
  hostname    = $env:COMPUTERNAME
  so          = [ordered]@{
    tipo      = 'windows'
    descricao = "$($os.Caption) $($os.DisplayVersion)".Trim()
    versao    = $os.Version
    build     = $os.BuildNumber
  }
  hardware    = [ordered]@{
    fabricante = ($cs.Manufacturer).Trim()
    modelo     = ($cs.Model).Trim()
    serie      = ($bios.SerialNumber).Trim()
    cpu        = ($cpu.Name -replace '\s+', ' ').Trim()
    nucleos    = $cpu.NumberOfCores
    threads    = $cpu.NumberOfLogicalProcessors
    ram_gb     = [math]::Round($cs.TotalPhysicalMemory / $GB)
  }
  disco       = [ordered]@{
    total_gb  = [math]::Round($volC.Size / $GB, 1)
    usado_gb  = [math]::Round(($volC.Size - $volC.FreeSpace) / $GB, 1)
    livre_gb  = [math]::Round($volC.FreeSpace / $GB, 1)
    perfis_gb = $perfisGB
    fisico    = $fisico
  }
  programas   = @($programas) + @($appx)
}

$json = $dados | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText($Saida, $json, (New-Object System.Text.UTF8Encoding($false)))

Write-Host ""
Write-Host ("  {0}  |  {1}  |  {2} GB RAM" -f $dados.hardware.modelo, $dados.hardware.cpu, $dados.hardware.ram_gb)
Write-Host ("  C: {0} GB  usado {1} GB  livre {2} GB  |  {3} programas" -f $dados.disco.total_gb, $dados.disco.usado_gb, $dados.disco.livre_gb, $dados.programas.Count)
Write-Host ""
Write-Host "Arquivo gerado: $Saida"
Write-Host "Suba para a pasta maquinas/ do repositório (GitHub: Add file -> Upload files)."
