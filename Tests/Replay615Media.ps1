param([string]$App, [string]$Ahk, [string]$Workspace)
$ErrorActionPreference = 'Stop'
$PowerShellExe = "$env:WINDIR/System32/WindowsPowerShell/v1.0/powershell.exe"
$worker = "$App/Lib/ReplayWorker.ps1"
$tools = "$Workspace/tools"
New-Item -ItemType Directory -Force -Path $Workspace,"$Workspace/install","$Workspace/capture","$Workspace/export","$Workspace/reverse" | Out-Null
& $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $worker -Mode Install -OwnerPid $PID -Tools $tools -Folder "$Workspace/install"
$ffmpeg = "$tools/ffmpeg.exe"
if (!(Test-Path -LiteralPath $ffmpeg)) { throw (Get-Content "$Workspace/install/error.log" -Raw) }
$live = "$Workspace/real capture"
$harness = "$App/Meso_ReplayCapture_Test.ahk"
Copy-Item "$App/Tests/Replay615Capture.ahk" $harness
try {
    $job = Start-Process $Ahk -ArgumentList ('/ErrorStdOut=UTF-8 "' + $harness + '" "' + $live + '" "' + $tools + '"') -PassThru -RedirectStandardOutput "$Workspace/capture-test.log" -RedirectStandardError "$Workspace/capture-test-error.log"
    if (!$job.WaitForExit(58000)) {
        $job.Kill()
        throw 'Live Windows capture test timed out'
    }
    Get-Content "$Workspace/capture-test.log","$Workspace/capture-test-error.log"
    if ($job.ExitCode -ne 0) {
        Get-Content "$live/Meso.log","$live/capture-*/error.log" -ErrorAction SilentlyContinue
        throw 'The live Windows capture check failed'
    }
} finally {
    Remove-Item -LiteralPath $harness -Force
}
$clip = Get-Content "$live/clip.txt" -Raw
& $ffmpeg -hide_banner -loglevel error -i $clip -map '0:a:0' -f null -
if ($LASTEXITCODE -ne 0) { throw 'The audio-enabled Windows capture did not export a playable audio track' }
$pixelFile = "$Workspace/capture-pixels.rgb"
& $ffmpeg -hide_banner -loglevel error -i $clip -frames:v 1 -vf 'crop=2:2:320:240' -pix_fmt rgb24 -f rawvideo $pixelFile
$pixels = [IO.File]::ReadAllBytes($pixelFile)
if ($pixels.Length -ne 12 -or $pixels[1] -lt 170 -or $pixels[0] -gt 75 -or $pixels[2] -lt 65) { throw 'The saved game pixels did not match the foreground window' }
Remove-Item -LiteralPath "$App/Replays" -Recurse -Force
$audio = "$Workspace/reverse-time.mp3"
Write-Host 'Validating the bundled reverse track'
$chunks = [regex]::Matches([IO.File]::ReadAllText("$App/Lib/ReverseTimeAudio.ahk"), 'data \.= "([A-Za-z0-9+/=]+)"')
$encoded = ($chunks | ForEach-Object { $_.Groups[1].Value }) -join ''
[IO.File]::WriteAllBytes($audio, [Convert]::FromBase64String($encoded))
if ((Get-FileHash $audio).Hash -ne 'B05B5C6639520D48BBADB24DC0CD93F3320A55F1F8E515133E39F0E05BC53EFE') { throw 'Bundled audio was changed' }
& $ffmpeg -hide_banner -loglevel error -f lavfi -i 'color=c=black:s=640x480:r=30' -vf "drawbox=x=0:y=0:w=iw:h=ih:c=red:t=fill:enable='between(t,20,21.99)',drawbox=x=0:y=0:w=iw:h=ih:c=blue:t=fill:enable='between(t,27,29.99)'" -t 31 -c:v libx264 -preset ultrafast -threads 2 -g 30 -sc_threshold 0 -f segment -segment_time 1 -reset_timestamps 1 "$Workspace/capture/part-%08d.ts"
if ($LASTEXITCODE -ne 0) { throw 'Fixture generation failed' }
foreach ($quality in @(1,0)) {
    Write-Host "Validating export quality $quality"
    $output = "$Workspace/saved clip $quality.mp4"
    $export = "$Workspace/export/$quality"
    $null = New-Item -ItemType Directory -Path $export -Force
    & $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $worker -Mode Export -OwnerPid $PID -Tools $tools -Folder $export -Source "$Workspace/capture" -LastPart 29 -Seconds 30 -Width 320 -Height 240 -Rate 2 -SourceQuality $quality -OutputFile $output
    if (!(Test-Path -LiteralPath $output) -or (Get-Content "$export/status" -Raw) -ne 'saved') { throw (Get-Content "$export/error.log" -Raw) }
    $null = & $ffmpeg -hide_banner -loglevel error -i $output -frames:v 1 -f rawvideo -pix_fmt rgb24 "$Workspace/raw-$quality"
    $dimensions = if ($quality) { 640*480*3 } else { 320*240*3 }
    if ((Get-Item "$Workspace/raw-$quality").Length -ne $dimensions) { throw 'Export did not use the selected quality' }
}
Write-Host 'Validating reverse playback media'
& $PowerShellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $worker -Mode Reverse -PrepareOnly -OwnerPid $PID -Tools $tools -Folder "$Workspace/reverse" -Source "$Workspace/capture" -LastPart 29 -Seconds 10 -Audio $audio
$video = "$Workspace/reverse/rewind.mp4"
if (!(Test-Path $video) -or (Get-Content "$Workspace/reverse/status" -Raw) -ne 'finished') { throw (Get-Content "$Workspace/reverse/error.log" -Raw) }
foreach ($frame in @(@{Time='0.10';Primary=2},@{Time='9.80';Primary=0})) {
    $file = "$Workspace/frame-$($frame.Primary).rgb"
    & $ffmpeg -hide_banner -loglevel error -ss $frame.Time -i $video -frames:v 1 -vf 'crop=2:2' -pix_fmt rgb24 -f rawvideo $file
    $bytes = [IO.File]::ReadAllBytes($file)
    if ($bytes.Length -ne 12 -or $bytes[$frame.Primary] -lt 220 -or $bytes[2-$frame.Primary] -gt 30) { throw 'Replay frame order is not reversed' }
}
& $ffmpeg -hide_banner -loglevel error -i $video -vn -ac 1 -ar 48000 -f s16le "$Workspace/rewind.pcm"
if ([Math]::Abs((Get-Item "$Workspace/rewind.pcm").Length - 960000) -gt 3500) { throw 'Rewind audio does not span the clip' }
Write-Host 'PASS Windows replay tool installation, source and reduced-quality MP4 export, reversed frames and stretched audio'
