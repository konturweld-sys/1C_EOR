[CmdletBinding()]
param(
    [string]$PublishDirectory = (Join-Path $PSScriptRoot "..\publish"),
    [string]$InstallDirectory = "$env:ProgramFiles\EOR\JcsService",
    [string]$LogDirectory = "$env:ProgramData\EOR\JcsService\Logs",
    [string]$ServiceName = "EOR.JcsService"
)

$ErrorActionPreference = "Stop"
$exe = Join-Path $PublishDirectory "EorJcsService.exe"
if (-not (Test-Path $exe)) { throw "Publish output not found. Run dotnet publish for win-x64 first." }

New-Item -ItemType Directory -Force -Path $InstallDirectory, $LogDirectory | Out-Null
$existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($existing -and $existing.Status -ne "Stopped") {
    Stop-Service -Name $ServiceName -Force
    $existing.WaitForStatus("Stopped", [TimeSpan]::FromSeconds(30))
}
Copy-Item -Path (Join-Path $PublishDirectory "*") -Destination $InstallDirectory -Recurse -Force

$identity = "NT SERVICE\$ServiceName"
icacls $InstallDirectory /inheritance:r /grant:r "SYSTEM:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "$($identity):(OI)(CI)RX" | Out-Null
icacls $LogDirectory /grant:r "$($identity):(OI)(CI)M" "SYSTEM:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" | Out-Null

if (-not (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)) {
    $binPath = '"' + (Join-Path $InstallDirectory "EorJcsService.exe") + '"'
    sc.exe create $ServiceName binPath= $binPath start= auto obj= ("NT SERVICE\" + $ServiceName) | Out-Null
}
sc.exe failure $ServiceName reset= 3600 actions= restart/1000/restart/5000/restart/15000 | Out-Null
sc.exe failureflag $ServiceName 1 | Out-Null
Start-Service -Name $ServiceName
(Get-Service -Name $ServiceName).WaitForStatus("Running", [TimeSpan]::FromSeconds(30))

$health = Invoke-RestMethod -Uri "http://127.0.0.1:5085/health" -TimeoutSec 5
if ($health.status -ne "Healthy") { throw "JCS service health check failed." }
Write-Host "EOR.JcsService installed and healthy."


