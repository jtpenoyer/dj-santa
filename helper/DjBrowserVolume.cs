// Per-app volume control for DJ Elf King, compiled at runtime by DJSanta.ps1 (Add-Type).
// Windows only. Uses IAudioSessionManager2 / IAudioSessionEnumerator / ISimpleAudioVolume
// to duck the browser's Core Audio session (the process that is actually playing).
// C# 5 compatible (Windows PowerShell 5.1 CodeDom compiler).
//
// Interface definitions are audited against the Windows SDK audiopolicy.h / mmdeviceapi.h
// (method order, PreserveSig HRESULT, official IIDs). Every HRESULT is written to LastTrace;
// nothing is swallowed and reported as "0 sessions".
//
// 0d8ee59 used two widely-circulated typo IIDs, which made IAudioSessionEnumerator.GetSession
// QueryInterface fail with E_NOINTERFACE on every session:
//   WRONG IAudioSessionControl  F4B1A599-7266-4319-A8B9-C2543D26F917
//   RIGHT (SDK / NAudio)        F4B1A599-7266-4319-A8CA-E70ACB11E8CD
//   WRONG IAudioSessionControl2 bfb7ff88-7239-4fc9-8fa9-ca6e82d7e834
//   RIGHT (SDK / NAudio)        bfb7ff88-7239-4fc9-8fa2-07c950be9c6d
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

[ComImport]
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out DjIMMDeviceCollection devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out DjIMMDevice device);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out DjIMMDevice device);
    [PreserveSig] int RegisterEndpointNotificationCallback(IntPtr client);
    [PreserveSig] int UnregisterEndpointNotificationCallback(IntPtr client);
}

[ComImport]
[Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387C4E")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDeviceCollection
{
    [PreserveSig] int GetCount(out uint count);
    [PreserveSig] int Item(uint index, out DjIMMDevice device);
}

[ComImport]
[Guid("D666063F-1587-4E43-81F1-B948E807363F")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDevice
{
    [PreserveSig] int Activate(ref Guid iid, int dwClsCtx, IntPtr activationParams,
        [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    [PreserveSig] int OpenPropertyStore(int access, out DjIPropertyStore properties);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetState(out int state);
}

[ComImport]
[Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIPropertyStore
{
    [PreserveSig] int GetCount(out uint count);
    [PreserveSig] int GetAt(uint index, out DjPropertyKey key);
    [PreserveSig] int GetValue(ref DjPropertyKey key, out DjPropVariant value);
    [PreserveSig] int SetValue(ref DjPropertyKey key, ref DjPropVariant value);
    [PreserveSig] int Commit();
}

[StructLayout(LayoutKind.Sequential)]
internal struct DjPropertyKey
{
    public Guid fmtid;
    public uint pid;
}

[StructLayout(LayoutKind.Explicit)]
internal struct DjPropVariant
{
    [FieldOffset(0)] public ushort vt;
    [FieldOffset(8)] public IntPtr pointerValue;
}

// Official SDK: BFA971F1-4D5E-40BB-935E-967039BFBEE4 (audiopolicy.h). Flattened, no C# inheritance.
[ComImport]
[Guid("BFA971F1-4D5E-40BB-935E-967039BFBEE4")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionManager
{
    [PreserveSig] int GetAudioSessionControl(IntPtr sessionId, int streamFlags, out IntPtr sessionControl);
    [PreserveSig] int GetSimpleAudioVolume(IntPtr sessionId, int streamFlags, out IntPtr volume);
}

// Official SDK / NAudio: 77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F
// Flattened vtable: IAudioSessionManager methods, then GetSessionEnumerator and the rest.
// Do not inherit the ComImport base in C# (avoids a doubled vtable on some runtimes).
[ComImport]
[Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionManager2
{
    [PreserveSig] int GetAudioSessionControl(IntPtr sessionId, int streamFlags, out IntPtr sessionControl);
    [PreserveSig] int GetSimpleAudioVolume(IntPtr sessionId, int streamFlags, out IntPtr volume);
    [PreserveSig] int GetSessionEnumerator(out DjIAudioSessionEnumerator enumerator);
    [PreserveSig] int RegisterSessionNotification(IntPtr n);
    [PreserveSig] int UnregisterSessionNotification(IntPtr n);
    [PreserveSig] int RegisterDuckNotification(IntPtr sessionId, IntPtr n);
    [PreserveSig] int UnregisterDuckNotification(IntPtr n);
}

[ComImport]
[Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionEnumerator
{
    [PreserveSig] int GetCount(out int count);
    // out IntPtr so the marshaller does not QueryInterface the typo-prone IAudioSessionControl IID
    // on the way out; we QI ourselves via a cast after Marshal.GetObjectForIUnknown.
    [PreserveSig] int GetSession(int index, out IntPtr session);
}

// Official SDK / NAudio: F4B1A599-7266-4319-A8CA-E70ACB11E8CD
[ComImport]
[Guid("F4B1A599-7266-4319-A8CA-E70ACB11E8CD")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionControl
{
    [PreserveSig] int GetState(out int state);
    [PreserveSig] int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
    [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr eventContext);
    [PreserveSig] int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
    [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, IntPtr eventContext);
    [PreserveSig] int GetGroupingParam(out Guid grouping);
    [PreserveSig] int SetGroupingParam(ref Guid grouping, IntPtr eventContext);
    [PreserveSig] int RegisterAudioSessionNotification(IntPtr n);
    [PreserveSig] int UnregisterAudioSessionNotification(IntPtr n);
}

// Official SDK / NAudio: bfb7ff88-7239-4fc9-8fa2-07c950be9c6d
// Flattened: IAudioSessionControl methods, then the v2 methods. QueryInterface via a C# cast.
[ComImport]
[Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionControl2
{
    [PreserveSig] int GetState(out int state);
    [PreserveSig] int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
    [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr eventContext);
    [PreserveSig] int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
    [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, IntPtr eventContext);
    [PreserveSig] int GetGroupingParam(out Guid grouping);
    [PreserveSig] int SetGroupingParam(ref Guid grouping, IntPtr eventContext);
    [PreserveSig] int RegisterAudioSessionNotification(IntPtr n);
    [PreserveSig] int UnregisterAudioSessionNotification(IntPtr n);
    [PreserveSig] int GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetProcessId(out uint pid);
    [PreserveSig] int IsSystemSoundsSession();
    [PreserveSig] int SetDuckingPreference(int optOut);
}

[ComImport]
[Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjISimpleAudioVolume
{
    [PreserveSig] int SetMasterVolume(float level, IntPtr eventContext);
    [PreserveSig] int GetMasterVolume(out float level);
    [PreserveSig] int SetMute(int mute, IntPtr eventContext);
    [PreserveSig] int GetMute(out int mute);
}

[ComImport]
[Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioMeterInformation
{
    [PreserveSig] int GetPeakValue(out float peak);
    [PreserveSig] int GetMeteringChannelCount(out int count);
    [PreserveSig] int GetChannelsPeakValues(int count, [Out] float[] values);
    [PreserveSig] int QueryHardwareSupport(out int mask);
}

internal sealed class DjHeldSession
{
    public DjISimpleAudioVolume Volume;
    public float Original;
    public uint Pid;
    public string ProcessName;
    public string InstanceId;
    public string DeviceId;
}

// One row for the diagnostic listing (and for Hold to describe what it saw).
public sealed class DjAudioSessionRow
{
    public string Device { get; set; }
    public string DeviceId { get; set; }
    public string DefaultFor { get; set; }
    public uint Pid { get; set; }
    public string Process { get; set; }
    public uint ParentPid { get; set; }
    public string Parent { get; set; }
    public string DisplayName { get; set; }
    public string SessionId { get; set; }
    public string InstanceId { get; set; }
    public string Aumid { get; set; }
    public string State { get; set; }
    public float Peak { get; set; }
    public float Volume { get; set; }
    public string Flags { get; set; }
    public string Match { get; set; }
}

// One held set of browser audio sessions, plus helpers to find them again after a crash.
public static class DjBrowserVolume
{
    private const int eRender = 0;
    private const int eConsole = 0;
    private const int eMultimedia = 1;
    private const int DEVICE_STATE_ACTIVE = 1;
    private const int CLSCTX_ALL = 23;
    private const int STGM_READ = 0;
    private const int AudioSessionStateActive = 1;
    private const int VT_LPWSTR = 31;
    private const int PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
    private const int TH32CS_SNAPPROCESS = 0x2;
    private const int MAX_PATH = 260;

    private static readonly Guid ClsidEnumerator = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");
    private static readonly Guid IidEnumerator = new Guid("A95664D2-9614-4F35-A746-DE8DB63617E6");
    private static readonly Guid IidSessionManager = new Guid("BFA971F1-4D5E-40BB-935E-967039BFBEE4");
    private static readonly Guid IidSessionManager2 = new Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
    private static readonly Guid PkeyDeviceFriendlyNameFmtid = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0");

    private const int COINIT_APARTMENTTHREADED = 0x2;
    private static readonly StringBuilder TraceLog = new StringBuilder();

    public static string LastTrace
    {
        get { return TraceLog.ToString(); }
    }

    // Built-in tokens always accepted, even if config regex is narrower.
    // Chrome in the Volume Mixer is often "Google Chrome" with a session id
    // containing chrome.exe, sometimes under a utility PID whose name lookup fails.
    private const string BuiltInPattern =
        @"chrome|msedge|msedgewebview2|firefox|mozilla|microsoftedge|opera|brave|chromium|applemusic|amplibraryagent|itunes|appleinc";

    private static readonly List<DjHeldSession> Held = new List<DjHeldSession>();

    public static bool IsHeld { get { return Held.Count > 0; } }
    public static int HeldCount { get { return Held.Count; } }

    public static string Hold(string processRegex, string appIdHint)
    {
        return Hold(processRegex, appIdHint, "");
    }

    public static string Hold(string processRegex, string appIdHint, string extraRegex)
    {
        Release();
        List<Candidate> all = EnumerateAll();
        try
        {
            List<Candidate> matched = MatchCandidates(all, processRegex, appIdHint, extraRegex, false);
            string whyFallback = null;
            if (matched.Count == 0)
            {
                matched = FallbackPeak(all, out whyFallback);
            }
            if (matched.Count == 0)
            {
                throw new InvalidOperationException(
                    "No browser audio session matched. " + Inventory(all));
            }

            // Prefer sessions that are actually playing (Active and/or a non-zero meter).
            int best = 0;
            for (int i = 1; i < matched.Count; i++)
            {
                if (matched[i].Score > matched[best].Score) best = i;
            }
            List<Candidate> pick = new List<Candidate>();
            for (int i = 0; i < matched.Count; i++)
            {
                // Duck every active/audible match so a Chromium renderer split is not missed.
                if (matched[i].Volume == null) continue;
                if (matched[i].Active || matched[i].Peak > 0.001f) pick.Add(matched[i]);
            }
            if (pick.Count == 0)
            {
                if (matched[best].Volume != null) pick.Add(matched[best]);
                else throw new InvalidOperationException("No matched session exposed ISimpleAudioVolume. " + Inventory(all));
            }

            StringBuilder desc = new StringBuilder();
            for (int i = 0; i < pick.Count; i++)
            {
                Candidate c = pick[i];
                if (c.Volume == null)
                    throw new InvalidOperationException("Matched session has no ISimpleAudioVolume: " + Describe(c));
                float original;
                int volHr = c.Volume.GetMasterVolume(out original);
                if (volHr < 0)
                    throw new InvalidOperationException("GetMasterVolume failed: " + FormatHr(volHr));
                if (original < 0f) original = 0f;
                if (original > 1f) original = 1f;
                DjHeldSession h = new DjHeldSession();
                h.Volume = c.Volume;
                h.Original = original;
                h.Pid = c.Pid;
                h.ProcessName = c.ProcessName;
                h.InstanceId = c.InstanceId;
                h.DeviceId = c.DeviceId;
                Held.Add(h);
                if (desc.Length > 0) desc.Append(" | ");
                desc.Append("picked " + Describe(c) + " because " + c.MatchReason);
                if (whyFallback != null) desc.Append(" [" + whyFallback + "]");
            }
            return desc.ToString();
        }
        finally
        {
            for (int i = 0; i < all.Count; i++)
            {
                bool keep = false;
                for (int j = 0; j < Held.Count; j++)
                {
                    if (object.ReferenceEquals(all[i].Volume, Held[j].Volume)) { keep = true; break; }
                }
                if (!keep) SafeRelease(all[i].Volume);
            }
        }
    }

    public static string DescribeHeld()
    {
        StringBuilder desc = new StringBuilder();
        for (int i = 0; i < Held.Count; i++)
        {
            if (desc.Length > 0) desc.Append("; ");
            desc.Append(Held[i].ProcessName + " pid=" + Held[i].Pid + " original=" + Held[i].Original.ToString("0.###"));
        }
        return desc.ToString();
    }

    public static string HeldStateJson()
    {
        StringBuilder sb = new StringBuilder();
        sb.Append("{\"sessions\":[");
        for (int i = 0; i < Held.Count; i++)
        {
            if (i > 0) sb.Append(",");
            sb.Append("{\"pid\":").Append(Held[i].Pid)
              .Append(",\"process\":\"").Append(Escape(Held[i].ProcessName)).Append("\"")
              .Append(",\"instanceId\":\"").Append(Escape(Held[i].InstanceId)).Append("\"")
              .Append(",\"original\":").Append(Held[i].Original.ToString(System.Globalization.CultureInfo.InvariantCulture))
              .Append("}");
        }
        sb.Append("]}");
        return sb.ToString();
    }

    public static void SetRelative(float factor)
    {
        if (factor < 0f) factor = 0f;
        if (factor > 1f) factor = 1f;
        for (int i = 0; i < Held.Count; i++)
        {
            float v = Held[i].Original * factor;
            if (v < 0f) v = 0f;
            if (v > 1f) v = 1f;
            int hr = Held[i].Volume.SetMasterVolume(v, IntPtr.Zero);
            if (hr < 0) throw new InvalidOperationException("SetMasterVolume failed: " + FormatHr(hr));
        }
    }

    public static void Restore()
    {
        Exception first = null;
        for (int i = 0; i < Held.Count; i++)
        {
            try
            {
                int hr = Held[i].Volume.SetMasterVolume(Held[i].Original, IntPtr.Zero);
                if (hr < 0) throw new InvalidOperationException("SetMasterVolume failed: " + FormatHr(hr));
            }
            catch (Exception ex) { if (first == null) first = ex; }
        }
        Release();
        if (first != null) throw new InvalidOperationException("Restore volume failed: " + first.Message, first);
    }

    public static void Release()
    {
        for (int i = 0; i < Held.Count; i++) SafeRelease(Held[i].Volume);
        Held.Clear();
    }

    // After a crash: find sessions again by instance id (or pid) across every render device.
    public static string RestoreSaved(string instanceId, uint pid, float original, string processRegex)
    {
        if (original < 0f) original = 0f;
        if (original > 1f) original = 1f;
        List<Candidate> found = EnumerateAll();
        Candidate match = null;
        for (int i = 0; i < found.Count; i++)
        {
            if (!string.IsNullOrEmpty(instanceId) && found[i].InstanceId == instanceId) { match = found[i]; break; }
        }
        if (match == null && pid > 0)
        {
            for (int i = 0; i < found.Count; i++)
            {
                if (found[i].Pid == pid) { match = found[i]; break; }
            }
        }
        string result = "";
        if (match != null)
        {
            if (match.Volume == null)
            {
                result = Describe(match) + " has no ISimpleAudioVolume";
            }
            else
            {
                int hr = match.Volume.SetMasterVolume(original, IntPtr.Zero);
                if (hr < 0) throw new InvalidOperationException("Restore SetMasterVolume failed: " + FormatHr(hr));
                result = Describe(match) + " restored to " + original.ToString("0.###");
            }
        }
        for (int i = 0; i < found.Count; i++) SafeRelease(found[i].Volume);
        return result;
    }

    public static string Probe(string processRegex, string appIdHint)
    {
        return Probe(processRegex, appIdHint, "");
    }

    public static string Probe(string processRegex, string appIdHint, string extraRegex)
    {
        List<Candidate> all = EnumerateAll();
        List<Candidate> matched = MatchCandidates(all, processRegex, appIdHint, extraRegex, false);
        StringBuilder desc = new StringBuilder();
        desc.Append(matched.Count.ToString() + " matched of " + all.Count.ToString() + " session(s)");
        for (int i = 0; i < matched.Count; i++)
        {
            desc.Append("; " + Describe(matched[i]) + " because " + matched[i].MatchReason);
        }
        for (int i = 0; i < all.Count; i++) SafeRelease(all[i].Volume);
        return desc.ToString();
    }

    // Full inventory for List-AudioSessions.ps1 (and the Hold failure message).
    // ---- Spot audibility diagnostics (dry run 3: spot 2 logged played=True but Jeff heard nothing) ----
    // Read-only except OwnRepair(): meters the HELPER's own audio session (the voice clip is rendered by this
    // process) so the log can say whether the clip produced sound, and which music sessions were held/ducked.
    private static DjISimpleAudioVolume OwnVol;
    private static DjIAudioMeterInformation OwnMeter;

    private static uint OwnPid()
    {
        try { return (uint)Process.GetCurrentProcess().Id; } catch { return 0; }
    }

    // Find this process's render session (the clip must be playing, or it may not exist yet).
    // Returns a one-line description, or "" when no session of this process exists on any render device.
    public static string OwnMeterOpen()
    {
        OwnMeterClose();
        uint me = OwnPid();
        if (me == 0) return "";
        List<Candidate> all = EnumerateAll();
        Candidate pick = null;
        for (int i = 0; i < all.Count; i++)
        {
            Candidate c = all[i];
            if (c.IsSystemSounds || c.Pid != me || c.Volume == null) continue;
            if (pick == null || (c.Active && !pick.Active)) pick = c;
        }
        string desc = "";
        if (pick != null)
        {
            OwnVol = pick.Volume;
            OwnMeter = (object)pick.Volume as DjIAudioMeterInformation;
            int mute = 0;
            try { pick.Volume.GetMute(out mute); } catch { }
            desc = "own session " + pick.ProcessName + " pid=" + pick.Pid.ToString()
                + " " + pick.State.ToString() + " volume=" + pick.CurrentVolume.ToString("0.##")
                + " muted=" + (mute != 0 ? "YES" : "no")
                + " meter=" + (OwnMeter != null ? "ok" : "MISSING")
                + " device='" + pick.DeviceName + "'" + (string.IsNullOrEmpty(pick.DefaultFor) ? "" : " (default " + pick.DefaultFor + ")");
        }
        for (int i = 0; i < all.Count; i++)
        {
            if (pick != null && object.ReferenceEquals(all[i].Volume, pick.Volume)) continue;
            SafeRelease(all[i].Volume);
        }
        return desc;
    }

    // Peak of this process's session right now (0..1), or -1 when no meter is open.
    public static float OwnMeterPeak()
    {
        if (OwnMeter == null) return -1f;
        float peak = 0f;
        try
        {
            int hr = OwnMeter.GetPeakValue(out peak);
            if (hr < 0) return -1f;
        }
        catch { return -1f; }
        return peak;
    }

    public static void OwnMeterClose()
    {
        if (OwnVol != null) SafeRelease(OwnVol);
        OwnVol = null;
        OwnMeter = null;
    }

    // Unmute this process's session and put its volume at 100% (a muted or lowered session would silence the voice).
    // Returns what was changed, or "" when nothing needed changing / no session is open.
    public static string OwnRepair()
    {
        if (OwnVol == null) return "";
        StringBuilder sb = new StringBuilder();
        try
        {
            int mute = 0;
            OwnVol.GetMute(out mute);
            if (mute != 0) { OwnVol.SetMute(0, IntPtr.Zero); sb.Append("unmuted own session; "); }
            float v = 1f;
            OwnVol.GetMasterVolume(out v);
            if (v < 0.99f) { OwnVol.SetMasterVolume(1.0f, IntPtr.Zero); sb.Append("own session volume " + v.ToString("0.##") + " -> 1.00; "); }
        }
        catch (Exception ex) { sb.Append("repair error: " + ex.Message); }
        return sb.ToString();
    }

    // The music sessions currently held for ducking, with their volume right now.
    public static string DescribeHeldNow()
    {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < Held.Count; i++)
        {
            if (sb.Length > 0) sb.Append("; ");
            float now = -1f;
            int mute = 0;
            try { Held[i].Volume.GetMasterVolume(out now); } catch { }
            try { Held[i].Volume.GetMute(out mute); } catch { }
            sb.Append(Held[i].ProcessName + " pid=" + Held[i].Pid.ToString() + " original=" + Held[i].Original.ToString("0.##")
                + " now=" + (now < 0f ? "?" : now.ToString("0.##")) + (mute != 0 ? " MUTED" : ""));
        }
        return sb.Length == 0 ? "(none held)" : sb.ToString();
    }

    private static bool SameSession(DjHeldSession h, Candidate c)
    {
        if (!string.IsNullOrEmpty(h.InstanceId) && !string.IsNullOrEmpty(c.InstanceId))
            return string.Equals(h.InstanceId, c.InstanceId, StringComparison.OrdinalIgnoreCase);
        return h.Pid == c.Pid && string.Equals(h.DeviceId ?? "", c.DeviceId ?? "", StringComparison.OrdinalIgnoreCase);
    }

    // The duck level the held music is at right now (held session volume / its original), 1 if unknown.
    public static float CurrentFactor()
    {
        for (int i = 0; i < Held.Count; i++)
        {
            if (Held[i].Original <= 0.001f || Held[i].Volume == null) continue;
            float now = -1f;
            try { if (Held[i].Volume.GetMasterVolume(out now) < 0) continue; } catch { continue; }
            float f = now / Held[i].Original;
            if (f < 0f) f = 0f;
            if (f > 1f) f = 1f;
            return f;
        }
        return 1f;
    }

    // Mid-spot: a song change can open a NEW browser audio session (another renderer pid, another device) that the
    // hold at spot start did not see. Adopt every newly Active browser/music session that is not held yet: record its
    // own original volume, set it to original * factor (the current duck level, or 0 when paused), and add it to Held so
    // Restore() puts it back at spot end. Never the helper's own pid. Sessions on a device where no held session lives
    // are adopted only if the session itself belongs to a browser/music app (MatchCandidates), i.e. the browser is on that device.
    public static string AdoptNewSessions(string processRegex, string appIdHint, string extraRegex, float factor)
    {
        if (Held.Count == 0) return "";
        if (factor < 0f) factor = 0f;
        if (factor > 1f) factor = 1f;
        int helperPid = 0;
        try { helperPid = Process.GetCurrentProcess().Id; } catch { }
        List<Candidate> all = EnumerateAll();
        StringBuilder adopted = new StringBuilder();
        try
        {
            List<Candidate> matched = MatchCandidates(all, processRegex, appIdHint, extraRegex, false);
            for (int i = 0; i < matched.Count; i++)
            {
                Candidate c = matched[i];
                if (c.Volume == null) continue;
                if (helperPid > 0 && c.Pid == (uint)helperPid) continue;
                if (IsHelperProcess(c.ProcessName)) continue;
                if (!(c.Active || c.Peak > 0.001f)) continue;
                bool already = false;
                for (int j = 0; j < Held.Count; j++) { if (SameSession(Held[j], c)) { already = true; break; } }
                if (already) continue;
                // Device rule: only devices a held session lives on, unless this browser/music session is on that other
                // device (matched already means it is a browser/music app, so Chrome on another device is adopted).
                float original;
                if (c.Volume.GetMasterVolume(out original) < 0) continue;
                if (original < 0f) original = 0f;
                if (original > 1f) original = 1f;
                float target = original * factor;
                if (c.Volume.SetMasterVolume(target, IntPtr.Zero) < 0) continue;
                DjHeldSession h = new DjHeldSession();
                h.Volume = c.Volume;
                h.Original = original;
                h.Pid = c.Pid;
                h.ProcessName = c.ProcessName;
                h.InstanceId = c.InstanceId;
                h.DeviceId = c.DeviceId;
                Held.Add(h);
                if (adopted.Length > 0) adopted.Append(" | ");
                adopted.Append(Describe(c) + " original=" + original.ToString("0.##") + " -> " + target.ToString("0.##"));
            }
        }
        finally
        {
            for (int i = 0; i < all.Count; i++)
            {
                bool keep = false;
                for (int j = 0; j < Held.Count; j++)
                {
                    if (object.ReferenceEquals(all[i].Volume, Held[j].Volume)) { keep = true; break; }
                }
                if (!keep) SafeRelease(all[i].Volume);
            }
        }
        return adopted.ToString();
    }

    // One line per render session (system sounds skipped): process, state, peak, volume, mute, device; HELPER / HELD tags.
    public static string SessionsBrief(int max)
    {
        uint me = OwnPid();
        List<Candidate> all = EnumerateAll();
        StringBuilder sb = new StringBuilder();
        int n = 0;
        for (int i = 0; i < all.Count; i++)
        {
            Candidate c = all[i];
            if (!c.IsSystemSounds && n < max)
            {
                bool held = false;
                for (int j = 0; j < Held.Count; j++)
                {
                    if (Held[j].Pid == c.Pid && string.Equals(Held[j].InstanceId, c.InstanceId, StringComparison.OrdinalIgnoreCase)) { held = true; break; }
                }
                int mute = 0;
                if (c.Volume != null) { try { c.Volume.GetMute(out mute); } catch { } }
                if (sb.Length > 0) sb.Append(" | ");
                sb.Append(c.ProcessName + "#" + c.Pid.ToString()
                    + (me != 0 && c.Pid == me ? "[HELPER]" : "") + (held ? "[HELD]" : "")
                    + " " + (c.Active ? "Active" : (c.State == 2 ? "Expired" : "Inactive"))
                    + " peak=" + c.Peak.ToString("0.###") + " vol=" + c.CurrentVolume.ToString("0.##")
                    + (mute != 0 ? " MUTED" : "") + " dev='" + c.DeviceName + "'");
                n++;
            }
            SafeRelease(c.Volume);
        }
        return sb.Length == 0 ? "(no render sessions found)" : sb.ToString();
    }

    // Friendly name of the default (multimedia) render device: where the voice clip is sent.
    public static string DefaultRenderName()
    {
        DjIMMDeviceEnumerator enumerator = null;
        DjIMMDevice dev = null;
        try
        {
            enumerator = CreateEnumerator();
            int hr = enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia, out dev);
            if (hr < 0 || dev == null) return "(no default render device: " + FormatHr(hr) + ")";
            string id = "";
            dev.GetId(out id);
            return SafeFriendlyName(dev, id);
        }
        catch (Exception ex) { return "(error: " + ex.Message + ")"; }
        finally { SafeRelease(dev); SafeRelease(enumerator); }
    }

    public static DjAudioSessionRow[] ListSessions()
    {
        List<Candidate> all = EnumerateAll();
        MatchCandidates(all, "", "", "", true);
        DjAudioSessionRow[] rows = new DjAudioSessionRow[all.Count];
        for (int i = 0; i < all.Count; i++)
        {
            Candidate c = all[i];
            DjAudioSessionRow r = new DjAudioSessionRow();
            r.Device = c.DeviceName;
            r.DeviceId = c.DeviceId;
            r.DefaultFor = c.DefaultFor;
            r.Pid = c.Pid;
            r.Process = c.ProcessName;
            r.ParentPid = c.ParentPid;
            r.Parent = c.ParentName;
            r.DisplayName = c.DisplayName;
            r.SessionId = c.SessionId;
            r.InstanceId = c.InstanceId;
            r.Aumid = c.Aumid;
            r.State = c.Active ? "Active" : (c.State == 2 ? "Expired" : "Inactive");
            r.Peak = c.Peak;
            r.Volume = c.CurrentVolume;
            r.Flags = c.IsSystemSounds ? "system-sounds" : "";
            r.Match = c.MatchReason ?? "";
            rows[i] = r;
            SafeRelease(c.Volume);
        }
        return rows;
    }

    public static string ListSessionsText()
    {
        DjAudioSessionRow[] rows = ListSessions();
        StringBuilder sb = new StringBuilder();
        sb.AppendLine("=== Core Audio enumeration trace (HRESULT + device/session counts) ===");
        string tr = LastTrace;
        if (string.IsNullOrEmpty(tr)) sb.AppendLine("(no trace)");
        else sb.Append(tr);
        if (!string.IsNullOrEmpty(tr) && !tr.EndsWith("\n") && !tr.EndsWith("\r\n")) sb.AppendLine();
        sb.AppendLine("=== session list ===");
        sb.AppendLine("Core Audio render sessions (" + rows.Length.ToString() + ")");
        sb.AppendLine("Run this while Apple Music is playing, then send the log or a screenshot.");
        sb.AppendLine("");
        if (rows.Length == 0)
        {
            sb.AppendLine("No sessions were found on any active render device.");
            sb.AppendLine("If the trace above shows E_NOINTERFACE or a failed Activate, send this whole dump.");
            return sb.ToString();
        }
        for (int i = 0; i < rows.Length; i++)
        {
            DjAudioSessionRow r = rows[i];
            sb.AppendLine("---- session " + (i + 1).ToString() + " ----");
            sb.AppendLine("  device:     " + NullToDash(r.Device)
                + (string.IsNullOrEmpty(r.DefaultFor) ? "" : "  [default " + r.DefaultFor + "]"));
            sb.AppendLine("  device id:  " + NullToDash(r.DeviceId));
            sb.AppendLine("  process:    " + NullToDash(r.Process) + "  pid=" + r.Pid.ToString()
                + (r.ParentPid > 0 ? "  parent=" + NullToDash(r.Parent) + " pid=" + r.ParentPid.ToString() : ""));
            sb.AppendLine("  display:    " + NullToDash(r.DisplayName));
            sb.AppendLine("  state:      " + NullToDash(r.State)
                + "  peak=" + r.Peak.ToString("0.###")
                + "  volume=" + r.Volume.ToString("0.###")
                + (string.IsNullOrEmpty(r.Flags) ? "" : "  " + r.Flags));
            sb.AppendLine("  session id: " + NullToDash(r.SessionId));
            sb.AppendLine("  instance:   " + NullToDash(r.InstanceId));
            sb.AppendLine("  aumid:      " + NullToDash(r.Aumid));
            if (!string.IsNullOrEmpty(r.Match)) sb.AppendLine("  would match:" + r.Match);
            sb.AppendLine("");
        }
        return sb.ToString();
    }

    private sealed class Candidate
    {
        public DjISimpleAudioVolume Volume;
        public uint Pid;
        public uint ParentPid;
        public string ProcessName;
        public string ParentName;
        public string DisplayName;
        public string SessionId;
        public string InstanceId;
        public string Aumid;
        public string DeviceName;
        public string DeviceId;
        public string DefaultFor;
        public float Peak;
        public float CurrentVolume;
        public int State;
        public bool Active;
        public bool IsSystemSounds;
        public int Score;
        public string MatchReason;
    }

    private sealed class ProcInfo
    {
        public uint Pid;
        public uint ParentPid;
        public string Name;
        public string ImagePath;
        public string Aumid;
    }

    private sealed class DeviceRef
    {
        public DjIMMDevice Device;
        public string Id;
        public string Name;
        public string DefaultFor;
    }

    private static void ResetTrace()
    {
        TraceLog.Length = 0;
        TraceLine("Interface IIDs (Windows SDK audiopolicy.h / mmdeviceapi.h):");
        TraceLine("  IMMDeviceEnumerator      A95664D2-9614-4F35-A746-DE8DB63617E6");
        TraceLine("  IMMDevice                D666063F-1587-4E43-81F1-B948E807363F");
        TraceLine("  IAudioSessionManager     BFA971F1-4D5E-40BB-935E-967039BFBEE4");
        TraceLine("  IAudioSessionManager2    77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
        TraceLine("  IAudioSessionEnumerator  E2F5BB11-0570-40CA-ACDD-3AA01277DEE8");
        TraceLine("  IAudioSessionControl     F4B1A599-7266-4319-A8CA-E70ACB11E8CD");
        TraceLine("  IAudioSessionControl2    bfb7ff88-7239-4fc9-8fa2-07c950be9c6d");
        TraceLine("  ISimpleAudioVolume       87CE5498-68D6-44E5-9215-6DA47EF883D8");
        TraceLine("  IAudioMeterInformation   C02216F6-8C67-4B5B-9D00-D008E73E0064");
        TraceLine("  CLSCTX_ALL=" + CLSCTX_ALL.ToString() + "  eRender=" + eRender.ToString()
            + "  DEVICE_STATE_ACTIVE=" + DEVICE_STATE_ACTIVE.ToString());
    }

    private static void TraceLine(string message)
    {
        TraceLog.AppendLine(message);
    }

    private static string FormatHr(int hr)
    {
        uint u = unchecked((uint)hr);
        string name = "HRESULT";
        if (hr == 0) name = "S_OK";
        else if (hr == 1) name = "S_FALSE";
        else if (u == 0x80004002) name = "E_NOINTERFACE";
        else if (u == 0x80004001) name = "E_NOTIMPL";
        else if (u == 0x80004003) name = "E_POINTER";
        else if (u == 0x80004005) name = "E_FAIL";
        else if (u == 0x80070057) name = "E_INVALIDARG";
        else if (u == 0x80070005) name = "E_ACCESSDENIED";
        else if (u == 0x80040154) name = "REGDB_E_CLASSNOTREG";
        else if (u == 0x80010106) name = "RPC_E_CHANGED_MODE";
        return name + " 0x" + u.ToString("X8") + " (" + hr.ToString() + ")";
    }

    private static List<Candidate> EnumerateAll()
    {
        ResetTrace();
        Dictionary<uint, ProcInfo> procs = SnapshotProcesses();
        TraceLine("Process snapshot: " + procs.Count.ToString() + " process(es)");
        List<Candidate> list = new List<Candidate>();
        DjIMMDeviceEnumerator enumerator = null;
        try
        {
            enumerator = CreateEnumerator();

            string defMulti = SafeDefaultId(enumerator, eMultimedia, "multimedia");
            string defConsole = SafeDefaultId(enumerator, eConsole, "console");
            TraceLine("Default render multimedia id: " + (string.IsNullOrEmpty(defMulti) ? "(none)" : defMulti));
            TraceLine("Default render console id:    " + (string.IsNullOrEmpty(defConsole) ? "(none)" : defConsole));

            Dictionary<string, bool> seenDevice = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            List<DeviceRef> devices = new List<DeviceRef>();

            CollectActiveRenderDevices(enumerator, devices, seenDevice);
            AddDefaultDevice(enumerator, eMultimedia, "multimedia", devices, seenDevice);
            AddDefaultDevice(enumerator, eConsole, "console", devices, seenDevice);
            TraceLine("Render devices collected: " + devices.Count.ToString());

            for (int d = 0; d < devices.Count; d++)
            {
                if (devices[d].Id == defMulti) devices[d].DefaultFor = AppendFlag(devices[d].DefaultFor, "multimedia");
                if (devices[d].Id == defConsole) devices[d].DefaultFor = AppendFlag(devices[d].DefaultFor, "console");
                CollectSessionsOnDevice(devices[d], procs, list);
            }
            TraceLine("Total sessions listed: " + list.Count.ToString());
        }
        catch (Exception ex)
        {
            TraceLine("EnumerateAll exception: " + ex.GetType().FullName + ": " + ex.Message);
            // Do not rethrow: ListSessionsText must still print LastTrace (raw HRESULTs).
        }
        finally
        {
            SafeRelease(enumerator);
        }
        return list;
    }

    private static DjIMMDeviceEnumerator CreateEnumerator()
    {
        int hrInit = CoInitializeEx(IntPtr.Zero, COINIT_APARTMENTTHREADED);
        TraceLine("CoInitializeEx(APARTMENTTHREADED): " + FormatHr(hrInit));

        Guid clsid = ClsidEnumerator;
        Guid iid = IidEnumerator;
        object raw = null;
        int hr = CoCreateInstance(ref clsid, IntPtr.Zero, CLSCTX_ALL, ref iid, out raw);
        TraceLine("CoCreateInstance(MMDeviceEnumerator, CLSCTX_ALL): " + FormatHr(hr)
            + (raw == null ? "  punk=null" : "  punk=ok"));
        if (hr < 0 || raw == null)
        {
            Type t = Type.GetTypeFromCLSID(ClsidEnumerator, false);
            TraceLine("Type.GetTypeFromCLSID fallback: " + (t == null ? "null" : t.FullName));
            if (t == null)
                throw new InvalidOperationException("Core Audio MMDeviceEnumerator is not available. " + FormatHr(hr));
            raw = Activator.CreateInstance(t);
        }
        DjIMMDeviceEnumerator en = raw as DjIMMDeviceEnumerator;
        if (en == null)
            throw new InvalidOperationException("QueryInterface IMMDeviceEnumerator failed. " + FormatHr(hr));
        return en;
    }

    private static void CollectActiveRenderDevices(DjIMMDeviceEnumerator enumerator, List<DeviceRef> devices, Dictionary<string, bool> seen)
    {
        DjIMMDeviceCollection col = null;
        try
        {
            int hr = enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, out col);
            TraceLine("EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE): " + FormatHr(hr)
                + (col == null ? "  collection=null" : "  collection=ok"));
            if (hr < 0)
            {
                TraceLine("  (active-render enumeration failed; will still try default endpoints)");
                return;
            }
            if (col == null) return;
            uint n = 0;
            hr = col.GetCount(out n);
            TraceLine("  IMMDeviceCollection.GetCount: " + FormatHr(hr) + "  count=" + n.ToString());
            if (hr < 0) return;
            for (uint i = 0; i < n; i++)
            {
                DjIMMDevice dev = null;
                hr = col.Item(i, out dev);
                TraceLine("  collection.Item[" + i.ToString() + "]: " + FormatHr(hr)
                    + (dev == null ? "  device=null" : "  device=ok"));
                if (hr < 0 || dev == null)
                {
                    SafeRelease(dev);
                    continue;
                }
                AddDevice(dev, "", devices, seen);
            }
        }
        catch (Exception ex)
        {
            TraceLine("CollectActiveRenderDevices exception: " + ex.GetType().FullName + ": " + ex.Message);
        }
        finally
        {
            SafeRelease(col);
        }
    }

    private static void AddDefaultDevice(DjIMMDeviceEnumerator enumerator, int role, string label, List<DeviceRef> devices, Dictionary<string, bool> seen)
    {
        DjIMMDevice dev = null;
        try
        {
            int hr = enumerator.GetDefaultAudioEndpoint(eRender, role, out dev);
            TraceLine("GetDefaultAudioEndpoint(eRender, " + label + "): " + FormatHr(hr)
                + (dev == null ? "  device=null" : "  device=ok"));
            if (hr < 0 || dev == null)
            {
                SafeRelease(dev);
                return;
            }
            AddDevice(dev, label, devices, seen);
        }
        catch (Exception ex)
        {
            TraceLine("AddDefaultDevice(" + label + ") exception: " + ex.GetType().FullName + ": " + ex.Message);
            SafeRelease(dev);
        }
    }

    private static void AddDevice(DjIMMDevice dev, string defaultFor, List<DeviceRef> devices, Dictionary<string, bool> seen)
    {
        if (dev == null) return;
        string id = "";
        int hr = dev.GetId(out id);
        TraceLine("  IMMDevice.GetId: " + FormatHr(hr) + "  id=" + (string.IsNullOrEmpty(id) ? "(empty)" : id));
        if (hr < 0 || string.IsNullOrEmpty(id)) id = Guid.NewGuid().ToString();
        if (seen.ContainsKey(id))
        {
            if (!string.IsNullOrEmpty(defaultFor))
            {
                for (int i = 0; i < devices.Count; i++)
                {
                    if (string.Equals(devices[i].Id, id, StringComparison.OrdinalIgnoreCase))
                    {
                        devices[i].DefaultFor = AppendFlag(devices[i].DefaultFor, defaultFor);
                        break;
                    }
                }
            }
            SafeRelease(dev);
            return;
        }
        seen[id] = true;
        DeviceRef r = new DeviceRef();
        r.Device = dev;
        r.Id = id;
        r.Name = SafeFriendlyName(dev, id);
        r.DefaultFor = defaultFor ?? "";
        devices.Add(r);
        TraceLine("  added device: " + r.Name + "  defaultFor=" + (string.IsNullOrEmpty(r.DefaultFor) ? "-" : r.DefaultFor));
    }

    private static void CollectSessionsOnDevice(DeviceRef dev, Dictionary<uint, ProcInfo> procs, List<Candidate> list)
    {
        DjIAudioSessionManager2 manager = null;
        DjIAudioSessionEnumerator sessions = null;
        int before = list.Count;
        try
        {
            TraceLine("Device '" + dev.Name + "' (" + dev.Id + "):");
            object raw = null;
            Guid iid = IidSessionManager2;
            int hr = dev.Device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out raw);
            TraceLine("  Activate(IAudioSessionManager2, CLSCTX_ALL): " + FormatHr(hr)
                + (raw == null ? "  punk=null" : "  punk=ok"));
            if (hr < 0 || raw == null)
            {
                raw = null;
                iid = IidSessionManager;
                hr = dev.Device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out raw);
                TraceLine("  Activate(IAudioSessionManager, CLSCTX_ALL): " + FormatHr(hr)
                    + (raw == null ? "  punk=null" : "  punk=ok"));
            }
            if (hr < 0 || raw == null)
            {
                TraceLine("  no session manager on this device; skipping");
                return;
            }
            manager = raw as DjIAudioSessionManager2;
            TraceLine("  QI IAudioSessionManager2 via cast: " + (manager != null ? "ok" : "FAILED"));
            if (manager == null)
            {
                TraceLine("  skipping device (QueryInterface IAudioSessionManager2 failed)");
                return;
            }
            hr = manager.GetSessionEnumerator(out sessions);
            TraceLine("  GetSessionEnumerator: " + FormatHr(hr)
                + (sessions == null ? "  enum=null" : "  enum=ok"));
            if (hr < 0 || sessions == null) return;
            int count = 0;
            hr = sessions.GetCount(out count);
            TraceLine("  IAudioSessionEnumerator.GetCount: " + FormatHr(hr) + "  count=" + count.ToString());
            if (hr < 0) return;
            for (int i = 0; i < count; i++)
            {
                IntPtr pSession = IntPtr.Zero;
                hr = sessions.GetSession(i, out pSession);
                TraceLine("  GetSession[" + i.ToString() + "]: " + FormatHr(hr)
                    + "  ptr=" + (pSession == IntPtr.Zero ? "null" : pSession.ToString("X")));
                if (hr < 0 || pSession == IntPtr.Zero) continue;
                object unk = null;
                try
                {
                    unk = Marshal.GetObjectForIUnknown(pSession);
                }
                finally
                {
                    try { Marshal.Release(pSession); } catch { }
                }
                Candidate c = ReadCandidate(unk, dev, procs, i);
                if (c != null) list.Add(c);
            }
        }
        catch (Exception ex)
        {
            TraceLine("  CollectSessionsOnDevice exception: " + ex.GetType().FullName + ": " + ex.Message);
        }
        finally
        {
            SafeRelease(sessions);
            SafeRelease(manager);
            SafeRelease(dev.Device);
            dev.Device = null;
        }
        TraceLine("  sessions added from this device: " + (list.Count - before).ToString());
    }

    private static Candidate ReadCandidate(object unk, DeviceRef dev, Dictionary<uint, ProcInfo> procs, int index)
    {
        if (unk == null)
        {
            TraceLine("    session[" + index.ToString() + "]: GetObjectForIUnknown returned null");
            return null;
        }
        // QueryInterface via casts (RCW), never a typo IID baked into GetSession's out type.
        DjIAudioSessionControl ctl = unk as DjIAudioSessionControl;
        DjIAudioSessionControl2 ctl2 = unk as DjIAudioSessionControl2;
        DjISimpleAudioVolume vol = unk as DjISimpleAudioVolume;
        DjIAudioMeterInformation meter = unk as DjIAudioMeterInformation;
        TraceLine("    session[" + index.ToString() + "] QI: IAudioSessionControl=" + (ctl != null ? "ok" : "FAIL")
            + "  IAudioSessionControl2=" + (ctl2 != null ? "ok" : "FAIL")
            + "  ISimpleAudioVolume=" + (vol != null ? "ok" : "FAIL")
            + "  IAudioMeterInformation=" + (meter != null ? "ok" : "FAIL"));

        uint pid = 0;
        if (ctl2 != null)
        {
            int hr = ctl2.GetProcessId(out pid);
            TraceLine("      GetProcessId: " + FormatHr(hr) + "  pid=" + pid.ToString());
            if (hr < 0) pid = 0;
        }

        string display = "";
        if (ctl != null)
        {
            int hr = ctl.GetDisplayName(out display);
            TraceLine("      IAudioSessionControl.GetDisplayName: " + FormatHr(hr) + "  '" + (display ?? "") + "'");
            if (hr < 0) display = "";
        }
        else if (ctl2 != null)
        {
            int hr = ctl2.GetDisplayName(out display);
            TraceLine("      IAudioSessionControl2.GetDisplayName: " + FormatHr(hr) + "  '" + (display ?? "") + "'");
            if (hr < 0) display = "";
        }
        if (display == null) display = "";

        string sessionId = "";
        string instanceId = "";
        int state = 0;
        bool system = false;
        if (ctl2 != null)
        {
            int hr = ctl2.GetSessionIdentifier(out sessionId);
            TraceLine("      GetSessionIdentifier: " + FormatHr(hr));
            if (hr < 0) sessionId = "";
            hr = ctl2.GetSessionInstanceIdentifier(out instanceId);
            TraceLine("      GetSessionInstanceIdentifier: " + FormatHr(hr));
            if (hr < 0) instanceId = "";
            hr = ctl2.GetState(out state);
            TraceLine("      GetState: " + FormatHr(hr) + "  state=" + state.ToString());
            if (hr < 0) state = 0;
            hr = ctl2.IsSystemSoundsSession();
            // S_OK (0) = yes, S_FALSE (1) = no. Negative is an error.
            if (hr < 0) TraceLine("      IsSystemSoundsSession: " + FormatHr(hr));
            else system = (hr == 0);
        }
        else if (ctl != null)
        {
            int hr = ctl.GetState(out state);
            TraceLine("      IAudioSessionControl.GetState: " + FormatHr(hr) + "  state=" + state.ToString());
            if (hr < 0) state = 0;
        }
        if (sessionId == null) sessionId = "";
        if (instanceId == null) instanceId = "";

        float peak = 0f;
        if (meter != null)
        {
            int hr = meter.GetPeakValue(out peak);
            if (hr < 0)
            {
                TraceLine("      GetPeakValue: " + FormatHr(hr));
                peak = 0f;
            }
        }
        float curVol = 1f;
        if (vol != null)
        {
            int hr = vol.GetMasterVolume(out curVol);
            TraceLine("      GetMasterVolume: " + FormatHr(hr) + "  vol=" + curVol.ToString("0.###"));
            if (hr < 0) curVol = 1f;
        }
        else
        {
            TraceLine("      ISimpleAudioVolume missing; session is still listed (volume cannot be set)");
        }

        ProcInfo info = null;
        if (pid > 0 && procs.ContainsKey(pid)) info = procs[pid];
        string pname = info != null ? info.Name : NameOf(pid);
        string image = info != null ? info.ImagePath : "";
        if (string.IsNullOrEmpty(pname) && pid > 0) pname = NameOf(pid);
        if (string.IsNullOrEmpty(image) && pid > 0) image = ImagePathOf(pid);

        uint parentPid = 0;
        string parentName = "";
        string aumid = "";
        if (info != null)
        {
            parentPid = info.ParentPid;
            aumid = info.Aumid ?? "";
        }
        if (parentPid == 0 && pid > 0 && procs.ContainsKey(pid)) parentPid = procs[pid].ParentPid;
        if (parentPid > 0)
        {
            if (procs.ContainsKey(parentPid)) parentName = procs[parentPid].Name;
            if (string.IsNullOrEmpty(parentName)) parentName = NameOf(parentPid);
        }
        // Walk a couple of parents so a Chrome utility process still counts as Chrome.
        uint walk = parentPid;
        int hops = 0;
        while (hops < 6 && walk > 0 && procs.ContainsKey(walk))
        {
            ProcInfo p = procs[walk];
            if (string.IsNullOrEmpty(parentName)) parentName = p.Name;
            if (string.IsNullOrEmpty(aumid) && !string.IsNullOrEmpty(p.Aumid)) aumid = p.Aumid;
            walk = p.ParentPid;
            hops++;
        }
        if (string.IsNullOrEmpty(aumid) && pid > 0) aumid = AumidOf(pid);

        Candidate c = new Candidate();
        c.Volume = vol;
        c.Pid = pid;
        c.ParentPid = parentPid;
        c.ProcessName = pname ?? "";
        c.ParentName = parentName ?? "";
        c.DisplayName = display;
        c.SessionId = sessionId;
        c.InstanceId = instanceId ?? "";
        c.Aumid = aumid ?? "";
        c.DeviceName = dev.Name;
        c.DeviceId = dev.Id;
        c.DefaultFor = dev.DefaultFor ?? "";
        c.Peak = peak;
        c.CurrentVolume = curVol;
        c.State = state;
        c.Active = (state == AudioSessionStateActive);
        c.IsSystemSounds = system;
        c.Score = 0;
        c.MatchReason = null;
        if (string.IsNullOrEmpty(c.ProcessName) && !string.IsNullOrEmpty(image))
            c.ProcessName = BaseName(image);
        // Keep the COM objects for ISimpleAudioVolume alive; other RCWs share the same COM identity
        // and are released with Volume (or with unk if Volume is missing).
        if (c.Volume == null)
        {
            // Nothing to hold for ducking, but the row is still useful in the dump.
            SafeRelease(unk);
        }
        return c;
    }

    private static List<Candidate> MatchCandidates(List<Candidate> all, string processRegex, string appIdHint, string extraRegex, bool annotateAll)
    {
        Regex userRx = Compile(processRegex);
        Regex extraRx = Compile(extraRegex);
        Regex builtIn = new Regex(BuiltInPattern, RegexOptions.IgnoreCase);
        string hint = appIdHint ?? "";
        List<string> hintTokens = HintTokens(hint);
        int helperPid = 0;
        try { helperPid = Process.GetCurrentProcess().Id; } catch { }

        List<Candidate> matched = new List<Candidate>();
        for (int i = 0; i < all.Count; i++)
        {
            Candidate c = all[i];
            if (c.IsSystemSounds) { if (annotateAll) c.MatchReason = ""; continue; }
            // The helper's own session (the voice clip) is never a music session: never hold or duck it.
            if (!annotateAll && helperPid > 0 && c.Pid == (uint)helperPid) continue;

            string reason = null;
            int bonus = 0;

            // 1. Process name (GetProcessById / image path), with error handling already applied.
            if (userRx != null && !string.IsNullOrEmpty(c.ProcessName) && userRx.IsMatch(c.ProcessName))
            { reason = "process name '" + c.ProcessName + "' matched BrowserAppIdMatch"; bonus = 30; }
            else if (builtIn.IsMatch(c.ProcessName ?? ""))
            { reason = "process name '" + c.ProcessName + "' is a known browser/music app"; bonus = 30; }

            // 2. Parent process (Chrome/Edge utility processes often belong to chrome.exe / msedge.exe).
            if (reason == null && !string.IsNullOrEmpty(c.ParentName))
            {
                if (userRx != null && userRx.IsMatch(c.ParentName))
                { reason = "parent process '" + c.ParentName + "' matched BrowserAppIdMatch"; bonus = 25; }
                else if (builtIn.IsMatch(c.ParentName))
                { reason = "parent process '" + c.ParentName + "' is a known browser/music app"; bonus = 25; }
            }

            // 3. Session identifier / instance identifier contain the exe name
            //    (Volume Mixer "Google Chrome" often lives in a string like ...\chrome.exe|...).
            if (reason == null)
            {
                string idHit = IdentifierHit(c.SessionId, c.InstanceId, userRx, builtIn);
                if (idHit != null)
                { reason = "session identifier contains '" + idHit + "'"; bonus = 28; }
            }

            // 4. Display name: "Google Chrome", "Microsoft Edge", "Apple Music", ...
            if (reason == null && !string.IsNullOrEmpty(c.DisplayName))
            {
                if (LookLikeBrowserDisplay(c.DisplayName))
                { reason = "display name '" + c.DisplayName + "'"; bonus = 26; }
                else if (userRx != null && userRx.IsMatch(c.DisplayName))
                { reason = "display name '" + c.DisplayName + "' matched BrowserAppIdMatch"; bonus = 20; }
                else if (builtIn.IsMatch(c.DisplayName))
                { reason = "display name '" + c.DisplayName + "' matched a known app"; bonus = 20; }
            }

            // 5. Media-session AUMID (Chrome, Edge PWA, AppleInc.AppleMusicWin, ...).
            if (!string.IsNullOrEmpty(hint))
            {
                if (!string.IsNullOrEmpty(c.Aumid) && AumidRelated(c.Aumid, hint))
                {
                    if (reason == null) { reason = "process AUMID '" + c.Aumid + "' matches media session '" + hint + "'"; bonus = 30; }
                    else bonus += 5;
                }
                for (int t = 0; t < hintTokens.Count && reason == null; t++)
                {
                    if (FieldContainsToken(c, hintTokens[t]))
                    { reason = "media session AUMID token '" + hintTokens[t] + "' found on this session"; bonus = 22; }
                }
            }

            // 6. Config override AudioSessionMatch, applied to every identifying string.
            if (reason == null && extraRx != null)
            {
                string blob = (c.ProcessName + " " + c.ParentName + " " + c.DisplayName + " " + c.SessionId + " " + c.InstanceId + " " + c.Aumid);
                if (extraRx.IsMatch(blob))
                { reason = "AudioSessionMatch matched an identifying string"; bonus = 30; }
            }

            if (reason != null)
            {
                int score = bonus;
                if (c.Active) score += 10;
                if (c.Peak > 0.001f) score += 20;
                if (!string.IsNullOrEmpty(c.DefaultFor) && c.DefaultFor.IndexOf("multimedia", StringComparison.OrdinalIgnoreCase) >= 0) score += 2;
                if (helperPid > 0 && c.Pid == (uint)helperPid) score -= 100; // never prefer ourselves
                c.Score = score;
                c.MatchReason = reason
                    + (c.Active ? "; active" : "; inactive")
                    + "; peak=" + c.Peak.ToString("0.###")
                    + "; device='" + c.DeviceName + "'"
                    + (string.IsNullOrEmpty(c.DefaultFor) ? "" : " (default " + c.DefaultFor + ")");
                matched.Add(c);
            }
            else if (annotateAll)
            {
                c.MatchReason = "";
            }
        }
        return matched;
    }

    private static List<Candidate> FallbackPeak(List<Candidate> all, out string why)
    {
        why = null;
        int helperPid = 0;
        try { helperPid = Process.GetCurrentProcess().Id; } catch { }
        List<Candidate> peaks = new List<Candidate>();
        for (int i = 0; i < all.Count; i++)
        {
            Candidate c = all[i];
            if (c.IsSystemSounds) continue;
            if (helperPid > 0 && c.Pid == (uint)helperPid) continue;
            if (IsHelperProcess(c.ProcessName)) continue;
            if (c.Active && c.Peak > 0.001f) peaks.Add(c);
        }
        if (peaks.Count == 1)
        {
            Candidate c = peaks[0];
            c.Score = 15;
            why = "fallback: only Active session with a nonzero peak that is not the helper";
            c.MatchReason = why + "; " + Describe(c);
            return peaks;
        }
        if (peaks.Count > 1)
        {
            StringBuilder sb = new StringBuilder();
            sb.Append(peaks.Count.ToString() + " Active sessions have a peak (not guessing): ");
            for (int i = 0; i < peaks.Count; i++)
            {
                if (i > 0) sb.Append("; ");
                sb.Append(Describe(peaks[i]));
            }
            why = sb.ToString();
        }
        return new List<Candidate>();
    }

    private static string Inventory(List<Candidate> all)
    {
        StringBuilder sb = new StringBuilder();
        sb.Append("Saw " + all.Count.ToString() + " session(s) across all active render devices");
        int shown = 0;
        for (int i = 0; i < all.Count && shown < 12; i++)
        {
            Candidate c = all[i];
            sb.Append(" | " + Describe(c) + " state=" + (c.Active ? "Active" : c.State.ToString()) + " peak=" + c.Peak.ToString("0.###"));
            if (!string.IsNullOrEmpty(c.DisplayName)) sb.Append(" display='" + c.DisplayName + "'");
            shown++;
        }
        if (all.Count > shown) sb.Append(" | ... +" + (all.Count - shown).ToString() + " more (run helper\\List-AudioSessions.bat)");
        else sb.Append(" (run helper\\List-AudioSessions.bat for the full list)");
        return sb.ToString();
    }

    private static string Describe(Candidate c)
    {
        string name = string.IsNullOrEmpty(c.ProcessName) ? "(unknown process)" : c.ProcessName;
        return name + " pid=" + c.Pid.ToString()
            + " on '" + c.DeviceName + "'"
            + (string.IsNullOrEmpty(c.DefaultFor) ? "" : " [default " + c.DefaultFor + "]")
            + " peak=" + c.Peak.ToString("0.###")
            + (c.Active ? " active" : " inactive");
    }

    private static string IdentifierHit(string sessionId, string instanceId, Regex userRx, Regex builtIn)
    {
        string[] blobs = new string[] { sessionId ?? "", instanceId ?? "" };
        string[] tokens = new string[] {
            "chrome.exe", "msedge.exe", "msedgewebview2.exe", "firefox.exe",
            "opera.exe", "brave.exe", "chromium.exe", "AppleMusic.exe",
            "AMPLibraryAgent.exe", "iTunes.exe", "\\chrome.", "\\msedge.", "Google Chrome"
        };
        for (int b = 0; b < blobs.Length; b++)
        {
            string s = blobs[b];
            if (string.IsNullOrEmpty(s)) continue;
            for (int t = 0; t < tokens.Length; t++)
            {
                if (s.IndexOf(tokens[t], StringComparison.OrdinalIgnoreCase) >= 0) return tokens[t];
            }
            if (userRx != null && userRx.IsMatch(s)) return "BrowserAppIdMatch";
            if (builtIn.IsMatch(s)) return "known-app token in session id";
        }
        return null;
    }

    private static bool LookLikeBrowserDisplay(string display)
    {
        if (string.IsNullOrEmpty(display)) return false;
        string d = display.Trim();
        // Exact / common Volume Mixer labels.
        if (d.Equals("Google Chrome", StringComparison.OrdinalIgnoreCase)) return true;
        if (d.Equals("Microsoft Edge", StringComparison.OrdinalIgnoreCase)) return true;
        if (d.Equals("Chrome", StringComparison.OrdinalIgnoreCase)) return true;
        if (d.Equals("Firefox", StringComparison.OrdinalIgnoreCase)) return true;
        if (d.Equals("Apple Music", StringComparison.OrdinalIgnoreCase)) return true;
        if (d.IndexOf("Google Chrome", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        if (d.IndexOf("Microsoft Edge", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        if (d.IndexOf("Apple Music", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        return false;
    }

    private static bool FieldContainsToken(Candidate c, string token)
    {
        if (string.IsNullOrEmpty(token)) return false;
        if (ContainsToken(c.ProcessName, token)) return true;
        if (ContainsToken(c.ParentName, token)) return true;
        if (ContainsToken(c.DisplayName, token)) return true;
        if (ContainsToken(c.SessionId, token)) return true;
        if (ContainsToken(c.InstanceId, token)) return true;
        if (ContainsToken(c.Aumid, token)) return true;
        return false;
    }

    private static bool ContainsToken(string field, string token)
    {
        if (string.IsNullOrEmpty(field) || string.IsNullOrEmpty(token)) return false;
        return field.IndexOf(token, StringComparison.OrdinalIgnoreCase) >= 0;
    }

    private static bool AumidRelated(string aumid, string hint)
    {
        if (string.IsNullOrEmpty(aumid) || string.IsNullOrEmpty(hint)) return false;
        if (aumid.Equals(hint, StringComparison.OrdinalIgnoreCase)) return true;
        if (aumid.IndexOf(hint, StringComparison.OrdinalIgnoreCase) >= 0) return true;
        if (hint.IndexOf(aumid, StringComparison.OrdinalIgnoreCase) >= 0) return true;
        List<string> a = HintTokens(aumid);
        List<string> h = HintTokens(hint);
        for (int i = 0; i < a.Count; i++)
        {
            for (int j = 0; j < h.Count; j++)
            {
                if (a[i].Equals(h[j], StringComparison.OrdinalIgnoreCase)) return true;
            }
        }
        return false;
    }

    private static List<string> HintTokens(string appId)
    {
        List<string> list = new List<string>();
        if (string.IsNullOrEmpty(appId)) return list;
        string s = appId.ToLowerInvariant();
        AddUnique(list, NormalizeHint(appId));
        if (s.IndexOf("chrome") >= 0) { AddUnique(list, "chrome"); AddUnique(list, "google chrome"); }
        if (s.IndexOf("msedge") >= 0 || s.IndexOf("microsoftedge") >= 0 || s.IndexOf("edge") >= 0)
        { AddUnique(list, "msedge"); AddUnique(list, "microsoft edge"); }
        if (s.IndexOf("firefox") >= 0 || s.IndexOf("mozilla") >= 0) AddUnique(list, "firefox");
        if (s.IndexOf("opera") >= 0) AddUnique(list, "opera");
        if (s.IndexOf("brave") >= 0) AddUnique(list, "brave");
        if (s.IndexOf("applemusic") >= 0 || s.IndexOf("appleinc") >= 0 || s.IndexOf("apple music") >= 0)
        { AddUnique(list, "applemusic"); AddUnique(list, "amplibraryagent"); AddUnique(list, "apple music"); }
        return list;
    }

    private static void AddUnique(List<string> list, string value)
    {
        if (string.IsNullOrEmpty(value)) return;
        for (int i = 0; i < list.Count; i++)
        {
            if (list[i].Equals(value, StringComparison.OrdinalIgnoreCase)) return;
        }
        list.Add(value);
    }

    private static bool IsHelperProcess(string name)
    {
        if (string.IsNullOrEmpty(name)) return false;
        string n = name.ToLowerInvariant();
        if (n == "powershell" || n == "powershell_ise" || n == "pwsh") return true;
        if (n == "djsanta") return true;
        return false;
    }

    private static Regex Compile(string pattern)
    {
        if (string.IsNullOrEmpty(pattern)) return null;
        try { return new Regex(pattern, RegexOptions.IgnoreCase); }
        catch { return null; }
    }

    private static string SafeDefaultId(DjIMMDeviceEnumerator enumerator, int role, string label)
    {
        DjIMMDevice dev = null;
        try
        {
            int hr = enumerator.GetDefaultAudioEndpoint(eRender, role, out dev);
            if (hr < 0 || dev == null)
            {
                TraceLine("  SafeDefaultId(" + label + "): " + FormatHr(hr));
                return "";
            }
            string id;
            hr = dev.GetId(out id);
            if (hr < 0)
            {
                TraceLine("  SafeDefaultId(" + label + ") GetId: " + FormatHr(hr));
                return "";
            }
            return id ?? "";
        }
        catch (Exception ex)
        {
            TraceLine("  SafeDefaultId(" + label + ") exception: " + ex.Message);
            return "";
        }
        finally { SafeRelease(dev); }
    }

    private static string SafeFriendlyName(DjIMMDevice dev, string fallbackId)
    {
        DjIPropertyStore store = null;
        try
        {
            int hr = dev.OpenPropertyStore(STGM_READ, out store);
            if (hr < 0 || store == null)
            {
                TraceLine("  OpenPropertyStore(STGM_READ): " + FormatHr(hr));
                return fallbackId ?? "(unknown device)";
            }
            DjPropertyKey key = new DjPropertyKey();
            key.fmtid = PkeyDeviceFriendlyNameFmtid;
            key.pid = 14;
            DjPropVariant pv;
            hr = store.GetValue(ref key, out pv);
            if (hr < 0)
            {
                TraceLine("  IPropertyStore.GetValue(PKEY_Device_FriendlyName): " + FormatHr(hr));
                return fallbackId ?? "(unknown device)";
            }
            string name = null;
            if (pv.vt == VT_LPWSTR && pv.pointerValue != IntPtr.Zero)
                name = Marshal.PtrToStringUni(pv.pointerValue);
            PropVariantClear(ref pv);
            if (!string.IsNullOrEmpty(name)) return name;
        }
        catch (Exception ex)
        {
            TraceLine("  SafeFriendlyName exception: " + ex.Message);
        }
        finally { SafeRelease(store); }
        return fallbackId ?? "(unknown device)";
    }

    private static Dictionary<uint, ProcInfo> SnapshotProcesses()
    {
        Dictionary<uint, ProcInfo> map = new Dictionary<uint, ProcInfo>();
        IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
        if (snap == IntPtr.Zero || snap == (IntPtr)(-1)) return map;
        try
        {
            PROCESSENTRY32 pe = new PROCESSENTRY32();
            pe.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32));
            if (!Process32First(snap, ref pe)) return map;
            do
            {
                ProcInfo p = new ProcInfo();
                p.Pid = pe.th32ProcessID;
                p.ParentPid = pe.th32ParentProcessID;
                p.Name = BaseName(pe.szExeFile);
                p.ImagePath = ImagePathOf(p.Pid);
                if (string.IsNullOrEmpty(p.Name) && !string.IsNullOrEmpty(p.ImagePath))
                    p.Name = BaseName(p.ImagePath);
                p.Aumid = AumidOf(p.Pid);
                if (p.Pid > 0 && !map.ContainsKey(p.Pid)) map[p.Pid] = p;
            } while (Process32Next(snap, ref pe));
        }
        catch { }
        finally { CloseHandle(snap); }
        return map;
    }

    private static string NameOf(uint pid)
    {
        if (pid == 0) return "";
        try
        {
            Process p = Process.GetProcessById((int)pid);
            try { return p.ProcessName ?? ""; }
            catch { }
        }
        catch { }
        string path = ImagePathOf(pid);
        return BaseName(path);
    }

    private static string ImagePathOf(uint pid)
    {
        if (pid == 0) return "";
        IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, (int)pid);
        if (h == IntPtr.Zero) return "";
        try
        {
            int size = 1024;
            StringBuilder sb = new StringBuilder(size);
            if (QueryFullProcessImageName(h, 0, sb, ref size)) return sb.ToString();
        }
        catch { }
        finally { CloseHandle(h); }
        return "";
    }

    private static string AumidOf(uint pid)
    {
        if (pid == 0) return "";
        IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, (int)pid);
        if (h == IntPtr.Zero) return "";
        try
        {
            int len = 0;
            int err = GetApplicationUserModelId(h, ref len, null);
            // 122 = ERROR_INSUFFICIENT_BUFFER; 0 with len>0 also fine; other codes = no AUMID
            if (len <= 0) return "";
            StringBuilder sb = new StringBuilder(len);
            err = GetApplicationUserModelId(h, ref len, sb);
            if (err == 0) return sb.ToString();
        }
        catch { }
        finally { CloseHandle(h); }
        return "";
    }

    private static string BaseName(string path)
    {
        if (string.IsNullOrEmpty(path)) return "";
        int slash = path.LastIndexOf('\\');
        if (slash < 0) slash = path.LastIndexOf('/');
        string name = slash >= 0 ? path.Substring(slash + 1) : path;
        if (name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && name.Length > 4)
            name = name.Substring(0, name.Length - 4);
        return name;
    }

    private static string NormalizeHint(string appId)
    {
        if (string.IsNullOrEmpty(appId)) return "";
        string s = appId.ToLowerInvariant();
        if (s.IndexOf("msedge") >= 0 || s.IndexOf("microsoftedge") >= 0) return "msedge";
        if (s.IndexOf("chrome") >= 0) return "chrome";
        if (s.IndexOf("firefox") >= 0) return "firefox";
        if (s.IndexOf("opera") >= 0) return "opera";
        if (s.IndexOf("brave") >= 0) return "brave";
        if (s.IndexOf("applemusic") >= 0 || s.IndexOf("appleinc") >= 0) return "applemusic";
        return "";
    }

    private static string AppendFlag(string existing, string add)
    {
        if (string.IsNullOrEmpty(add)) return existing ?? "";
        if (string.IsNullOrEmpty(existing)) return add;
        if (existing.IndexOf(add, StringComparison.OrdinalIgnoreCase) >= 0) return existing;
        return existing + "," + add;
    }

    private static string NullToDash(string s)
    {
        return string.IsNullOrEmpty(s) ? "-" : s;
    }

    private static string Escape(string s)
    {
        if (s == null) return "";
        return s.Replace("\\", "\\\\").Replace("\"", "\\\"");
    }

    private static void SafeRelease(object com)
    {
        if (com == null) return;
        try { Marshal.ReleaseComObject(com); } catch { }
    }

    [DllImport("ole32.dll")]
    private static extern int PropVariantClear(ref DjPropVariant pvar);

    [DllImport("ole32.dll")]
    private static extern int CoInitializeEx(IntPtr pvReserved, int dwCoInit);

    [DllImport("ole32.dll")]
    private static extern int CoCreateInstance(
        [In] ref Guid rclsid,
        IntPtr pUnkOuter,
        int dwClsContext,
        [In] ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out object ppv);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(int access, bool inherit, int pid);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr handle);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool QueryFullProcessImageName(IntPtr hProcess, int flags, StringBuilder lpExeName, ref int lpdwSize);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int GetApplicationUserModelId(IntPtr hProcess, ref int applicationUserModelIdLength, StringBuilder applicationUserModelId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateToolhelp32Snapshot(int flags, uint pid);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32First(IntPtr snapshot, ref PROCESSENTRY32 entry);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool Process32Next(IntPtr snapshot, ref PROCESSENTRY32 entry);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct PROCESSENTRY32
    {
        public uint dwSize;
        public uint cntUsage;
        public uint th32ProcessID;
        public IntPtr th32DefaultHeapID;
        public uint th32ModuleID;
        public uint cntThreads;
        public uint th32ParentProcessID;
        public int pcPriClassBase;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = MAX_PATH)]
        public string szExeFile;
    }
}
