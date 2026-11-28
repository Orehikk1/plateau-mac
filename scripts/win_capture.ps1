# Screenshot logger for the SL-SS-GUI side-by-side session.
# Takes a full-screen screenshot every N seconds, named by local time, so each
# picture can be matched to the serial frames Eltima records at the same moment.
# Does not touch COM3. Stop with Ctrl+C.
#
# With -MacUrl and -Token, each screenshot is also sent to the Mac receiver
# (scripts/mac_receiver.py) as soon as it is taken. A failed send is logged and
# retried with the next screenshot; the local copy is always kept.
#
#   powershell -ExecutionPolicy Bypass -File win_capture.ps1
#   powershell -ExecutionPolicy Bypass -File win_capture.ps1 -Seconds 30
#   powershell -ExecutionPolicy Bypass -File win_capture.ps1 -MacUrl http://MAC-IP:8765 -Token SECRET

param(
    [int]$Seconds = 60,
    [string]$OutDir = "$env:USERPROFILE\Desktop\slss-session\screens",
    [string]$MacUrl = "",
    [string]$Token = ""
)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$log = Join-Path (Split-Path $OutDir) "capture-log.txt"
$pending = New-Object System.Collections.Generic.List[string]

function Send-ToMac([string]$path) {
    if (-not $MacUrl) { return $true }
    $name = [System.Uri]::EscapeDataString((Split-Path $path -Leaf))
    try {
        Invoke-WebRequest -Uri "$MacUrl/$name" -Method Put -InFile $path `
            -Headers @{ "X-Token" = $Token } -ContentType "application/octet-stream" `
            -UseBasicParsing -TimeoutSec 30 | Out-Null
        return $true
    } catch {
        Add-Content $log ("{0} send failed {1}: {2}" -f (Get-Date -Format s), (Split-Path $path -Leaf), $_.Exception.Message)
        return $false
    }
}

# Keep the PC awake while this runs. If Windows sleeps, the SS01 watchdog stops
# the load after 15 s and the test is lost.
Add-Type -Namespace Win32 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
# 0x80000003 = CONTINUOUS | SYSTEM_REQUIRED | DISPLAY_REQUIRED. Written as a decimal
# UInt32: Windows PowerShell 5 reads the hex literal as a negative Int32.
[Win32.Power]::SetThreadExecutionState([uint32]2147483651) | Out-Null

$bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
Write-Host "Saving a screenshot every $Seconds s to $OutDir. Ctrl+C to stop."
if ($MacUrl) { Write-Host "Sending each one to $MacUrl" }

while ($true) {
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Left, $bounds.Top, 0, 0, $bmp.Size)
    $name = (Get-Date).ToString("yyyy-MM-dd_HH-mm-ss") + ".png"
    $path = Join-Path $OutDir $name
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    Add-Content $log ("{0} saved {1}" -f (Get-Date -Format s), $name)

    $pending.Add($path)
    foreach ($p in @($pending)) {
        if (Send-ToMac $p) { [void]$pending.Remove($p) } else { break }
    }
    Write-Host ("  {0}  (waiting to send: {1})" -f $name, $pending.Count)
    Start-Sleep -Seconds $Seconds
}
