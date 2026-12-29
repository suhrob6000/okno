// Бесшовная работа с Mac: тема, раскладка клавиатуры, картинки закрытых окон.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.Win32;

static class NativeSeamless
{
    [StructLayout(LayoutKind.Sequential)]
    public struct ThreadInfo { public int Size, Flags; public IntPtr Active, Focus, Capture, Menu, Move, Caret; public Native.Rect Area; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(IntPtr window, int message, IntPtr a, string b, int flags, int wait, out IntPtr result);
    [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(int thread, ref ThreadInfo info);
    [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(int thread);
    [DllImport("user32.dll")] public static extern int GetKeyboardLayoutList(int count, [Out] IntPtr[] list);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr LoadKeyboardLayout(string name, int flags);
    [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(int access, bool inherit, int process);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool QueryFullProcessImageName(IntPtr process, int flags, System.Text.StringBuilder name, ref int size);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr window, int flags);
    [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr monitor, int type, out int x, out int y);
    [DllImport("user32.dll")] public static extern bool IsHungAppWindow(IntPtr window);
    [StructLayout(LayoutKind.Sequential)]
    public struct Placement { public int Size, Flags, Show, MinX, MinY, MaxX, MaxY; public Native.Rect Normal; }
    [DllImport("user32.dll")] public static extern bool GetWindowPlacement(IntPtr window, ref Placement place);
}

partial class Agent
{
    void SeamlessMessage(Dictionary<string, object> m)
    {
        switch ((string)m["t"])
        {
            case "theme": SetTheme((bool)m["dark"]); break;
            case "layout":
                layoutOn = (bool)m["on"];
                layoutApps = (bool)m["apps"];
                if (!layoutApps) layouts.Clear();
                layoutThread = 0;   // узнать программу заново
                layoutApp = "";
                break;
            case "lang": LanguageFromMac((string)m["id"], m.ContainsKey("enter")); break;
            case "shot":
                var window = new IntPtr(Convert.ToInt64(m["id"]));
                bool again = m.ContainsKey("again");
                new Thread(delegate() { SendShot(window, again); }) { IsBackground = true, Priority = ThreadPriority.BelowNormal }.Start();
                break;
        }
    }

    // Несколько мониторов Mac для Windows — один большой. Разворачиваем окно на том экране, где оно было,
    // и возвращаем окна, которые оказались там, где экрана нет.
    readonly List<Native.Rect> zones = new List<Native.Rect>();
    readonly Dictionary<IntPtr, int> zoneTries = new Dictionary<IntPtr, int>();
    void SetZones(Dictionary<string, object> m)
    {
        zones.Clear();
        zoneTries.Clear();
        if (!coherence || !m.ContainsKey("zones")) return;
        foreach (object item in (System.Collections.IEnumerable)m["zones"])
        {
            var v = new List<int>();
            foreach (object n in (System.Collections.IEnumerable)item) v.Add(Convert.ToInt32(n));
            if (v.Count == 4) zones.Add(new Native.Rect { L = v[0], T = v[1], R = v[0] + v[2], B = v[1] + v[3] });
        }
    }
    static long Shared(Native.Rect a, Native.Rect b)
    {
        return (long)Math.Max(0, Math.Min(a.R, b.R) - Math.Max(a.L, b.L)) * Math.Max(0, Math.Min(a.B, b.B) - Math.Max(a.T, b.T));
    }
    static long Distance(Native.Rect zone, int x, int y)
    {
        long dx = Math.Max(0, Math.Max(zone.L - x, x - zone.R)), dy = Math.Max(0, Math.Max(zone.T - y, y - zone.B));
        return dx * dx + dy * dy;
    }
    Native.Rect ZoneOf(Native.Rect r)
    {
        return zones.OrderByDescending(z => Shared(z, r)).ThenBy(z => Distance(z, (r.L + r.R) / 2, (r.T + r.B) / 2)).First();
    }
    // seen — видимая часть окна, outer — вместе с невидимой рамкой.
    void KeepInZone(IntPtr window, bool zoomed, Native.Rect seen, Native.Rect outer)
    {
        if (Native.GetAsyncKeyState(1) < 0) return;   // окно ещё тащат
        Native.Rect zone;
        if (zoomed)
        {
            var place = new NativeSeamless.Placement { Size = Marshal.SizeOf(typeof(NativeSeamless.Placement)) };
            if (!NativeSeamless.GetWindowPlacement(window, ref place)) return;
            // Обычное положение Windows хранит относительно рабочей области.
            var work = new Native.Rect();
            Native.SystemParametersInfo(48, 0, ref work, 0);
            var normal = place.Normal;
            normal.L += work.L; normal.R += work.L; normal.T += work.T; normal.B += work.T;
            zone = ZoneOf(normal);
            if (Near(seen, zone)) { zoneTries.Remove(window); return; }
        }
        else
        {
            // Заголовок виден хотя бы на одном экране: такое окно человек достанет сам.
            var head = new Native.Rect { L = seen.L, T = seen.T, R = seen.R, B = seen.T + 40 };
            if (zones.Any(z => Shared(z, head) >= 60 * 20)) { zoneTries.Remove(window); return; }
            zone = ZoneOf(seen);
        }
        // Программа может настоять на своём: не спорим бесконечно.
        int tries;
        zoneTries.TryGetValue(window, out tries);
        if (tries >= 3) return;
        zoneTries[window] = tries + 1;
        if (zoomed)
            Native.SetWindowPos(window, IntPtr.Zero, zone.L + outer.L - seen.L, zone.T + outer.T - seen.T,
                zone.R - zone.L + (outer.R - outer.L) - (seen.R - seen.L), zone.B - zone.T + (outer.B - outer.T) - (seen.B - seen.T), 0x4014);
        else
            Native.SetWindowPos(window, IntPtr.Zero, Math.Max(zone.L, Math.Min(outer.L, zone.R - (outer.R - outer.L))), Math.Max(zone.T, Math.Min(outer.T, zone.B - (outer.B - outer.T))), 0, 0, 0x4015);
    }
    static bool Near(Native.Rect a, Native.Rect b)
    {
        return Math.Abs(a.L - b.L) < 4 && Math.Abs(a.T - b.T) < 4 && Math.Abs(a.R - b.R) < 4 && Math.Abs(a.B - b.B) < 4;
    }

    // Светлая или тёмная тема, как на Mac. Обои, прозрачность и цвет выделения не меняются.
    void SetTheme(bool dark)
    {
        if (backdrop == null) backdrop = new Backdrop();
        backdrop.BackColor = dark ? System.Drawing.Color.FromArgb(32, 32, 32) : System.Drawing.Color.FromArgb(240, 240, 240);
        // Высокую контрастность человек включает не ради красоты.
        if (System.Windows.Forms.SystemInformation.HighContrast) return;
        int want = dark ? 0 : 1;
        using (var key = Registry.CurrentUser.CreateSubKey("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"))
        {
            bool same = true;
            foreach (string name in new[] { "AppsUseLightTheme", "SystemUsesLightTheme" })
                if (!object.Equals(key.GetValue(name, 1), want)) { key.SetValue(name, want, RegistryValueKind.DWord); same = false; }
            if (same) return;
        }
        // Зависшая программа не должна задержать агента.
        new Thread(delegate()
        {
            IntPtr result;
            // Без первых трёх сообщений панель задач остаётся наполовину светлой.
            foreach (int message in new[] { 0x15, 0x31A, 0x320 }) NativeSeamless.SendMessageTimeout(new IntPtr(0xffff), message, IntPtr.Zero, null, 2, 300, out result);
            NativeSeamless.SendMessageTimeout(new IntPtr(0xffff), 0x1A, IntPtr.Zero, "ImmersiveColorSet", 2, 300, out result);
        }) { IsBackground = true }.Start();
    }

    // Раскладка: язык ввода Mac и язык активной программы Windows всегда совпадают, кто бы его ни сменил.
    bool layoutOn, layoutApps, layoutSettled, layoutAsked;
    string language;
    int layoutThread, layoutTries;
    string layoutApp = "";
    readonly Dictionary<string, string> layouts = new Dictionary<string, string>();

    static string LanguageOf(IntPtr layout)
    {
        try { return new CultureInfo((int)(layout.ToInt64() & 0xffff)).TwoLetterISOLanguageName; }
        catch (ArgumentException) { return null; }
    }
    static IntPtr LayoutFor(string id)
    {
        var list = new IntPtr[32];
        int count = NativeSeamless.GetKeyboardLayoutList(list.Length, list);
        for (int i = 0; i < count; i++) if (LanguageOf(list[i]) == id) return list[i];
        // Такого языка в Windows нет: берём обычную раскладку до выхода из системы, в настройки она не записывается.
        try
        {
            int number = CultureInfo.CreateSpecificCulture(id).KeyboardLayoutId;
            if ((number & 0xffff) == 0x1000 || number == 0x7f) return IntPtr.Zero;
            var loaded = NativeSeamless.LoadKeyboardLayout((number & 0xffff).ToString("x8"), 0);
            return LanguageOf(loaded) == id ? loaded : IntPtr.Zero;
        }
        catch (ArgumentException) { return IntPtr.Zero; }
    }

    // enter — человек вернулся в Windows из программы Mac: у программы может быть своя раскладка.
    void LanguageFromMac(string id, bool enter)
    {
        string own;
        if (enter && layoutApps && layouts.TryGetValue(layoutApp, out own)) { language = own; SendLanguage(); }
        else { language = id; if (layoutApps && layoutApp != "") layouts[layoutApp] = id; }
        layoutSettled = false;
        layoutTries = 0;
        layoutAsked = true;
        SyncLayout();
    }
    void SendLanguage() { Send(new Dictionary<string, object> { { "t", "lang" }, { "id", language } }); }

    void SyncLayout()
    {
        if (!layoutOn || language == null) return;
        IntPtr front = Native.GetForegroundWindow();
        if (front == IntPtr.Zero) return;
        int process, thread = Native.GetWindowThreadProcessId(front, out process);
        if (thread != layoutThread)
        {
            layoutThread = thread;
            layoutSettled = false;
            layoutTries = 0;
            if (layoutApps)
            {
                string name = "", own;
                try { name = Process.GetProcessById(process).ProcessName; } catch (ArgumentException) { } catch (InvalidOperationException) { }
                if (name != layoutApp)
                {
                    layoutApp = name;
                    if (layouts.TryGetValue(name, out own)) { if (own != language) { language = own; SendLanguage(); } }
                    else layouts[name] = language;
                }
            }
        }
        string now = LanguageOf(NativeSeamless.GetKeyboardLayout(thread));
        if (now == null) return;
        if (now == language)
        {
            layoutSettled = true;
            layoutTries = 0;
            // Okno придерживает нажатия клавиш, пока язык не сменится.
            if (layoutAsked) { layoutAsked = false; Send(new Dictionary<string, object> { { "t", "langok" } }); }
            return;
        }
        if (layoutSettled)
        {
            // Раскладку сменили в самой Windows.
            language = now;
            if (layoutApps && layoutApp != "") layouts[layoutApp] = now;
            SendLanguage();
            return;
        }
        if (layoutTries > 0 && !Due(4)) return;   // просим не чаще раза в 120 мс, а проверяем чаще
        if (++layoutTries > 5) return;   // программа не слушается, например консоль
        IntPtr layout = LayoutFor(language);
        if (layout == IntPtr.Zero) { layoutTries = 6; return; }
        var info = new NativeSeamless.ThreadInfo { Size = Marshal.SizeOf(typeof(NativeSeamless.ThreadInfo)) };
        IntPtr target = NativeSeamless.GetGUIThreadInfo(thread, ref info) && info.Focus != IntPtr.Zero ? info.Focus : front;
        Native.PostMessage(target, 0x50, IntPtr.Zero, layout);
    }

    // Какой программе принадлежит каждое окно: для значков в Dock.
    string lastPrograms = "";
    readonly Dictionary<int, string[]> programs = new Dictionary<int, string[]>();
    void SendPrograms(List<object[]> windows)
    {
        var list = new List<object[]>();
        var alive = new HashSet<int>();
        foreach (var item in windows)
        {
            if (((int)item[1] & 1) != 0) continue;
            var window = new IntPtr((long)item[0]);
            // Программы из Магазина рисуют внутри чужой рамки.
            IntPtr inner = Native.FindWindowEx(window, IntPtr.Zero, "Windows.UI.Core.CoreWindow", null);
            int process;
            Native.GetWindowThreadProcessId(inner != IntPtr.Zero ? inner : window, out process);
            string[] program;
            if (!programs.TryGetValue(process, out program)) programs[process] = program = ProgramOf(process);
            alive.Add(process);
            list.Add(new object[] { item[0], program[0], program[1] });
        }
        foreach (int gone in programs.Keys.Where(p => !alive.Contains(p)).ToList()) programs.Remove(gone);
        string text = Json.Write(list.OrderBy(i => (long)i[0]));
        if (text == lastPrograms) return;
        lastPrograms = text;
        Send(new Dictionary<string, object> { { "t", "programs" }, { "list", list } });
    }
    static string[] ProgramOf(int process)
    {
        IntPtr handle = NativeSeamless.OpenProcess(0x1000, false, process);
        if (handle == IntPtr.Zero) return new[] { "", "" };
        var path = new System.Text.StringBuilder(1024);
        int size = path.Capacity;
        bool found = NativeSeamless.QueryFullProcessImageName(handle, 0, path, ref size);
        NativeSeamless.CloseHandle(handle);
        if (!found) return new[] { "", "" };
        string name = null;
        try { name = FileVersionInfo.GetVersionInfo(path.ToString()).FileDescription; } catch (FileNotFoundException) { }
        if (string.IsNullOrWhiteSpace(name) || name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) name = Path.GetFileNameWithoutExtension(path.ToString());
        return new[] { path.ToString(), name.Trim() };
    }

    // Закрытое другими окно рисуем отдельно: Okno его ещё не видел (again = false) или обновляет картинку.
    readonly Dictionary<IntPtr, string> shots = new Dictionary<IntPtr, string>();
    static double Zoom(IntPtr window)
    {
        int x, y, own = Native.GetDpiForWindow(window);
        if (own <= 0 || NativeSeamless.GetDpiForMonitor(NativeSeamless.MonitorFromWindow(window, 2), 0, out x, out y) != 0 || x <= 0) return 1;
        return (double)own / x;
    }
    void SendShot(IntPtr window, bool again)
    {
        try
        {
            Native.Rect whole, seen;
            if (!Native.IsWindow(window) || Native.IsIconic(window) || NativeSeamless.IsHungAppWindow(window) || !Native.GetWindowRect(window, out whole)) return;
            if (Native.DwmGetWindowAttribute(window, 9, out seen, 16) != 0) seen = whole;
            // Программу без поддержки масштаба экрана Windows рисует мелко и сама растягивает. Okno растянет так же.
            double part = Zoom(window);
            int width = (int)Math.Ceiling((whole.R - whole.L) * part), height = (int)Math.Ceiling((whole.B - whole.T) * part);
            var crop = new System.Drawing.Rectangle((int)Math.Round((seen.L - whole.L) * part), (int)Math.Round((seen.T - whole.T) * part),
                (int)Math.Round((seen.R - seen.L) * part), (int)Math.Round((seen.B - seen.T) * part));
            crop.Intersect(new System.Drawing.Rectangle(0, 0, width, height));
            if (crop.Width < 2 || crop.Height < 2 || (long)width * height > 20000000) return;
            var watch = Stopwatch.StartNew();
            using (var bitmap = new System.Drawing.Bitmap(width, height, PixelFormat.Format32bppRgb))
            {
                bool drawn;
                using (var graphics = System.Drawing.Graphics.FromImage(bitmap))
                {
                    IntPtr dc = graphics.GetHdc();
                    drawn = Native.PrintWindow(window, dc, 2);
                    graphics.ReleaseHdc(dc);
                }
                if (!drawn) return;
                using (var cut = bitmap.Clone(crop, PixelFormat.Format32bppRgb))
                using (var memory = new MemoryStream())
                using (var options = new EncoderParameters(1))
                {
                    options.Param[0] = new EncoderParameter(Encoder.Quality, 88L);
                    cut.Save(memory, ImageCodecInfo.GetImageEncoders().First(c => c.FormatID == ImageFormat.Jpeg.Guid), options);
                    string hash;
                    using (var md5 = System.Security.Cryptography.MD5.Create()) hash = Convert.ToBase64String(md5.ComputeHash(memory.ToArray()));
                    lock (shots)
                    {
                        string old;
                        if (again && shots.TryGetValue(window, out old) && old == hash) return;   // окно не изменилось
                        if (shots.Count > 200) shots.Clear();
                        shots[window] = hash;
                    }
                    Send(new Dictionary<string, object> { { "t", "shot" }, { "id", window.ToInt64() }, { "ms", watch.ElapsedMilliseconds }, { "jpg", Convert.ToBase64String(memory.ToArray()) } });
                }
            }
        }
        catch (Exception e) { Debug.WriteLine(e); }
    }
}
