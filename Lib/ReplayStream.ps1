function Initialize-ReplayFrameSource {
    Add-Type @'
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

public sealed class MesoReplayFrameSource : IDisposable {
    private readonly string executable;
    private readonly string[] sources;
    private readonly int frameSize;
    private readonly BlockingCollection<byte[]> ready;
    private readonly ConcurrentQueue<byte[]> reusable = new ConcurrentQueue<byte[]>();
    private readonly CancellationTokenSource cancelled = new CancellationTokenSource();
    private readonly object processes = new object();
    private readonly Task pump;
    private Process current;
    private Process next;
    public string Error { get; private set; }
    public bool Finished { get { return ready.IsCompleted; } }

    public MesoReplayFrameSource(string executable, string[] chronological, int width, int height) {
        this.executable = executable;
        sources = (string[])chronological.Clone();
        Array.Reverse(sources);
        frameSize = checked(width * height * 4);
        ready = new BlockingCollection<byte[]>(Math.Max(2, Math.Min(8, 64 * 1024 * 1024 / frameSize)));
        pump = Task.Factory.StartNew(ReadFrames, TaskCreationOptions.LongRunning);
    }

    public byte[] TakeFrame() {
        byte[] frame;
        return ready.TryTake(out frame) ? frame : null;
    }

    public void Recycle(byte[] frame) {
        reusable.Enqueue(frame);
    }

    private Process Start(string input) {
        var info = new ProcessStartInfo {
            FileName = executable,
            Arguments = "-hide_banner -nostdin -loglevel error -threads 2 -i \"" + input +
                "\" -an -vf tpad=stop_mode=clone:stop_duration=0.1,trim=end_frame=30,reverse -frames:v 30" +
                " -fps_mode passthrough -c:v rawvideo -threads:v 1 -pix_fmt bgr0 -f rawvideo pipe:1",
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true
        };
        return Process.Start(info);
    }

    private void ReadFrames() {
        try {
            lock (processes) {
                cancelled.Token.ThrowIfCancellationRequested();
                current = Start(sources[0]);
            }
            for (int part = 0; part < sources.Length; part++) {
                Stream pipe = current.StandardOutput.BaseStream;
                for (int n = 0; n < 30; n++) {
                    cancelled.Token.ThrowIfCancellationRequested();
                    byte[] frame;
                    if (!reusable.TryDequeue(out frame)) frame = new byte[frameSize];
                    int offset = 0;
                    while (offset < frameSize) {
                        int bytes = pipe.Read(frame, offset, frameSize - offset);
                        if (bytes == 0) throw new IOException("A replay segment ended before it supplied thirty frames.");
                        offset += bytes;
                    }
                    if (n == 0 && part + 1 < sources.Length) {
                        lock (processes) {
                            cancelled.Token.ThrowIfCancellationRequested();
                            next = Start(sources[part + 1]);
                        }
                    }
                    ready.Add(frame, cancelled.Token);
                }
                current.WaitForExit();
                if (current.ExitCode != 0) throw new IOException("A replay segment could not be decoded.");
                lock (processes) {
                    current.Dispose();
                    current = next;
                    next = null;
                }
            }
        } catch (Exception error) {
            if (!cancelled.IsCancellationRequested) Error = error.Message;
        } finally {
            lock (processes) {
                Stop(current);
                Stop(next);
                current = next = null;
            }
            ready.CompleteAdding();
        }
    }

    private static void Stop(Process process) {
        if (process == null) return;
        try {
            if (!process.HasExited) process.Kill();
            process.WaitForExit();
        } catch (InvalidOperationException) { }
        finally { process.Dispose(); }
    }

    public void Dispose() {
        cancelled.Cancel();
        lock (processes) {
            if (current != null && !current.HasExited) current.Kill();
            if (next != null && !next.HasExited) next.Kill();
        }
        pump.Wait(1500);
    }
}
'@
}

function Show-BufferedRewind([string[]]$Parts, [string]$AudioFilter) {
    Initialize-ReplayFrameSource
    Add-Type -AssemblyName PresentationFramework
    $wave = Join-Path $Folder 'rewind.wav'
    $audioJob = Start-Video @('-hide_banner','-nostdin','-loglevel','error','-y','-i',$Audio,
        '-af',$AudioFilter,'-c:a','pcm_s16le',$wave)
    $source = $null
    $sound = $null
    $timer = $null
    try {
        $source = [MesoReplayFrameSource]::new($ffmpeg, $Parts, $Width, $Height)
        $bitmap = [Windows.Media.Imaging.WriteableBitmap]::new($Width, $Height, 96, 96, [Windows.Media.PixelFormats]::Bgr32, $null)
        $rect = [Windows.Int32Rect]::new(0, 0, $Width, $Height)
        $image = New-Object Windows.Controls.Image
        $image.Stretch = 'Uniform'
        $image.Source = $bitmap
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
        $window.Content = $image
        $clock = [Diagnostics.Stopwatch]::new()
        $startup = [Diagnostics.Stopwatch]::StartNew()
        $frame = New-Object Windows.Threading.DispatcherFrame
        $state = @{ Presented = 0; Sound = $null; SoundStarted = $false; Error = '' }
        $window.add_Closed({ $frame.Continue = $false })
        $window.add_SourceInitialized({
            $handle = ([Windows.Interop.WindowInteropHelper]::new($window)).Handle
            if (![MesoReplayWindow]::Overlay($handle, [IntPtr]$Target)) { $window.Close() }
        })
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(12)
        $timer.add_Tick({
            try {
                if (!(Test-Game) -or ($state.Presented -eq 0 -and $startup.ElapsedMilliseconds -gt 2500) -or
                    $clock.ElapsedMilliseconds -gt (($Seconds + 2) * 1000)) {
                    $window.Close()
                    return
                }
                if ($state.Presented -gt 0 -and $clock.ElapsedMilliseconds -lt ($state.Presented * 1000 / 30)) { return }
                $pixels = $source.TakeFrame()
                if (!$pixels) {
                    if ($source.Finished) { $window.Close() }
                    return
                }
                try { $bitmap.WritePixels($rect, $pixels, $Width * 4, 0) }
                finally { $source.Recycle($pixels) }
                if ($state.Presented -eq 0) {
                    $window.Opacity = 1
                    $clock.Start()
                    Set-State 'playing'
                }
                if (!$state.SoundStarted -and $audioJob.Process.HasExited) {
                    $state.SoundStarted = $true
                    if ($audioJob.Process.ExitCode -eq 0) {
                        try {
                            $state.Sound = [Media.SoundPlayer]::new($wave)
                            $state.Sound.Play()
                        } catch { }
                    }
                }
                $state.Presented++
            } catch {
                $state.Error = $_.Exception.Message
                $window.Close()
            }
        })
        $window.Show()
        $timer.Start()
        if ($frame.Continue) { [Windows.Threading.Dispatcher]::PushFrame($frame) }
        $sound = $state.Sound
        if ($state.Error) { throw $state.Error }
        if ($source.Error -and $state.Presented -eq 0) { throw $source.Error }
        return $state.Presented -gt 0
    } finally {
        if ($timer) { $timer.Stop() }
        if ($sound) { $sound.Stop(); $sound.Dispose() }
        if ($source) { $source.Dispose() }
        Close-Video $audioJob
    }
}
