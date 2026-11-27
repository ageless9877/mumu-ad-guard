// MuMuAdGuard - 隐藏 MuMu 模拟器右下角广告弹窗
// 编译：csc /target:winexe /optimize+ /out:MuMuAdGuard.exe MuMuAdGuard.cs
//
// 三种运行方式：
//   MuMuAdGuard.exe --launch "D:\MuMuPlayer\nx_main\MuMuNxMain.exe"  [原参数]
//       由安装脚本改写后的快捷方式调用：先起守护，再启动 MuMu
//   MuMuAdGuard.exe --watch      （默认）守护：等 MuMu 出现 → 隐藏广告 → MuMu 退出后自动结束
//   MuMuAdGuard.exe --once       单次检查，排查用
//
// 不结束任何 MuMu 进程，不修改 MuMu 文件。
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

static class MuMuAdGuard
{
    const string AdHost = "mumunxservice.exe";
    // 只有这些进程存在才算“MuMu 开着”
    static readonly string[] MuMuNames = {
        "mumunxmain.exe", "mumunxdevice.exe",
        "mumuplayer.exe", "mumumultiplayer.exe", "mumunxmultiplayer.exe"
    };

    delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")]
    static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")]
    static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")]
    static extern bool ShowWindow(IntPtr h, int cmd);

    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int Left, Top, Right, Bottom; }

    // ---- 进程名查询（EnumProcesses + QueryFullProcessImageName，每次约 0.05ms） ----
    [DllImport("psapi.dll", SetLastError = true)]
    static extern bool EnumProcesses(uint[] pids, uint cb, out uint needed);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool QueryFullProcessImageName(IntPtr h, uint flags, StringBuilder name, ref uint size);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool CloseHandle(IntPtr h);

    const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

    static string logFile;
    static DateTime lastHideLog = DateTime.MinValue;
    static bool wasActive;

    static readonly Dictionary<int, string> procNames = new Dictionary<int, string>();
    static readonly Dictionary<int, bool> seen = new Dictionary<int, bool>();
    static uint[] pidBuf = new uint[4096];
    static readonly StringBuilder nameBuf = new StringBuilder(512);

    static void Log(string msg)
    {
        try
        {
            string dir = Path.GetDirectoryName(logFile);
            if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
            File.AppendAllText(logFile,
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + msg + "\r\n",
                Encoding.UTF8);

            FileInfo fi = new FileInfo(logFile);
            if (fi.Length > 1024 * 1024)
            {
                string[] lines = File.ReadAllLines(logFile, Encoding.UTF8);
                int keep = Math.Min(300, lines.Length);
                var sb = new StringBuilder();
                for (int i = lines.Length - keep; i < lines.Length; i++) sb.AppendLine(lines[i]);
                File.WriteAllText(logFile, sb.ToString(), Encoding.UTF8);
            }
        }
        catch { }
    }

    static string QueryName(uint pid)
    {
        IntPtr h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
        if (h == IntPtr.Zero) return null;
        try
        {
            uint size = (uint)nameBuf.Capacity;
            if (!QueryFullProcessImageName(h, 0, nameBuf, ref size)) return null;
            string full = nameBuf.ToString(0, (int)size);
            int i = full.LastIndexOf('\\');
            return (i >= 0 ? full.Substring(i + 1) : full).ToLowerInvariant();
        }
        finally { CloseHandle(h); }
    }

    // 刷新 PID 缓存；返回 (MuMu 是否在运行, 广告宿主 PID 列表)
    static void RefreshProcesses(out bool mumuRunning, out List<int> adPids)
    {
        mumuRunning = false;
        adPids = new List<int>(2);

        uint needed;
        if (!EnumProcesses(pidBuf, (uint)(pidBuf.Length * 4), out needed)) needed = 0;
        int count = (int)(needed / 4);
        if (count >= pidBuf.Length)
        {
            pidBuf = new uint[pidBuf.Length * 2];
            if (!EnumProcesses(pidBuf, (uint)(pidBuf.Length * 4), out needed)) needed = 0;
            count = (int)(needed / 4);
        }

        seen.Clear();
        for (int i = 0; i < count; i++)
        {
            int pid = (int)pidBuf[i];
            if (pid <= 4) continue;
            seen[pid] = true;

            string name;
            if (!procNames.TryGetValue(pid, out name))
            {
                name = QueryName((uint)pid);
                if (name == null) continue;          // 系统进程 / 无权限，忽略
                procNames[pid] = name;
            }

            for (int k = 0; k < MuMuNames.Length; k++)
            {
                if (name == MuMuNames[k]) { mumuRunning = true; break; }
            }

            if (name == AdHost) adPids.Add(pid);
        }

        List<int> dead = null;
        foreach (int pid in procNames.Keys)
        {
            if (!seen.ContainsKey(pid))
            {
                if (dead == null) dead = new List<int>();
                dead.Add(pid);
            }
        }
        if (dead != null) foreach (int pid in dead) procNames.Remove(pid);
    }

    // 隐藏广告窗口，返回描述列表
    static List<string> HideAds(List<int> adPids)
    {
        var hidden = new List<string>();
        if (adPids.Count == 0) return hidden;

        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (!adPids.Contains((int)pid)) return true;
            if (!IsWindowVisible(h)) return true;

            var cls = new StringBuilder(64);
            GetClassName(h, cls, cls.Capacity);
            if (!cls.ToString().StartsWith("Qt5", StringComparison.Ordinal)) return true;

            var title = new StringBuilder(64);
            GetWindowText(h, title, title.Capacity);
            string t = title.ToString();
            if (t.Length != 0 && t != "MuMuNxService") return true;

            RECT r;
            GetWindowRect(h, out r);
            int w = r.Right - r.Left, hgt = r.Bottom - r.Top;
            if (w < 150 || w > 1000 || hgt < 80 || hgt > 700) return true;

            ShowWindow(h, 0); // SW_HIDE
            hidden.Add(w + "x" + hgt + " @" + r.Left + "," + r.Top);
            return true;
        }, IntPtr.Zero);

        return hidden;
    }

    static string SelfPath()
    {
        return Process.GetCurrentProcess().MainModule.FileName;
    }

    // 快捷方式模式：先起守护，再启动 MuMu 原程序
    static int Launch(string[] args)
    {
        if (args.Length < 2)
        {
            Log("--launch 缺少目标程序");
            return 2;
        }
        string target = args[1];
        if (!File.Exists(target))
        {
            Log("--launch 目标不存在：" + target);
            return 2;
        }

        string rest = args.Length > 2 ? string.Join(" ", args, 2, args.Length - 2) : "";

        try
        {
            var guard = new ProcessStartInfo(SelfPath())
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden,
                Arguments = "--watch",
                WorkingDirectory = Path.GetDirectoryName(SelfPath())
            };
            Process.Start(guard);
        }
        catch (Exception ex)
        {
            Log("启动守护失败：" + ex.Message);
        }

        try
        {
            var psi = new ProcessStartInfo(target)
            {
                UseShellExecute = true,
                WorkingDirectory = Path.GetDirectoryName(target)
            };
            if (rest.Length > 0) psi.Arguments = rest;
            Process.Start(psi);
            return 0;
        }
        catch (Exception ex)
        {
            Log("启动 MuMu 失败：" + ex.Message);
            return 3;
        }
    }

    static int Main(string[] args)
    {
        logFile = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "MuMuAdGuard", "guard.log");

        bool once = Array.IndexOf(args, "--once") >= 0;
        bool launch = Array.IndexOf(args, "--launch") >= 0;

        if (launch) return Launch(args);

        if (!once)
        {
            bool created;
            var mutex = new Mutex(false, @"Local\MuMuAdGuardMutexExe", out created);
            if (!created) return 0;          // 已有守护在跑
            GC.KeepAlive(mutex);

            try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.BelowNormal; }
            catch { }
        }

        bool mumuRunning = false;
        List<int> adPids = new List<int>(2);

        if (once)
        {
            RefreshProcesses(out mumuRunning, out adPids);
            List<string> h = HideAds(adPids);
            Log("单次执行：隐藏 " + h.Count + " 个窗口（MuMu 运行中：" + mumuRunning + "）");
            return 0;
        }

        Log("守护启动（等待 MuMu）");

        DateTime boot = DateTime.Now;
        bool everSeen = false;
        int tick = 0;

        while (true)
        {
            try
            {
                if ((tick & 1) == 0)
                {
                    RefreshProcesses(out mumuRunning, out adPids);
                    if (mumuRunning && !wasActive) Log("检测到 MuMu 已启动，开始工作");
                    if (!mumuRunning && wasActive) Log("MuMu 已退出，守护结束");
                    wasActive = mumuRunning;
                    if (mumuRunning) everSeen = true;
                }

                if (mumuRunning)
                {
                    List<string> hidden = HideAds(adPids);
                    if (hidden.Count > 0 && (DateTime.Now - lastHideLog).TotalMinutes >= 5)
                    {
                        Log("已隐藏广告窗口：" + string.Join("; ", hidden.ToArray()));
                        lastHideLog = DateTime.Now;
                    }
                    tick++;
                    Thread.Sleep(500);
                    continue;
                }

                // 没检测到 MuMu：等 3 分钟，等不到就自己退出
                if (everSeen) return 0;
                if ((DateTime.Now - boot).TotalSeconds > 180)
                {
                    Log("180 秒内未检测到 MuMu，守护退出");
                    return 0;
                }
                tick++;
                Thread.Sleep(1000);
            }
            catch (Exception ex)
            {
                Log("异常：" + ex.Message);
                Thread.Sleep(1000);
            }
        }
    }
}
