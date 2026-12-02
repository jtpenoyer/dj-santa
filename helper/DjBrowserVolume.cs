// Per-app volume control for DJ Elf King, compiled at runtime by DJSanta.ps1 (Add-Type).
// Windows only. Uses IAudioSessionManager2 / IAudioSessionEnumerator / ISimpleAudioVolume
// to duck the browser's Core Audio session (the process that is actually playing).
// C# 5 compatible (Windows PowerShell 5.1 CodeDom compiler).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

[ComImport]
[Guid("A95664D2-9614-4F35-A746-DE8DB63617E6")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDeviceEnumerator
{
    void EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
    void GetDefaultAudioEndpoint(int dataFlow, int role, out DjIMMDevice device);
    void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out DjIMMDevice device);
    void RegisterEndpointNotificationCallback(IntPtr client);
    void UnregisterEndpointNotificationCallback(IntPtr client);
}

[ComImport]
[Guid("D666063F-1587-4E43-81F1-B948E807363F")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDevice
{
    void Activate(ref Guid iid, int dwClsCtx, IntPtr activationParams,
        [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    void OpenPropertyStore(int access, out IntPtr properties);
    void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    void GetState(out int state);
}

[ComImport]
[Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionManager2
{
    void GetAudioSessionControl(IntPtr sessionId, int streamFlags, out IntPtr sessionControl);
    void GetSimpleAudioVolume(IntPtr sessionId, int streamFlags, out IntPtr volume);
    void GetSessionEnumerator(out DjIAudioSessionEnumerator enumerator);
    void RegisterSessionNotification(IntPtr n);
    void UnregisterSessionNotification(IntPtr n);
    void RegisterDuckNotification(IntPtr sessionId, IntPtr n);
    void UnregisterDuckNotification(IntPtr n);
}

[ComImport]
[Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionEnumerator
{
    void GetCount(out int count);
    void GetSession(int index, out DjIAudioSessionControl session);
}

[ComImport]
[Guid("F4B1A599-7266-4319-A8B9-C2543D26F917")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionControl
{
    void GetState(out int state);
    void GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
    void SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr eventContext);
    void GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
    void SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, IntPtr eventContext);
    void GetGroupingParam(out Guid grouping);
    void SetGroupingParam(ref Guid grouping, IntPtr eventContext);
    void RegisterAudioSessionNotification(IntPtr n);
    void UnregisterAudioSessionNotification(IntPtr n);
}

[ComImport]
[Guid("bfb7ff88-7239-4fc9-8fa9-ca6e82d7e834")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioSessionControl2
{
    void GetState(out int state);
    void GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string name);
    void SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string name, IntPtr eventContext);
    void GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string path);
    void SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string path, IntPtr eventContext);
    void GetGroupingParam(out Guid grouping);
    void SetGroupingParam(ref Guid grouping, IntPtr eventContext);
    void RegisterAudioSessionNotification(IntPtr n);
    void UnregisterAudioSessionNotification(IntPtr n);
    void GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
    void GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string id);
    void GetProcessId(out uint pid);
    [PreserveSig] int IsSystemSoundsSession();
    void SetDuckingPreference(int optOut);
}

[ComImport]
[Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjISimpleAudioVolume
{
    void SetMasterVolume(float level, IntPtr eventContext);
    void GetMasterVolume(out float level);
    void SetMute(int mute, IntPtr eventContext);
    void GetMute(out int mute);
}

[ComImport]
[Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIAudioMeterInformation
{
    void GetPeakValue(out float peak);
    void GetMeteringChannelCount(out int count);
    void GetChannelsPeakValues(int count, [Out] float[] values);
    void QueryHardwareSupport(out int mask);
}

internal sealed class DjHeldSession
{
    public DjISimpleAudioVolume Volume;
    public float Original;
    public uint Pid;
    public string ProcessName;
    public string InstanceId;
}

// One held set of browser audio sessions, plus helpers to find them again after a crash.
public static class DjBrowserVolume
{
    private const int eRender = 0;
    private const int eMultimedia = 1;
    private const int CLSCTX_ALL = 23;
    private const int AudioSessionStateActive = 1;
    private static readonly Guid ClsidEnumerator = new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E");
    private static readonly Guid IidSessionManager2 = new Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");

    private static readonly List<DjHeldSession> Held = new List<DjHeldSession>();

    public static bool IsHeld { get { return Held.Count > 0; } }
    public static int HeldCount { get { return Held.Count; } }

    public static string Hold(string processRegex, string appIdHint)
    {
        Release();
        List<Candidate> found = Enumerate(processRegex, appIdHint);
        if (found.Count == 0)
            throw new InvalidOperationException("No browser audio session matched " + processRegex + ".");

        // Prefer sessions that are actually playing (Active and/or a non-zero meter).
        int best = -1;
        for (int i = 0; i < found.Count; i++)
        {
            if (best < 0 || found[i].Score > found[best].Score) best = i;
        }
        List<Candidate> pick = new List<Candidate>();
        for (int i = 0; i < found.Count; i++)
        {
            // Duck every active/audible match so a Chromium renderer split is not missed.
            if (found[i].Score >= 10) pick.Add(found[i]);
        }
        if (pick.Count == 0) pick.Add(found[best]);

        System.Text.StringBuilder desc = new System.Text.StringBuilder();
        for (int i = 0; i < pick.Count; i++)
        {
            Candidate c = pick[i];
            float original;
            c.Volume.GetMasterVolume(out original);
            if (original < 0f) original = 0f;
            if (original > 1f) original = 1f;
            DjHeldSession h = new DjHeldSession();
            h.Volume = c.Volume;
            h.Original = original;
            h.Pid = c.Pid;
            h.ProcessName = c.ProcessName;
            h.InstanceId = c.InstanceId;
            Held.Add(h);
            if (desc.Length > 0) desc.Append("; ");
            desc.Append(c.ProcessName + " pid=" + c.Pid + " vol=" + original.ToString("0.###")
                + " peak=" + c.Peak.ToString("0.###") + " " + (c.Active ? "active" : "inactive"));
        }
        for (int i = 0; i < found.Count; i++)
        {
            bool keep = false;
            for (int j = 0; j < Held.Count; j++)
            {
                if (object.ReferenceEquals(found[i].Volume, Held[j].Volume)) { keep = true; break; }
            }
            if (!keep) SafeRelease(found[i].Volume);
        }
        return desc.ToString();
    }

    public static string DescribeHeld()
    {
        System.Text.StringBuilder desc = new System.Text.StringBuilder();
        for (int i = 0; i < Held.Count; i++)
        {
            if (desc.Length > 0) desc.Append("; ");
            desc.Append(Held[i].ProcessName + " pid=" + Held[i].Pid + " original=" + Held[i].Original.ToString("0.###"));
        }
        return desc.ToString();
    }

    public static string HeldStateJson()
    {
        // Tiny JSON the helper persists so a crash can restore the original volume.
        System.Text.StringBuilder sb = new System.Text.StringBuilder();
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
            try { Held[i].Volume.SetMasterVolume(v, IntPtr.Zero); }
            catch (Exception ex) { throw new InvalidOperationException("SetMasterVolume failed: " + ex.Message, ex); }
        }
    }

    public static void Restore()
    {
        Exception first = null;
        for (int i = 0; i < Held.Count; i++)
        {
            try { Held[i].Volume.SetMasterVolume(Held[i].Original, IntPtr.Zero); }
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

    // After a crash: find sessions again by instance id (or pid) and set the saved original volume.
    // Returns a short description of what was restored, or empty if nothing could be found.
    public static string RestoreSaved(string instanceId, uint pid, float original, string processRegex)
    {
        if (original < 0f) original = 0f;
        if (original > 1f) original = 1f;
        List<Candidate> found = Enumerate(processRegex, null);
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
            match.Volume.SetMasterVolume(original, IntPtr.Zero);
            result = match.ProcessName + " pid=" + match.Pid + " restored to " + original.ToString("0.###");
        }
        for (int i = 0; i < found.Count; i++) SafeRelease(found[i].Volume);
        return result;
    }

    public static string Probe(string processRegex, string appIdHint)
    {
        List<Candidate> found = Enumerate(processRegex, appIdHint);
        System.Text.StringBuilder desc = new System.Text.StringBuilder();
        desc.Append(found.Count.ToString() + " browser audio session(s)");
        for (int i = 0; i < found.Count; i++)
        {
            desc.Append("; " + found[i].ProcessName + " pid=" + found[i].Pid
                + " score=" + found[i].Score + " peak=" + found[i].Peak.ToString("0.###"));
            SafeRelease(found[i].Volume);
        }
        return desc.ToString();
    }

    private sealed class Candidate
    {
        public DjISimpleAudioVolume Volume;
        public uint Pid;
        public string ProcessName;
        public string InstanceId;
        public float Peak;
        public bool Active;
        public int Score;
    }

    private static List<Candidate> Enumerate(string processRegex, string appIdHint)
    {
        if (string.IsNullOrEmpty(processRegex)) processRegex = "chrome|msedge|firefox|microsoftedge|opera|brave";
        Regex rx = new Regex(processRegex, RegexOptions.IgnoreCase);
        string hint = NormalizeHint(appIdHint);

        List<Candidate> list = new List<Candidate>();
        DjIMMDeviceEnumerator enumerator = null;
        DjIMMDevice device = null;
        DjIAudioSessionManager2 manager = null;
        DjIAudioSessionEnumerator sessions = null;
        try
        {
            Type t = Type.GetTypeFromCLSID(ClsidEnumerator, false);
            if (t == null) throw new InvalidOperationException("Core Audio MMDeviceEnumerator is not available.");
            enumerator = (DjIMMDeviceEnumerator)Activator.CreateInstance(t);
            enumerator.GetDefaultAudioEndpoint(eRender, eMultimedia, out device);
            Guid iid = IidSessionManager2;
            object raw;
            device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out raw);
            manager = (DjIAudioSessionManager2)raw;
            manager.GetSessionEnumerator(out sessions);
            int count;
            sessions.GetCount(out count);
            for (int i = 0; i < count; i++)
            {
                DjIAudioSessionControl ctl = null;
                try
                {
                    sessions.GetSession(i, out ctl);
                    DjIAudioSessionControl2 ctl2 = ctl as DjIAudioSessionControl2;
                    if (ctl2 == null) continue;
                    if (ctl2.IsSystemSoundsSession() == 0) continue; // S_OK (0) means it IS system sounds
                    uint pid;
                    try { ctl2.GetProcessId(out pid); }
                    catch { continue; }
                    if (pid == 0) continue;
                    string pname = NameOf(pid);
                    if (string.IsNullOrEmpty(pname) || !rx.IsMatch(pname)) continue;
                    DjISimpleAudioVolume vol = ctl as DjISimpleAudioVolume;
                    if (vol == null) continue;
                    int state = 0;
                    try { ctl2.GetState(out state); } catch { }
                    float peak = 0f;
                    DjIAudioMeterInformation meter = ctl as DjIAudioMeterInformation;
                    if (meter != null)
                    {
                        try { meter.GetPeakValue(out peak); } catch { }
                    }
                    string instanceId = "";
                    try { ctl2.GetSessionInstanceIdentifier(out instanceId); } catch { }
                    int score = 0;
                    bool active = (state == AudioSessionStateActive);
                    if (active) score += 10;
                    if (peak > 0.001f) score += 20;
                    if (!string.IsNullOrEmpty(hint) && pname.IndexOf(hint, StringComparison.OrdinalIgnoreCase) >= 0) score += 5;
                    Candidate c = new Candidate();
                    c.Volume = vol;
                    c.Pid = pid;
                    c.ProcessName = pname;
                    c.InstanceId = instanceId ?? "";
                    c.Peak = peak;
                    c.Active = active;
                    c.Score = score;
                    list.Add(c);
                    // We keep vol; do not release ctl (vol is a QI on the same RCW).
                }
                catch
                {
                    SafeRelease(ctl);
                }
            }
        }
        finally
        {
            SafeRelease(sessions);
            SafeRelease(manager);
            SafeRelease(device);
            SafeRelease(enumerator);
        }
        return list;
    }

    private static string NameOf(uint pid)
    {
        try
        {
            Process p = Process.GetProcessById((int)pid);
            return p.ProcessName ?? "";
        }
        catch { return ""; }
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
        return "";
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
}
