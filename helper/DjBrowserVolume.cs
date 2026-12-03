// Per-app volume control for DJ Elf King, compiled at runtime by DJSanta.ps1 (Add-Type).
// Windows only. Uses IAudioSessionManager2 / IAudioSessionEnumerator / ISimpleAudioVolume
// to duck the browser's Core Audio session (the process that is actually playing).
// C# 5 compatible (Windows PowerShell 5.1 CodeDom compiler).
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
    void EnumAudioEndpoints(int dataFlow, int stateMask, out DjIMMDeviceCollection devices);
    void GetDefaultAudioEndpoint(int dataFlow, int role, out DjIMMDevice device);
    void GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out DjIMMDevice device);
    void RegisterEndpointNotificationCallback(IntPtr client);
    void UnregisterEndpointNotificationCallback(IntPtr client);
}

[ComImport]
[Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387C4E")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDeviceCollection
{
    void GetCount(out uint count);
    void Item(uint index, out DjIMMDevice device);
}

[ComImport]
[Guid("D666063F-1587-4E43-81F1-B948E807363F")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIMMDevice
{
    void Activate(ref Guid iid, int dwClsCtx, IntPtr activationParams,
        [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    void OpenPropertyStore(int access, out DjIPropertyStore properties);
    void GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
    void GetState(out int state);
}

[ComImport]
[Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface DjIPropertyStore
{
    void GetCount(out uint count);
    void GetAt(uint index, out DjPropertyKey key);
    void GetValue(ref DjPropertyKey key, out DjPropVariant value);
    void SetValue(ref DjPropertyKey key, ref DjPropVariant value);
    void Commit();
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
    private static readonly Guid IidSessionManager2 = new Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F");
    private static readonly Guid PkeyDeviceFriendlyNameFmtid = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0");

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
                if (matched[i].Active || matched[i].Peak > 0.001f) pick.Add(matched[i]);
            }
            if (pick.Count == 0) pick.Add(matched[best]);

            StringBuilder desc = new StringBuilder();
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
            match.Volume.SetMasterVolume(original, IntPtr.Zero);
            result = Describe(match) + " restored to " + original.ToString("0.###");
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
        sb.AppendLine("Core Audio render sessions (" + rows.Length.ToString() + ")");
        sb.AppendLine("Run this while Apple Music is playing, then send the log or a screenshot.");
        sb.AppendLine("");
        if (rows.Length == 0)
        {
            sb.AppendLine("No sessions were found on any active render device.");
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

    private static List<Candidate> EnumerateAll()
    {
        Dictionary<uint, ProcInfo> procs = SnapshotProcesses();
        List<Candidate> list = new List<Candidate>();
        DjIMMDeviceEnumerator enumerator = null;
        try
        {
            Type t = Type.GetTypeFromCLSID(ClsidEnumerator, false);
            if (t == null) throw new InvalidOperationException("Core Audio MMDeviceEnumerator is not available.");
            enumerator = (DjIMMDeviceEnumerator)Activator.CreateInstance(t);

            string defMulti = SafeDefaultId(enumerator, eMultimedia);
            string defConsole = SafeDefaultId(enumerator, eConsole);

            Dictionary<string, bool> seenDevice = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);
            List<DeviceRef> devices = new List<DeviceRef>();

            // Every active render endpoint, plus the eMultimedia / eConsole defaults if they were missed.
            CollectActiveRenderDevices(enumerator, devices, seenDevice);
            AddDefaultDevice(enumerator, eMultimedia, "multimedia", devices, seenDevice);
            AddDefaultDevice(enumerator, eConsole, "console", devices, seenDevice);

            for (int d = 0; d < devices.Count; d++)
            {
                if (devices[d].Id == defMulti) devices[d].DefaultFor = AppendFlag(devices[d].DefaultFor, "multimedia");
                if (devices[d].Id == defConsole) devices[d].DefaultFor = AppendFlag(devices[d].DefaultFor, "console");
                CollectSessionsOnDevice(devices[d], procs, list);
            }
        }
        finally
        {
            SafeRelease(enumerator);
        }
        return list;
    }

    private static void CollectActiveRenderDevices(DjIMMDeviceEnumerator enumerator, List<DeviceRef> devices, Dictionary<string, bool> seen)
    {
        DjIMMDeviceCollection col = null;
        try
        {
            enumerator.EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, out col);
            if (col == null) return;
            uint n;
            col.GetCount(out n);
            for (uint i = 0; i < n; i++)
            {
                DjIMMDevice dev = null;
                try
                {
                    col.Item(i, out dev);
                    AddDevice(dev, "", devices, seen);
                }
                catch
                {
                    SafeRelease(dev);
                }
            }
        }
        catch { }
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
            enumerator.GetDefaultAudioEndpoint(eRender, role, out dev);
            AddDevice(dev, label, devices, seen);
        }
        catch
        {
            SafeRelease(dev);
        }
    }

    private static void AddDevice(DjIMMDevice dev, string defaultFor, List<DeviceRef> devices, Dictionary<string, bool> seen)
    {
        if (dev == null) return;
        string id = "";
        try { dev.GetId(out id); } catch { }
        if (string.IsNullOrEmpty(id)) id = Guid.NewGuid().ToString();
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
    }

    private static void CollectSessionsOnDevice(DeviceRef dev, Dictionary<uint, ProcInfo> procs, List<Candidate> list)
    {
        DjIAudioSessionManager2 manager = null;
        DjIAudioSessionEnumerator sessions = null;
        try
        {
            Guid iid = IidSessionManager2;
            object raw;
            dev.Device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out raw);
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
                    Candidate c = ReadCandidate(ctl, dev, procs);
                    if (c != null) list.Add(c);
                    else SafeRelease(ctl);
                }
                catch
                {
                    SafeRelease(ctl);
                }
            }
        }
        catch { }
        finally
        {
            SafeRelease(sessions);
            SafeRelease(manager);
            SafeRelease(dev.Device);
            dev.Device = null;
        }
    }

    private static Candidate ReadCandidate(DjIAudioSessionControl ctl, DeviceRef dev, Dictionary<uint, ProcInfo> procs)
    {
        if (ctl == null) return null;
        DjIAudioSessionControl2 ctl2 = ctl as DjIAudioSessionControl2;
        DjISimpleAudioVolume vol = ctl as DjISimpleAudioVolume;
        if (vol == null) return null;

        uint pid = 0;
        if (ctl2 != null)
        {
            try { ctl2.GetProcessId(out pid); }
            catch { pid = 0; }
        }

        string display = "";
        try { ctl.GetDisplayName(out display); } catch { }
        if (display == null) display = "";

        string sessionId = "";
        string instanceId = "";
        int state = 0;
        bool system = false;
        if (ctl2 != null)
        {
            try { ctl2.GetSessionIdentifier(out sessionId); } catch { }
            try { ctl2.GetSessionInstanceIdentifier(out instanceId); } catch { }
            try { ctl2.GetState(out state); } catch { }
            try { system = (ctl2.IsSystemSoundsSession() == 0); } catch { }
        }
        if (sessionId == null) sessionId = "";
        if (instanceId == null) instanceId = "";

        float peak = 0f;
        DjIAudioMeterInformation meter = ctl as DjIAudioMeterInformation;
        if (meter != null)
        {
            try { meter.GetPeakValue(out peak); } catch { }
        }
        float curVol = 1f;
        try { vol.GetMasterVolume(out curVol); } catch { }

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
        // Keep the image path in SessionId matching (already there) and also stash it in flags via Display if empty.
        if (string.IsNullOrEmpty(c.ProcessName) && !string.IsNullOrEmpty(image))
            c.ProcessName = BaseName(image);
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

    private static string SafeDefaultId(DjIMMDeviceEnumerator enumerator, int role)
    {
        DjIMMDevice dev = null;
        try
        {
            enumerator.GetDefaultAudioEndpoint(eRender, role, out dev);
            string id;
            dev.GetId(out id);
            return id ?? "";
        }
        catch { return ""; }
        finally { SafeRelease(dev); }
    }

    private static string SafeFriendlyName(DjIMMDevice dev, string fallbackId)
    {
        DjIPropertyStore store = null;
        try
        {
            dev.OpenPropertyStore(STGM_READ, out store);
            DjPropertyKey key = new DjPropertyKey();
            key.fmtid = PkeyDeviceFriendlyNameFmtid;
            key.pid = 14;
            DjPropVariant pv;
            store.GetValue(ref key, out pv);
            string name = null;
            if (pv.vt == VT_LPWSTR && pv.pointerValue != IntPtr.Zero)
                name = Marshal.PtrToStringUni(pv.pointerValue);
            PropVariantClear(ref pv);
            if (!string.IsNullOrEmpty(name)) return name;
        }
        catch { }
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
