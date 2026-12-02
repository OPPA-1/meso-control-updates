param(
    [Parameter(Mandatory)][ValidateSet('Install','Capture','Export','Reverse')][string]$Mode,
    [Parameter(Mandatory)][string]$Folder,
    [Parameter(Mandatory)][string]$Tools,
    [Parameter(Mandatory)][int]$OwnerPid,
    [long]$Target,
    [string]$Source,
    [int]$LastPart = -1,
    [string]$OutputFile,
    [string]$Audio,
    [int]$Seconds = 10,
    [int]$Width,
    [int]$Height,
    [int]$Rate = 20,
    [ValidateRange(19,124)][int]$Retention = 124,
    [int]$OutputIndex = -1,
    [int]$CaptureX,
    [int]$CaptureY,
    [int]$SourceQuality,
    [switch]$PrepareOnly
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$ffmpeg = Join-Path $Tools 'ffmpeg.exe'
$cancel = Join-Path $Folder 'cancel'
$partial = $null

function Set-State([string]$State) {
    $next = Join-Path $Folder 'status.next'
    [IO.File]::WriteAllText($next, $State)
    Move-Item -LiteralPath $next -Destination (Join-Path $Folder 'status') -Force
}

function Test-Owner {
    return !(Test-Path -LiteralPath $cancel) -and $null -ne (Get-Process -Id $OwnerPid -ErrorAction SilentlyContinue)
}

function Initialize-Windows {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class MesoReplayWindow {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern bool GetClientRect(IntPtr hwnd, out RECT rect);
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr hwnd, ref POINT pt);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hwnd, int index, int style);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int l, t, r, b; }
    [StructLayout(LayoutKind.Sequential)] struct POINT { public int x, y; }
    public static bool Overlay(IntPtr window, IntPtr target) {
        RECT rect;
        POINT pt = new POINT();
        if (!GetClientRect(target, out rect) || !ClientToScreen(target, ref pt)) return false;
        SetWindowLong(window, -20, GetWindowLong(window, -20) | 0x080000A0);
        return SetWindowPos(window, new IntPtr(-1), pt.x, pt.y, rect.r, rect.b, 0x0010);
    }
}
'@
    $null = [MesoReplayWindow]::SetThreadDpiAwarenessContext([IntPtr](-4))
}

function Test-Game {
    return (Test-Owner) -and [MesoReplayWindow]::GetForegroundWindow().ToInt64() -eq $Target
}

function Start-Video([string[]]$Options) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $ffmpeg
    $start.WorkingDirectory = $Folder
    $start.Arguments = (($Options | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::Start($start)
    return @{ Process = $process; ErrorText = $process.StandardError.ReadToEndAsync() }
}

function Close-Video($Job) {
    $process = $Job.Process
    try {
        if (!$process.HasExited) { $process.Kill() }
        $process.WaitForExit()
        [IO.File]::WriteAllText((Join-Path $Folder 'ffmpeg.log'), $Job.ErrorText.GetAwaiter().GetResult())
    } finally {
        $process.Dispose()
    }
}

function Invoke-Video([string[]]$Options) {
    $job = Start-Video (@('-hide_banner','-nostdin','-loglevel','error','-y') + $Options)
    $process = $job.Process
    try {
        while (!$process.WaitForExit(60)) {
            if (!(Test-Owner) -or ($Mode -eq 'Reverse' -and !$PrepareOnly -and !(Test-Game))) { throw 'Replay cancelled' }
        }
        if ($process.ExitCode -ne 0) {
            throw "FFmpeg exit $($process.ExitCode): $($job.ErrorText.GetAwaiter().GetResult())"
        }
    } finally {
        Close-Video $job
    }
}

function Install-ReplayTools {
    if (Test-Path -LiteralPath $ffmpeg) { return }
    $url = 'https://github.com/GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip'
    $hash = 'b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd'
    $zip = Join-Path $Folder 'ffmpeg.zip'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing -TimeoutSec 180
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $hash) { throw 'Replay tool checksum mismatch' }
    if (!(Test-Owner)) { return }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entry = $archive.GetEntry('ffmpeg-9.1-essentials_build/bin/ffmpeg.exe')
        if (!$entry) { throw 'Replay tool missing from archive' }
        $null = New-Item -ItemType Directory -Path $Tools -Force
        $temp = Join-Path $Tools ("ffmpeg-$PID.tmp")
        try {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $temp, $true)
            Move-Item -LiteralPath $temp -Destination $ffmpeg -Force
        } finally {
            Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
        }
    } finally {
        $archive.Dispose()
        Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
    }
}

function Get-Parts([string]$Directory) {
    @(Get-ChildItem -LiteralPath $Directory -Filter 'part-*.ts' -File | Sort-Object Name)
}

function Capture-Game {
    Initialize-Windows
    if (!(Test-Game)) { return }
    $bitrate = [Math]::Max(2, [Math]::Round(20.0 * $Width * $Height / (1920 * 1080)))
    $targetRate = "${bitrate}M"
    $peak = "$([Math]::Ceiling($bitrate * 1.2))M"
    $endOptions = @('-an','-r','30','-fps_mode','cfr','-g','30','-b:v',$targetRate,'-maxrate',$peak,'-bufsize',$peak,
        '-force_key_frames','expr:gte(t,n_forced*1)','-f','segment','-segment_time','1','-reset_timestamps','1',
        (Join-Path $Folder 'part-%08d.ts'))
    $sources = @()
    if ($OutputIndex -ge 0) {
        $sources += ,@('-f','lavfi','-i', "ddagrab=output_idx=${OutputIndex}:framerate=30:draw_mouse=0:video_size=${Width}x${Height}:offset_x=${CaptureX}:offset_y=${CaptureY}",
            '-vf','hwdownload,format=bgra,format=yuv420p')
    }
    $sources += ,@('-f','gdigrab','-framerate','30','-draw_mouse','0','-video_size',"${Width}x${Height}",'-offset_x',"$CaptureX",'-offset_y',"$CaptureY",'-i','desktop','-vf','format=yuv420p')
    foreach ($inputOptions in $sources) {
        foreach ($encoder in @('h264_nvenc','libx264')) {
            if (!(Test-Game)) { return }
            Get-Parts $Folder | Remove-Item -Force -ErrorAction SilentlyContinue
            $encoding = if ($encoder -eq 'h264_nvenc') { @('-c:v',$encoder,'-preset','p2','-tune','ll','-forced-idr','1') }
                else { @('-c:v',$encoder,'-preset','ultrafast','-tune','zerolatency','-threads','4','-sc_threshold','0') }
            $job = Start-Video (@('-hide_banner','-nostdin','-loglevel','error','-y') + $inputOptions + $encoding + $endOptions)
            $p = $job.Process
            try {
                $pruneAfter = [DateTime]::UtcNow
                $deadline = $pruneAfter.AddSeconds(8)
                $lastSegment = ''
                while (!$p.WaitForExit(70)) {
                    if (!(Test-Game)) { return }
                    if ([DateTime]::UtcNow -lt $pruneAfter) { continue }
                    $pruneAfter = [DateTime]::UtcNow.AddSeconds(1)
                    $parts = @(Get-Parts $Folder)
                    if ($parts.Count -and $parts[-1].Name -ne $lastSegment) {
                        $lastSegment = $parts[-1].Name
                        $deadline = [DateTime]::UtcNow.AddSeconds(8)
                    }
                    if ($parts.Count -gt $Retention) {
                        $parts | Select-Object -First ($parts.Count - $Retention) | Remove-Item -Force -ErrorAction SilentlyContinue
                    }
                    if ([DateTime]::UtcNow -ge $deadline) { break }
                }
            } finally {
                Close-Video $job
            }
            if (!(Test-Game)) { return }
            if (@(Get-Parts $Folder).Count -gt 1) { return }
        }
    }
    throw 'Windows game capture did not start'
}

function Stage-Parts {
    $parts = @(Get-Parts $Source)
    if ($LastPart -ge 0) {
        $parts = @($parts | Where-Object { [int]$_.BaseName.Substring(5) -le $LastPart })
    } elseif ($parts.Count -gt 0) {
        $parts = @($parts | Select-Object -First ($parts.Count - 1))
    }
    if ($parts.Count -lt $Seconds) { throw 'Replay buffer is filling' }
    $first = $parts.Count - $Seconds
    for ($i = 0; $i -lt $Seconds; $i++) {
        $destination = Join-Path $Folder ('source-{0:D3}.ts' -f $i)
        Copy-Item -LiteralPath $parts[$first + $i].FullName -Destination $destination
        $destination
    }
}

function Write-Playlist([string]$Name, [string[]]$Files) {
    $list = Join-Path $Folder $Name
    $lines = @('ffconcat version 1.0')
    foreach ($file in $Files) {
        $lines += "file '$([IO.Path]::GetFileName($file))'"
    }
    [IO.File]::WriteAllLines($list, $lines)
    return $list
}

function Export-Replay {
    $script:partial = $OutputFile + '.partial.mp4'
    $list = Write-Playlist 'source-list.txt' @(Stage-Parts)
    $quality = if ($SourceQuality) { @('-c:v','copy') }
        else { @('-vf',"scale=${Width}:${Height}",'-c:v','libx264','-preset','ultrafast','-threads','4','-b:v',"${Rate}M",'-maxrate',"${Rate}M",'-bufsize',"${Rate}M") }
    Invoke-Video (@('-f','concat','-safe','1','-i',$list,'-an') + $quality + @('-t',"$Seconds",'-movflags','+faststart',$partial))
    if (!(Test-Owner)) { return }
    Move-Item -LiteralPath $partial -Destination $OutputFile
    Set-State 'saved'
}

function Show-Rewind([string]$Video) {
    if (!(Test-Game)) { return }
    Add-Type -AssemblyName PresentationFramework
    $window = New-Object Windows.Window
    $window.WindowStyle = 'None'
    $window.ResizeMode = 'NoResize'
    $window.ShowInTaskbar = $false
    $window.ShowActivated = $false
    $window.Topmost = $true
    $window.Background = [Windows.Media.Brushes]::Black
    $window.Opacity = 0
    $media = New-Object Windows.Controls.MediaElement
    $media.LoadedBehavior = 'Manual'
    $media.UnloadedBehavior = 'Close'
    $media.Stretch = 'Uniform'
    $window.Content = $media
    $script:playbackError = $false
    $script:playbackDeadline = [DateTime]::UtcNow.AddSeconds(8)
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(80)
    $timer.add_Tick({
        if (!(Test-Game) -or [DateTime]::UtcNow -ge $script:playbackDeadline) { $window.Close() }
    })
    $window.add_SourceInitialized({
        $handle = ([Windows.Interop.WindowInteropHelper]::new($window)).Handle
        if (![MesoReplayWindow]::Overlay($handle, [IntPtr]$Target)) { $window.Close() }
    })
    $media.add_MediaOpened({
        if (!(Test-Game)) { $window.Close(); return }
        $window.Opacity = 1
        $script:playbackDeadline = [DateTime]::UtcNow.AddSeconds($Seconds + 2)
        Set-State 'playing'
    })
    $media.add_MediaFailed({ $script:playbackError = $true; $window.Close() })
    $media.add_MediaEnded({ $window.Close() })
    $window.add_Loaded({ $media.Source = [Uri]$Video; $media.Play(); $timer.Start() })
    try {
        $frame = New-Object Windows.Threading.DispatcherFrame
        $window.add_Closed({ $frame.Continue = $false })
        $window.Show()
        if ($frame.Continue) { [Windows.Threading.Dispatcher]::PushFrame($frame) }
        if ($script:playbackError) { throw 'Windows media playback is unavailable' }
    } finally {
        $timer.Stop()
        $media.Close()
    }
}

function Reverse-Replay {
    if (!$PrepareOnly) { Initialize-Windows }
    if (!$PrepareOnly -and !(Test-Game)) { return }
    $parts = @(Stage-Parts)
    # Limit the reverse filter to three seconds of native-resolution frames.
    $reverseParts = @()
    $end = $parts.Count - 1
    while ($end -ge 0) {
        $first = [Math]::Max(0, $end - 2)
        $chunk = $reverseParts.Count
        $list = Write-Playlist "reverse-list-$chunk.txt" @($parts[$first..$end])
        $reversed = Join-Path $Folder "reversed-$chunk.ts"
        Invoke-Video @('-f','concat','-safe','1','-i',$list,'-vf','reverse,setpts=N/(30*TB)',
            '-an','-c:v','libx264','-preset','ultrafast','-crf','14','-threads','4','-f','mpegts',$reversed)
        $reverseParts += $reversed
        $end = $first - 1
    }
    $playlist = Write-Playlist 'reversed-list.txt' $reverseParts
    $file = Join-Path $Folder 'rewind.mp4'
    # The bundled MP3 is 4.623673 seconds. Chain atempo for factors below 0.5.
    $ratio = (4.623673 / $Seconds).ToString('0.000000', [Globalization.CultureInfo]::InvariantCulture)
    $doubleRatio = (2 * 4.623673 / $Seconds).ToString('0.000000', [Globalization.CultureInfo]::InvariantCulture)
    $tempo = if ($Seconds -gt 9) { "atempo=0.5,atempo=$doubleRatio" } else { "atempo=$ratio" }
    Invoke-Video @('-f','concat','-safe','1','-i',$playlist,'-i',$Audio,'-map','0:v:0','-map','1:a:0',
        '-c:v','copy','-c:a','aac','-af',"$tempo,apad,atrim=duration=$Seconds",'-t',"$Seconds",'-movflags','+faststart',$file)
    if (!$PrepareOnly) { Show-Rewind $file }
    Set-State 'finished'
}

try {
    if (!(Test-Owner)) { return }
    switch ($Mode) {
        'Install' { Install-ReplayTools }
        'Capture' { Capture-Game }
        'Export' { Export-Replay }
        'Reverse' { Reverse-Replay }
    }
} catch {
    $_ | Out-String | Set-Content -LiteralPath (Join-Path $Folder 'error.log') -Encoding utf8
    if (Test-Owner) { Set-State 'unavailable' }
} finally {
    if ($partial) { Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue }
    if ($Mode -eq 'Reverse' -and !$PrepareOnly) {
        Get-ChildItem -LiteralPath $Folder -File | Where-Object { $_.Name -ne 'status' -and $_.Name -ne 'error.log' } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    if (!(Get-Process -Id $OwnerPid -ErrorAction SilentlyContinue)) {
        Set-Location -LiteralPath $env:TEMP
        Remove-Item -LiteralPath $Folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}
