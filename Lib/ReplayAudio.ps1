# Shared-mode WASAPI keeps capture local and requires no virtual audio device.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Threading;

namespace MesoAudio {
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class Enumerator {}

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevices {
        void EnumAudioEndpoints(int flow, int mask, out IDeviceCollection devices);
        void GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
        void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IDevice device);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-C0A17AF87E2D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceCollection {
        void GetCount(out int count);
        void Item(int index, out IDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice {
        void Activate(ref Guid iid, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object activated);
        void OpenPropertyStore(int access, out IProperties store);
        void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct PropertyKey { public Guid Format; public int Id; }

    [StructLayout(LayoutKind.Explicit, Size=24)]
    struct PropertyValue {
        [FieldOffset(0)] public short Type;
        [FieldOffset(8)] public IntPtr Value;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IProperties {
        void GetCount(out int count);
        void GetAt(int index, out PropertyKey key);
        void GetValue(ref PropertyKey key, out PropertyValue value);
    }

    [StructLayout(LayoutKind.Sequential, Pack=1)]
    struct WaveFormat {
        public short Format, Channels;
        public int SamplesPerSecond, BytesPerSecond;
        public short Alignment, Bits, Extra;
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioClient {
        void Initialize(int shareMode, uint flags, long duration, long periodicity, ref WaveFormat format, IntPtr session);
        void GetBufferSize(out int size);
        void GetStreamLatency(out long latency);
        void GetCurrentPadding(out int padding);
        void IsFormatSupported(int shareMode, ref WaveFormat format, IntPtr closest);
        void GetMixFormat(out IntPtr format);
        void GetDevicePeriod(out long defaultPeriod, out long minimumPeriod);
        void Start();
        void Stop();
        void Reset();
        void SetEventHandle(IntPtr handle);
        void GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object service);
    }

    [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioCapture {
        void GetBuffer(out IntPtr data, out int frames, out int flags, IntPtr devicePosition, IntPtr qpcPosition);
        void ReleaseBuffer(int frames);
        void GetNextPacketSize(out int frames);
    }

    public static class Devices {
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropertyValue value);
        public static string[] Microphones() {
            var lines = new List<string>();
            var devices = (IDevices)new Enumerator();
            IDeviceCollection collection = null;
            try {
                devices.EnumAudioEndpoints(1, 1, out collection);
                int count;
                collection.GetCount(out count);
                for (int i = 0; i < count; i++) {
                    IDevice device = null;
                    IProperties properties = null;
                    try {
                        collection.Item(i, out device);
                        string id;
                        device.GetId(out id);
                        device.OpenPropertyStore(0, out properties);
                        var key = new PropertyKey { Format = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0"), Id = 14 };
                        PropertyValue value;
                        properties.GetValue(ref key, out value);
                        try {
                            string name = value.Type == 31 ? Marshal.PtrToStringUni(value.Value) : "Microphone";
                            lines.Add(id + "\t" + name.Replace("\r", " ").Replace("\n", " ").Replace("\t", " "));
                        } finally { PropVariantClear(ref value); }
                    } catch (COMException) { }
                    finally { Release(properties); Release(device); }
                }
            } finally { Release(collection); Release(devices); }
            return lines.ToArray();
        }

        internal static void Release(object value) {
            if (value != null) Marshal.ReleaseComObject(value);
        }
    }

    public sealed class Input : IDisposable {
        public const int Rate = 48000;
        readonly int channels;
        readonly Queue<short> samples = new Queue<short>();
        short[] packet = new short[4096];
        IAudioClient client;
        IAudioCapture capture;

        public Input(bool loopback, string id) {
            channels = loopback ? 2 : 1;
            var devices = (IDevices)new Enumerator();
            IDevice device = null;
            try {
                if (String.IsNullOrEmpty(id)) devices.GetDefaultAudioEndpoint(loopback ? 0 : 1, 1, out device);
                else devices.GetDevice(id, out device);
                Guid iid = typeof(IAudioClient).GUID;
                object result;
                device.Activate(ref iid, 23, IntPtr.Zero, out result);
                client = (IAudioClient)result;
                var format = new WaveFormat { Format = 1, Channels = (short)channels, SamplesPerSecond = Rate,
                    BytesPerSecond = Rate * channels * 2, Alignment = (short)(channels * 2), Bits = 16 };
                // Shared mode converts the device's mix format to our PCM format.
                client.Initialize(0, 0x88000000u | (loopback ? 0x00020000u : 0), 2000000, 0, ref format, IntPtr.Zero);
                iid = typeof(IAudioCapture).GUID;
                client.GetService(ref iid, out result);
                capture = (IAudioCapture)result;
                client.Start();
            } catch { Dispose(); throw; }
            finally { Devices.Release(device); Devices.Release(devices); }
        }

        public double Read(bool keepSamples) {
            int measured;
            return Read(keepSamples, out measured);
        }

        public double Read(bool keepSamples, out int measured) {
            double energy = 0;
            int frames;
            measured = 0;
            capture.GetNextPacketSize(out frames);
            while (frames > 0) {
                IntPtr data;
                int flags;
                capture.GetBuffer(out data, out frames, out flags, IntPtr.Zero, IntPtr.Zero);
                try {
                    int count = frames * channels;
                    if (packet.Length < count) packet = new short[count];
                    bool silence = data == IntPtr.Zero || (flags & 2) != 0;
                    if (!silence) Marshal.Copy(data, packet, 0, count);
                    if (keepSamples && (flags & 1) != 0) samples.Clear();
                    for (int i = 0; i < count; i++) {
                        short sample = silence ? (short)0 : packet[i];
                        if (keepSamples) samples.Enqueue(sample);
                        else energy += (double)sample * sample;
                    }
                    measured += count;
                } finally { capture.ReleaseBuffer(frames); }
                capture.GetNextPacketSize(out frames);
            }
            int maximum = Rate * channels / 12;
            while (samples.Count > maximum) samples.Dequeue();
            return measured == 0 || keepSamples ? 0 : Math.Sqrt(energy / measured) / 32768.0;
        }

        internal int Take() { return samples.Count == 0 ? 0 : samples.Dequeue(); }

        public void Dispose() {
            if (client != null) { try { client.Stop(); } catch (COMException) { } }
            Devices.Release(capture); capture = null;
            Devices.Release(client); client = null;
        }
    }

    public sealed class MixPipe : IDisposable {
        readonly NamedPipeServerStream pipe;
        readonly Thread pump;
        readonly bool desktop, microphone;
        readonly string microphoneId;
        volatile bool stopping;
        volatile string warning = "";
        public string Warning { get { return warning; } }
        public string Path { get; private set; }

        public MixPipe(bool desktop, bool microphone, string microphoneId) {
            this.desktop = desktop; this.microphone = microphone; this.microphoneId = microphoneId;
            string name = "meso-replay-" + Guid.NewGuid().ToString("N");
            Path = @"\\.\pipe\" + name;
            pipe = new NamedPipeServerStream(name, PipeDirection.Out, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous, 0, 65536);
            pump = new Thread(Run) { IsBackground = true, Name = "Meso replay audio" };
            pump.SetApartmentState(ApartmentState.MTA);
            pump.Start();
        }

        Input Open(bool desired, bool loopback, string id) {
            if (!desired) return null;
            try { return new Input(loopback, id); }
            catch (COMException) { Report(loopback); return null; }
        }

        void Report(bool loopback) {
            string label = loopback ? "Desktop audio unavailable" : "Microphone unavailable";
            if (!warning.Contains(label)) warning += (warning.Length == 0 ? "" : " / ") + label;
        }

        Input Drain(Input input, bool loopback) {
            if (input == null) return null;
            try { input.Read(true); return input; }
            catch (COMException) { input.Dispose(); Report(loopback); return null; }
        }

        void Run() {
            Input speakers = null, mic = null;
            try {
                pipe.WaitForConnection();
                if (stopping) return;
                speakers = Open(desktop, true, "");
                mic = Open(microphone, false, microphoneId);
                var clock = Stopwatch.StartNew();
                var bytes = new byte[960 * 4];
                long frames = 0;
                while (!stopping && pipe.IsConnected) {
                    speakers = Drain(speakers, true);
                    mic = Drain(mic, false);
                    long wanted = clock.ElapsedTicks * Input.Rate / Stopwatch.Frequency;
                    if (wanted - frames < 960) { Thread.Sleep(4); continue; }
                    // Leave room for both inputs and duplicate mono voice across the stereo mix.
                    for (int i = 0; i < 960; i++) {
                        int voice = mic == null ? 0 : mic.Take();
                        for (int channel = 0; channel < 2; channel++) {
                            int game = speakers == null ? 0 : speakers.Take();
                            int value = Math.Max(-32768, Math.Min(32767, (game * 7 + voice * 8) / 10));
                            int offset = (i * 2 + channel) * 2;
                            bytes[offset] = (byte)value;
                            bytes[offset + 1] = (byte)(value >> 8);
                        }
                    }
                    pipe.Write(bytes, 0, bytes.Length);
                    frames += 960;
                }
            } catch (IOException) { }
            catch (ObjectDisposedException) { }
            catch (Exception) { warning = "Replay audio unavailable"; }
            finally {
                if (speakers != null) speakers.Dispose();
                if (mic != null) mic.Dispose();
            }
        }

        public void Dispose() {
            stopping = true;
            pipe.Dispose();
            pump.Join(600);
        }
    }
}
'@
