param(
    [Parameter(Mandatory)][ValidateSet('Install','Capture','Export','Reverse','Monitor')][string]$Mode,
    [Parameter(Mandatory)][string]$Folder,
    [Parameter(Mandatory)][string]$Tools,
    [Parameter(Mandatory)][int]$OwnerPid,
    [long]$Target,
    [string]$Source,
    [int]$LastPart = -1,
    [string]$OutputFile,
    [string]$Audio,
    [int]$Seconds = 5,
    [int]$Width,
    [int]$Height,
    [int]$Rate = 20,
    [ValidateRange(19,124)][int]$Retention = 124,
    [int]$OutputIndex = -1,
    [int]$CaptureX,
    [int]$CaptureY,
    [int]$SourceQuality,
    [switch]$PrepareOnly,
    [switch]$DesktopAudio,
    [switch]$MicAudio,
    [string]$MicId = ''
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$ffmpeg = Join-Path $Tools 'ffmpeg.exe'
$cancel = Join-Path $Folder 'cancel'
$pause = Join-Path $Folder 'pause'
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
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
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
    return (Test-Owner) -and [MesoReplayWindow]::GetForegroundWindow().ToInt64() -eq $Target -and !(Test-Path -LiteralPath $pause)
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

function Monitor-Microphone {
    Initialize-Windows
    . (Join-Path $PSScriptRoot 'ReplayAudio.ps1')
    $requestPath = Join-Path $Folder 'microphone.request'
    $levelPath = Join-Path $Folder 'microphone.level'
    $levelTemp = Join-Path $Folder 'microphone.next'
    $devicesPath = Join-Path $Folder 'microphones.txt'
    $inputDevice = $null
    $previous = ''
    $nextDevices = [DateTime]::MinValue
    $retryAt = [DateTime]::MinValue
    $nextSample = [DateTime]::MinValue
    $energy = 0.0
    $samples = 0
    $culture = [Globalization.CultureInfo]::InvariantCulture
    try {
        while (Test-Owner) {
            $now = [DateTime]::UtcNow
            if ($now -ge $nextDevices) {
                $nextDevices = $now.AddSeconds(4)
                try { [IO.File]::WriteAllLines($devicesPath, [MesoAudio.Devices]::Microphones()) } catch {}
            }
            try { $request = [IO.File]::ReadAllText($requestPath).Trim() } catch { $request = '' }
            $fields = $request -split '\|', 2
            if ($fields.Count -ne 2 -or $fields[0] -ne 'mic') {
                $request = ''
            }
            if ($request -ne $previous) {
                if ($inputDevice) { $inputDevice.Dispose(); $inputDevice = $null }
                $previous = $request
                $energy = 0.0
                $samples = 0
                $nextSample = $now.AddMilliseconds(85)
                $retryAt = $now
                Remove-Item -LiteralPath $levelPath -Force -ErrorAction SilentlyContinue
            }
            if ($request -and !$inputDevice -and $now -ge $retryAt) {
                $retryAt = $now.AddSeconds(2)
                try { $inputDevice = [MesoAudio.Input]::new($false, $fields[1]) }
                catch { try { [IO.File]::WriteAllText($levelPath, '-1') } catch {} }
            }
            if ($inputDevice) {
                try {
                    $count = 0
                    $rms = $inputDevice.Read($false, [ref]$count)
                    $energy += ($rms * $rms) * $count
                    $samples += $count
                    if ($now -ge $nextSample) {
                        $nextSample = $now.AddMilliseconds(85)
                        if ($samples -gt 0) {
                            $level = [Math]::Sqrt($energy / $samples)
                            $sample = [MesoReplayWindow]::GetTickCount64().ToString() + '|' + $level.ToString('0.00000', $culture)
                            try {
                                [IO.File]::WriteAllText($levelTemp, $sample)
                                if ([IO.File]::Exists($levelPath)) {
                                    [IO.File]::Replace($levelTemp, $levelPath, [NullString]::Value)
                                } else {
                                    [IO.File]::Move($levelTemp, $levelPath)
                                }
                            } catch {}
                        }
                        $energy = 0.0
                        $samples = 0
                    }
                } catch {
                    $inputDevice.Dispose()
                    $inputDevice = $null
                    try { [IO.File]::WriteAllText($levelPath, '-1') } catch {}
                }
            }
            Start-Sleep -Milliseconds $(if ($inputDevice) { 20 } else { 110 })
        }
    } finally {
        if ($inputDevice) { $inputDevice.Dispose() }
    }
}

function Capture-Game {
    Initialize-Windows
    $withAudio = $DesktopAudio -or $MicAudio
    if ($withAudio) {
        try { . (Join-Path $PSScriptRoot 'ReplayAudio.ps1') }
        catch {
            $withAudio = $false
            [IO.File]::WriteAllText((Join-Path $Folder 'audio.warning'), 'Replay audio unavailable')
        }
    }
    $bitrate = [Math]::Max(2, [Math]::Round(20.0 * $Width * $Height / (1920 * 1080)))
    $targetRate = "${bitrate}M"
    $peak = "$([Math]::Ceiling($bitrate * 1.2))M"
    $outputOptions = @('-r','30','-fps_mode','cfr','-g','30','-b:v',$targetRate,'-maxrate',$peak,'-bufsize',$peak,
        '-force_key_frames','expr:gte(t,n_forced*1)','-f','segment','-segment_time','1','-reset_timestamps','1')
    $nvenc = @('-c:v','h264_nvenc','-preset','p2','-tune','ll','-forced-idr','1','-bf','0')
    $x264 = @('-c:v','libx264','-preset','ultrafast','-tune','zerolatency','-threads','4','-sc_threshold','0')
    $desktop = @('-f','gdigrab','-framerate','30','-draw_mouse','0','-video_size',"${Width}x${Height}",
        '-offset_x',"$CaptureX",'-offset_y',"$CaptureY",'-i','desktop')
    $attempts = @()
    if ($OutputIndex -ge 0) {
        $dda = @('-f','lavfi','-i', "ddagrab=output_idx=${OutputIndex}:framerate=30:draw_mouse=0:video_size=${Width}x${Height}:offset_x=${CaptureX}:offset_y=${CaptureY}")
        $attempts += @{ Input = $dda; Output = $nvenc }
        $attempts += @{ Input = $dda; Output = @('-vf','hwdownload,format=bgra,format=yuv420p') + $x264 }
    }
    $attempts += @{ Input = $desktop; Output = @('-vf','format=yuv420p') + $nvenc }
    $attempts += @{ Input = $desktop; Output = @('-vf','format=yuv420p') + $x264 }
    $parts = @(Get-Parts $Folder)
    $nextPart = if ($parts.Count) { [int]$parts[-1].BaseName.Substring(5) + 1 } else { 0 }
    $preferred = 0
    while ((Test-Owner) -and [MesoReplayWindow]::IsWindow([IntPtr]$Target)) {
        if (!(Test-Game)) {
            Set-State 'paused'
            while ((Test-Owner) -and [MesoReplayWindow]::IsWindow([IntPtr]$Target) -and !(Test-Game)) {
                Start-Sleep -Milliseconds 160
            }
            continue
        }
        Set-State 'starting'
        for ($i = 0; $i -lt $attempts.Count -and (Test-Game); $i++) {
            $index = ($preferred + $i) % $attempts.Count
            $audioPipe = $null
            $job = $null
            $ready = $false
            try {
                $audioInput = @()
                $streamOptions = @('-map','0:v:0','-an')
                if ($withAudio) {
                    $audioPipe = [MesoAudio.MixPipe]::new([bool]$DesktopAudio, [bool]$MicAudio, $MicId)
                    $audioInput = @('-probesize','32768','-analyzeduration','100000',
                        '-f','s16le','-ar','48000','-ac','2','-i',$audioPipe.Path)
                    $streamOptions = @('-map','0:v:0','-map','1:a:0','-c:a','aac','-b:a','192k')
                }
                $options = $attempts[$index].Input + $audioInput + $streamOptions +
                    $attempts[$index].Output + $outputOptions + @('-segment_start_number',"$nextPart",(Join-Path $Folder 'open-%08d.ts'))
                $job = Start-Video (@('-hide_banner','-nostdin','-loglevel','error','-y') + $options)
                $deadline = [DateTime]::UtcNow.AddSeconds($(if ($withAudio) { 8 } else { 5 }))
                $scanAfter = [DateTime]::UtcNow
                $warning = $null
                while (!$job.Process.WaitForExit(65)) {
                    if (!(Test-Game)) { break }
                    $now = [DateTime]::UtcNow
                    if ($now -lt $scanAfter) { continue }
                    $scanAfter = $now.AddMilliseconds(220)
                    if ($audioPipe -and $audioPipe.Warning -ne $warning) {
                        $warning = $audioPipe.Warning
                        [IO.File]::WriteAllText((Join-Path $Folder 'audio.warning'), $warning)
                    }
                    $open = @(Get-ChildItem -LiteralPath $Folder -Filter 'open-*.ts' -File | Sort-Object Name)
                    for ($j = 0; $j -lt $open.Count - 1; $j++) {
                        $part = $open[$j]
                        $number = [int]$part.BaseName.Substring(5)
                        # FFmpeg opens the next file after closing this one.
                        if ($part.Length -gt 0) {
                            Move-Item -LiteralPath $part.FullName -Destination (Join-Path $Folder ('part-{0:D8}.ts' -f $number))
                            $deadline = $now.AddSeconds(5)
                            if (!$ready) { Set-State 'capturing'; $ready = $true }
                        } else {
                            Remove-Item -LiteralPath $part.FullName -Force
                        }
                        $nextPart = $number + 1
                    }
                    if ($open.Count -gt 1) {
                        $parts = @(Get-Parts $Folder)
                        if ($parts.Count -gt $Retention) {
                            $parts | Select-Object -First ($parts.Count - $Retention) | Remove-Item -Force -ErrorAction SilentlyContinue
                        }
                    }
                    if ($now -ge $deadline) { break }
                }
            } finally {
                try { if ($job) { Close-Video $job } }
                finally { if ($audioPipe) { $audioPipe.Dispose() } }
                Get-ChildItem -LiteralPath $Folder -Filter 'open-*.ts' -File | Remove-Item -Force
            }
            if (!(Test-Game)) {
                if ($ready) { $preferred = $index }
                break
            }
        }
        if (Test-Game) {
            Set-State 'unavailable'
            Start-Sleep -Milliseconds 2200
        }
    }
}

function Stage-Parts {
    $parts = @(Get-Parts $Source)
    if ($LastPart -ge 0) {
        $parts = @($parts | Where-Object { [int]$_.BaseName.Substring(5) -le $LastPart })
    }
    if ($parts.Count -lt $Seconds) { throw 'Replay buffer is filling' }
    $first = $parts.Count - $Seconds
    for ($i = 0; $i -lt $Seconds; $i++) {
        $destination = Join-Path $Folder ('source-{0:D3}.ts' -f $i)
        $part = $parts[$first + $i].FullName
        try {
            $null = New-Item -ItemType HardLink -Path $destination -Value $part
        } catch {
            Copy-Item -LiteralPath $part -Destination $destination
        }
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
    Invoke-Video (@('-f','concat','-safe','1','-i',$list,'-map','0:v:0','-map','0:a:0?','-c:a','copy','-bsf:a','aac_adtstoasc') +
        $quality + @('-t',"$Seconds",'-movflags','+faststart',$partial))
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
    $window.Cursor = [Windows.Input.Cursors]::None
    $window.ForceCursor = $true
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
    $file = Join-Path $Folder 'rewind.mp4'
    # Cap the size of FFmpeg's reverse frame buffer while keeping native resolution.
    $widthEstimate = if ($Width -gt 0) { $Width } else { 3840 }
    $heightEstimate = if ($Height -gt 0) { $Height } else { 2160 }
    $framesPerSecond = 30
    $chunkSeconds = [Math]::Max(1, [Math]::Floor(800MB / (1.5 * $widthEstimate * $heightEstimate * $framesPerSecond)))
    $reverseFilter = 'format=yuv420p,reverse,setpts=N/(30*TB)'
    $threads = [Math]::Max(2, [Math]::Min(8, [Math]::Floor([Environment]::ProcessorCount / 2)))
    $encode = @('-c:v','libx264','-preset','ultrafast','-crf','14','-threads',"$threads")
    # The bundled MP3 is 4.623673 seconds. Chain atempo for factors below 0.5.
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $ratio = (4.623673 / $Seconds).ToString('0.000000', $culture)
    $doubleRatio = (2 * 4.623673 / $Seconds).ToString('0.000000', $culture)
    $tempo = if ($Seconds -gt 9) { "atempo=0.5,atempo=$doubleRatio" } else { "atempo=$ratio" }
    $audioFilter = "$tempo,apad,atrim=duration=$Seconds"
    if (!$PrepareOnly -and $Width -gt 0 -and $Height -gt 0) {
        . (Join-Path $PSScriptRoot 'ReplayStream.ps1')
        try {
            if ((Show-BufferedRewind $parts $audioFilter) -or !(Test-Game)) {
                Set-State 'finished'
                return
            }
        } catch {
            $_ | Out-String | Set-Content -LiteralPath (Join-Path $Folder 'stream-error.log') -Encoding utf8
        }
    }
    $audioOptions = @('-c:a','aac','-af',$audioFilter,'-t',"$Seconds")
    if ($parts.Count -le $chunkSeconds) {
        # Reverse, encode and add audio in one pass for most five-second clips.
        $playlist = Write-Playlist 'rewind-list.txt' $parts
        Invoke-Video (@('-threads',"$threads",'-f','concat','-safe','1','-i',$playlist,'-i',$Audio,
            '-map','0:v:0','-map','1:a:0','-vf',$reverseFilter) + $encode + $audioOptions + @($file))
    } else {
        $reverseParts = @()
        $end = $parts.Count - 1
        while ($end -ge 0) {
            $first = [Math]::Max(0, $end - $chunkSeconds + 1)
            $chunk = $reverseParts.Count
            $list = Write-Playlist "reverse-list-$chunk.txt" @($parts[$first..$end])
            $reversed = Join-Path $Folder "reversed-$chunk.ts"
            Invoke-Video (@('-threads',"$threads",'-f','concat','-safe','1','-i',$list,'-vf',$reverseFilter,'-an') +
                $encode + @('-f','mpegts',$reversed))
            $reverseParts += $reversed
            $end = $first - 1
        }
        $playlist = Write-Playlist 'reversed-list.txt' $reverseParts
        Invoke-Video (@('-f','concat','-safe','1','-i',$playlist,'-i',$Audio,'-map','0:v:0','-map','1:a:0','-c:v','copy') +
            $audioOptions + @($file))
    }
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
        'Monitor' { Monitor-Microphone }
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
