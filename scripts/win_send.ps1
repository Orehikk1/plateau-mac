# Sends one file (the Eltima .spm, a saved Protokoll, a log) to the Mac
# receiver (scripts/mac_receiver.py). Also tests the link with -Test.
#
#   powershell -ExecutionPolicy Bypass -File win_send.ps1 -MacUrl http://MAC-IP:8765 -Token SECRET -Test
#   powershell -ExecutionPolicy Bypass -File win_send.ps1 -MacUrl http://MAC-IP:8765 -Token SECRET -Path "C:\...\session.spm"

param(
    [Parameter(Mandatory = $true)][string]$MacUrl,
    [Parameter(Mandatory = $true)][string]$Token,
    [string]$Path = "",
    [switch]$Test
)

$headers = @{ "X-Token" = $Token }
if ($Test) {
    $r = Invoke-WebRequest -Uri "$MacUrl/" -Headers $headers -UseBasicParsing -TimeoutSec 10
    Write-Host $r.Content
    exit 0
}
if (-not (Test-Path $Path)) { Write-Error "No file at $Path"; exit 1 }
$name = [System.Uri]::EscapeDataString((Split-Path $Path -Leaf))
Invoke-WebRequest -Uri "$MacUrl/$name" -Method Put -InFile $Path -Headers $headers `
    -ContentType "application/octet-stream" -UseBasicParsing -TimeoutSec 600 | Out-Null
Write-Host ("sent {0} ({1:N0} bytes)" -f (Split-Path $Path -Leaf), (Get-Item $Path).Length)
