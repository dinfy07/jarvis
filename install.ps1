# Jarvis installer for Windows 10/11 (64-bit). Beta.
#   Install or update:
#     powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/dinfy07/jarvis/main/install.ps1 | iex"
#   Uninstall (removes the app, shortcuts, the Gemini key, settings and log):
#     powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dinfy07/jarvis/main/install.ps1))) -Uninstall"
param([switch]$Uninstall)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Repo = 'dinfy07/jarvis'
$Dir = Join-Path $env:LOCALAPPDATA 'Programs\Jarvis'
$StartMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Jarvis.lnk'
$Startup = Join-Path ([Environment]::GetFolderPath('Startup')) 'Jarvis.lnk'

function Step($t) { Write-Host "> $t" -ForegroundColor Cyan }
function Fail($t) { Write-Host "x $t" -ForegroundColor Red; exit 1 }

function Stop-Jarvis {
    Get-Process -Name Jarvis -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Dir, 'OrdinalIgnoreCase') } |
        ForEach-Object { $_.Kill(); $_.WaitForExit(5000) | Out-Null }
}

function New-Shortcut($Path, $Target) {
    $shell = New-Object -ComObject WScript.Shell
    $s = $shell.CreateShortcut($Path)
    $s.TargetPath = $Target
    $s.WorkingDirectory = Split-Path $Target
    $s.Description = 'Jarvis voice assistant'
    $s.Save()
}

if (-not [Environment]::Is64BitOperatingSystem) { Fail 'Jarvis needs 64-bit Windows 10 or 11.' }
if ([Environment]::OSVersion.Version.Build -lt 17763) { Fail 'Jarvis needs Windows 10 version 1809 or newer.' }

if ($Uninstall) {
    Step 'Removing Jarvis'
    Stop-Jarvis
    Remove-Item -Recurse -Force $Dir -ErrorAction SilentlyContinue
    Remove-Item -Force $StartMenu, $Startup -ErrorAction SilentlyContinue
    cmdkey /delete:jarvis.gemini-api-key 2>$null | Out-Null
    Remove-Item -Recurse -Force (Join-Path $env:APPDATA 'Jarvis'), (Join-Path $env:LOCALAPPDATA 'Jarvis') -ErrorAction SilentlyContinue
    Write-Host 'Done. Jarvis, its shortcuts, Gemini key, settings and log are removed.'
    exit 0
}

$work = Join-Path ([IO.Path]::GetTempPath()) ('jarvis-install-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null
try {
    Step 'Downloading Jarvis for Windows from GitHub Releases'
    $base = "https://github.com/$Repo/releases/latest/download"
    $zip = Join-Path $work 'Jarvis-Windows.zip'
    try {
        Invoke-WebRequest -UseBasicParsing "$base/Jarvis-Windows.zip" -OutFile $zip
        $sumFile = Join-Path $work 'Jarvis-Windows.zip.sha256'
        Invoke-WebRequest -UseBasicParsing "$base/Jarvis-Windows.zip.sha256" -OutFile $sumFile
        $want = ((Get-Content -Raw $sumFile).Trim() -split '\s+')[0].ToLower()
    } catch { Fail "Download failed: $($_.Exception.Message)" }
    $have = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
    if (-not $want -or $want -ne $have) { Fail 'Checksum mismatch, the download is damaged. Try again.' }

    Step "Installing to $Dir"
    Stop-Jarvis
    if (Test-Path $Dir) { Remove-Item -Recurse -Force $Dir }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    Expand-Archive -Path $zip -DestinationPath $Dir -Force
    Get-ChildItem $Dir -Recurse -File | Unblock-File
    $exe = Join-Path $Dir 'Jarvis.exe'
    if (-not (Test-Path $exe)) { Fail 'Jarvis.exe is missing in the download.' }

    Step 'Adding Start menu and startup shortcuts'
    New-Shortcut $StartMenu $exe
    New-Shortcut $Startup $exe

    Step 'Starting Jarvis'
    Start-Process $exe
    Write-Host ''
    Write-Host 'Jarvis is installed. Paste your Gemini key in the window that opens, then press Ctrl+Alt+J and speak.' -ForegroundColor Green
    Write-Host 'The orb is at the top of the screen; the tray icon has the menu.'
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}
