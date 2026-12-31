// Агент Okno. Собирается компилятором csc из .NET Framework (C# 5), который уже есть в Windows.
using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Diagnostics;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.ServiceProcess;
using System.Threading;
using Microsoft.Win32;
using System.Windows.Forms;
#if WINRT
using Windows.UI.Notifications;
using Windows.UI.Notifications.Management;
#endif

#if RU
[assembly: System.Reflection.AssemblyTitle("Открыть на Mac (Okno)")]
#else
[assembly: System.Reflection.AssemblyTitle("Open on Mac (Okno)")]
#endif

/// Тексты для человека: по-русски в русской Windows, иначе по-английски.
static class Lang
{
    static readonly bool Russian = System.Globalization.CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "ru";
    public static string T(string ru, string en) { return Russian ? ru : en; }
}

static class Native
{
    public delegate bool EnumProc(IntPtr window, IntPtr param);
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)]
    public struct AppBar { public int Size; public IntPtr Window; public int Message, Edge; public Rect Area; public IntPtr Param; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DevMode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        public short SpecVersion, DriverVersion, Size, DriverExtra;
        public int Fields, PosX, PosY, Orientation, FixedOutput;
        public short Color, Duplex, YRes, TTOption, Collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Form;
        public short LogPixels;
        public int Bits, Width, Height, Flags, Frequency;
        public int IcmMethod, IcmIntent, MediaType, DitherType, Reserved1, Reserved2, PanningWidth, PanningHeight;
    }
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr param);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr window, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr window, StringBuilder text, int max);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr window, StringBuilder text, int max);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr window, int relation);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string type, string title);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, int flags);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr value);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateDIBSection(IntPtr dc, byte[] info, int usage, out IntPtr bits, IntPtr section, int offset);
    [DllImport("user32.dll")] public static extern int GetWindowThreadProcessId(IntPtr window, out int process);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, int message, IntPtr a, IntPtr b);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int w, int h, int flags);
    [DllImport("user32.dll")] public static extern int GetDpiForWindow(IntPtr window);
    public delegate void EventProc(IntPtr hook, uint what, IntPtr window, int target, int child, uint thread, uint time);
    [StructLayout(LayoutKind.Sequential)] public struct LastInput { public int Size; public uint Time; }
    [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LastInput info);
    [DllImport("user32.dll")] public static extern IntPtr SetWinEventHook(uint first, uint last, IntPtr module, EventProc proc, int process, int thread, int flags);
    [DllImport("user32.dll")] public static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll", SetLastError = true)] public static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] public static extern bool CloseClipboard();
    [DllImport("user32.dll")] public static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll")] public static extern IntPtr GetClipboardData(uint format);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterClipboardFormat(string name);
    [DllImport("kernel32.dll")] public static extern IntPtr GlobalLock(IntPtr memory);
    [DllImport("kernel32.dll")] public static extern bool GlobalUnlock(IntPtr memory);
    [DllImport("kernel32.dll")] public static extern UIntPtr GlobalSize(IntPtr memory);
    [DllImport("shell32.dll")] public static extern void SHChangeNotify(int what, int flags, IntPtr a, IntPtr b);
    [StructLayout(LayoutKind.Sequential)] public struct SystemTime { public short Year, Month, DayOfWeek, Day, Hour, Minute, Second, Milliseconds; }
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetSystemTime(ref SystemTime time);
    [DllImport("powrprof.dll")] public static extern int CallNtPowerInformation(int level, IntPtr input, int inputSize, out int output, int outputSize);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool EnumDisplaySettings(string device, int mode, ref DevMode data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int ChangeDisplaySettings(ref DevMode data, int flags);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out Rect value, int size);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr window, int attribute, out int value, int size);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct NetResource { public int Scope, Type, DisplayType, Usage; public string LocalName, RemoteName, Comment, Provider; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct Credential
    {
        public int Flags, Type; public string TargetName, Comment; public long LastWritten;
        public int BlobSize; public IntPtr Blob; public int Persist, AttributeCount; public IntPtr Attributes;
        public string TargetAlias, UserName;
    }
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetAddConnection2(ref NetResource resource, string password, string user, int flags);
    [DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetCancelConnection2(string name, int flags, bool force);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool CredWrite(ref Credential credential, int flags);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(int action, int param, ref Rect area, int flags);
    [DllImport("shell32.dll")] public static extern IntPtr SHAppBarMessage(int message, ref AppBar data);
    [StructLayout(LayoutKind.Sequential)] public struct CursorInfo { public int Size, Flags; public IntPtr Cursor; public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] public struct IconInfo { public bool IsIcon; public int HotX, HotY; public IntPtr Mask, Color; }
    [DllImport("user32.dll")] public static extern bool GetCursorInfo(ref CursorInfo info);
    [DllImport("user32.dll")] public static extern bool GetIconInfo(IntPtr icon, out IconInfo info);
    [DllImport("user32.dll")] public static extern IntPtr LoadCursor(IntPtr instance, IntPtr id);
    [DllImport("user32.dll")] public static extern bool SetSystemCursor(IntPtr cursor, int id);
    [DllImport("user32.dll")] public static extern IntPtr CreateCursor(IntPtr instance, int hotX, int hotY, int width, int height, byte[] and, byte[] xor);
    [DllImport("user32.dll")] public static extern bool DrawIconEx(IntPtr dc, int x, int y, IntPtr icon, int width, int height, int step, IntPtr brush, int flags);
    [DllImport("user32.dll")] public static extern bool SystemParametersInfo(int action, int param, IntPtr data, int flags);
    // Масштаб экрана: тем же способом его меняет окно «Параметры» Windows.
    [DllImport("user32.dll")] public static extern int GetDisplayConfigBufferSizes(int flags, out int paths, out int modes);
    [DllImport("user32.dll")] public static extern int QueryDisplayConfig(int flags, ref int paths, byte[] pathData, ref int modes, byte[] modeData, IntPtr topology);
    [DllImport("user32.dll")] public static extern int DisplayConfigGetDeviceInfo(byte[] packet);
    [DllImport("user32.dll")] public static extern int DisplayConfigSetDeviceInfo(byte[] packet);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr value);
    [DllImport("kernel32.dll")] public static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [StructLayout(LayoutKind.Sequential)] public struct Memory { public int Size, Load; public ulong Total, Free, A, B, C, D, E; }
    [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref Memory data);
    [StructLayout(LayoutKind.Sequential)] public struct Size { public int W, H; }
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IImageFactory { [PreserveSig] int GetImage(Size size, int flags, out IntPtr bitmap); }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    public static extern void SHCreateItemFromParsingName(string path, IntPtr context, ref Guid id, [MarshalAs(UnmanagedType.Interface)] out IImageFactory item);
    [DllImport("gdi32.dll")] public static extern int GetDIBits(IntPtr dc, IntPtr bitmap, int start, int lines, byte[] bits, byte[] info, int usage);
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr window);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(string path, uint access, int share, IntPtr security, int mode, int flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)] public static extern bool FlushFileBuffers(Microsoft.Win32.SafeHandles.SafeFileHandle file);
    [DllImport("advapi32.dll")] public static extern int RegFlushKey(Microsoft.Win32.SafeHandles.SafeRegistryHandle key);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr window, IntPtr dc);
    [DllImport("user32.dll")] public static extern void mouse_event(int flags, int x, int y, int data, IntPtr extra);
    [DllImport("kernel32.dll")] public static extern int WTSGetActiveConsoleSessionId();
    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] public static extern int AssocQueryString(int flags, int kind, string name, string verb, StringBuilder result, ref int length);
}

// Пока Windows стоит на паузе или Mac спит, её часы стоят. Менять время может только служба:
// агент просит её сверить часы, а само время она берёт у Okno, поэтому подсунуть другое нельзя.
// Настройки связи с Okno. После внезапного выключения файл может оказаться пустым, поэтому те же настройки лежат и в реестре: он ведёт журнал.
static class Settings
{
    const string Key = @"SOFTWARE\Okno";
    public static readonly string File = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "config.json");
    static RegistryKey Machine() { return RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64); }

    public static Dictionary<string, object> Read()
    {
        try { return Json.Read(System.IO.File.ReadAllText(File)); }
        catch (Exception)
        {
            using (var machine = Machine())
            using (var key = machine.OpenSubKey(Key))
            {
                var text = key == null ? null : key.GetValue("config") as string;
                if (text == null) throw;
                return Json.Read(text);
            }
        }
    }
    public static void Write(string text)
    {
        if (System.IO.File.Exists(File)) System.IO.File.SetAttributes(File, FileAttributes.Normal);   // копия с компакт-диска остаётся «только для чтения»
        System.IO.File.WriteAllText(File, text);
        using (var machine = Machine())
        using (var key = machine.CreateSubKey(Key)) key.SetValue("config", text);
    }
}

class Clock : ServiceBase
{
    public const string Service = "OknoTime";
    public const int Sync = 200, Desktop = 201, Flush = 202;
    public static readonly string Flushed = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "flushed");
    static readonly DateTime Epoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    public static double Drift(object milliseconds) { return (Epoch.AddMilliseconds(Convert.ToDouble(milliseconds)) - DateTime.UtcNow).TotalSeconds; }

    /// Перед копией и снимком диска: всё, что Windows держит в памяти, должно оказаться на диске.
    static void FlushDisks()
    {
        try
        {
            foreach (string hive in new[] { "SYSTEM", "SOFTWARE" })
                using (var key = Registry.LocalMachine.OpenSubKey(hive)) Native.RegFlushKey(key.Handle);
            foreach (var drive in DriveInfo.GetDrives())
            {
                if (drive.DriveType != DriveType.Fixed) continue;
                using (var volume = Native.CreateFile(@"\\.\" + drive.Name.TrimEnd('\\'), 0x40000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero))
                    if (!volume.IsInvalid) Native.FlushFileBuffers(volume);
            }
            File.WriteAllText(Flushed, DateTime.UtcNow.Ticks.ToString());
        }
        catch (Exception e) { EventLog.WriteEntry(Service, e.ToString(), EventLogEntryType.Error); }
    }

    protected override void OnCustomCommand(int command)
    {
        if (command == Desktop) { RestartDesktop(); return; }
        if (command == Flush) { FlushDisks(); return; }
        if (command != Sync) return;
        try
        {
            var config = Settings.Read();
            using (var client = new TcpClient { ReceiveTimeout = 3000, SendTimeout = 3000 })
            {
                client.Connect("10.0.2.2", Convert.ToInt32(config["port"]));
                byte[] ask = Encoding.UTF8.GetBytes(Json.Write(new Dictionary<string, object> { { "t", "time" }, { "token", config["token"] } }) + "\n");
                client.GetStream().Write(ask, 0, ask.Length);
                string line = new StreamReader(client.GetStream()).ReadLine();
                if (line == null) return;
                double drift = Drift(Json.Read(line)["ms"]);
                if (Math.Abs(drift) < 1) return;
                var now = DateTime.UtcNow.AddSeconds(drift);
                var time = new Native.SystemTime { Year = (short)now.Year, Month = (short)now.Month, Day = (short)now.Day, Hour = (short)now.Hour,
                    Minute = (short)now.Minute, Second = (short)now.Second, Milliseconds = (short)now.Millisecond };
                if (!Native.SetSystemTime(ref time)) EventLog.WriteEntry("SetSystemTime: " + Marshal.GetLastWin32Error(), EventLogEntryType.Error);
            }
        }
        catch (Exception e) { EventLog.WriteEntry(e.ToString(), EventLogEntryType.Error); }
    }

    // Процесс Mac, рисовавший рабочий стол, погиб, и dwm.exe ждёт его вечно. Закрыть dwm.exe может только служба,
    // новый Windows запускает сама, окна программ при этом остаются.
    static void RestartDesktop()
    {
        int session = Native.WTSGetActiveConsoleSessionId();
        foreach (var process in Process.GetProcessesByName("dwm"))
            using (process)
                try { if (process.SessionId == session) process.Kill(); }
                catch (Exception e) { EventLog.WriteEntry(Service, e.ToString(), EventLogEntryType.Error); }
    }
}

// Звучит ли что-нибудь в Windows.
static class Sound
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Enumerator { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IEnumerator { void EnumAudioEndpoints(int flow, int mask, out IntPtr list); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice { [PreserveSig] int Activate(ref Guid id, int context, IntPtr parameters, [MarshalAs(UnmanagedType.IUnknown)] out object result); }
    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMeter { [PreserveSig] int GetPeakValue(out float peak); }

    public static bool Playing()
    {
        try
        {
            IDevice device;
            object meter;
            var id = typeof(IMeter).GUID;
            float peak;
            return ((IEnumerator)new Enumerator()).GetDefaultAudioEndpoint(0, 1, out device) == 0
                && device.Activate(ref id, 23, IntPtr.Zero, out meter) == 0 && ((IMeter)meter).GetPeakValue(out peak) == 0 && peak > 0.0005f;
        }
        catch (Exception) { return false; }
    }
}

// Служба запускается вместе с Windows и ставит новую версию агента с диска Okno.
class Updater : ServiceBase
{
    protected override void OnStart(string[] args) { new Thread(Work).Start(); }

    void Work()
    {
        try
        {
            string home = AppDomain.CurrentDomain.BaseDirectory;
            // Диски USB появляются не сразу.
            for (int i = 0; i < 15; i++, Thread.Sleep(2000))
                foreach (var drive in DriveInfo.GetDrives())
                {
                    if (drive.DriveType != DriveType.CDRom || !drive.IsReady) continue;
                    string source = Path.Combine(drive.RootDirectory.FullName, "okno");
                    if (!File.Exists(Path.Combine(source, "version.txt"))) continue;
                    // Чужому диску не доверяем: ключ должен совпасть с ключом этой машины.
                    if ((string)Json.Read(File.ReadAllText(Path.Combine(source, "config.json")))["token"] != (string)Settings.Read()["token"]) continue;
                    // Порт Okno мог смениться и без новой версии агента.
                    string settings = File.ReadAllText(Path.Combine(source, "config.json"));
                    if (!File.Exists(Settings.File) || File.ReadAllText(Settings.File) != settings) Settings.Write(settings);
                    string installed = Path.Combine(home, "version.txt");
                    if (File.Exists(installed) && File.ReadAllText(installed) == File.ReadAllText(Path.Combine(source, "version.txt"))) return;
                    var info = new ProcessStartInfo("powershell.exe",
                        "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(source, "install.ps1") + "\" -AgentOnly");
                    info.UseShellExecute = false;
                    info.CreateNoWindow = true;
                    Process.Start(info).WaitForExit();
                    return;
                }
        }
        catch (Exception e) { EventLog.WriteEntry(e.ToString(), EventLogEntryType.Error); }
        finally { Stop(); }
    }
}

// Почти прозрачное окно под указателем: принимает перетаскиваемые файлы вместо программ Mac.
class DropCatcher : Form
{
    public Action<string[]> Caught = delegate { };
    readonly System.Windows.Forms.Timer life = new System.Windows.Forms.Timer();

    public DropCatcher()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        AllowDrop = true;
        Opacity = 0.01;
        life.Tick += delegate { Finish(); };
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80; return p; } }

    public void Offer()
    {
        var at = Cursor.Position;
        Bounds = new System.Drawing.Rectangle(at.X - 150, at.Y - 150, 300, 300);
        Show();
        BringToFront();
        life.Stop();
        life.Interval = 700;
        life.Start();
        // OLE ищет приёмник заново, только когда указатель сдвинулся.
        Native.mouse_event(1, 2, 0, 0, IntPtr.Zero);
        Native.mouse_event(1, -2, 0, 0, IntPtr.Zero);
    }
    void Finish() { life.Stop(); Hide(); }
    protected override void OnDragEnter(DragEventArgs e)
    {
        // Эффект «нет»: Windows отменит своё перетаскивание, исходные файлы не тронет.
        e.Effect = DragDropEffects.None;
        var paths = e.Data.GetDataPresent(DataFormats.FileDrop) ? e.Data.GetData(DataFormats.FileDrop) as string[] : null;
        if (paths == null || paths.Length == 0) { Finish(); return; }
        life.Stop();
        life.Interval = 3000;
        life.Start();
        Caught(paths);
    }
    protected override void OnDragOver(DragEventArgs e) { e.Effect = DragDropEffects.None; }
    protected override void OnDragLeave(EventArgs e) { Finish(); }
}

// Ровный фон позади всех окон: в Coherence обои не должны мелькать у краёв. Сами обои не меняются.
class Backdrop : Form
{
    public Backdrop()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        BackColor = System.Drawing.Color.FromArgb(240, 240, 240);
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000 | 0x80; return p; } }
    public void Cover()
    {
        if (!Visible) Show();
        // Самый низ, но над рабочим столом; окно не активируется.
        Native.SetWindowPos(Handle, new IntPtr(1), 0, 0, Native.GetSystemMetrics(0), Native.GetSystemMetrics(1), 0x10);
    }
}

partial class Agent : ApplicationContext
{
    readonly Dictionary<string, object> config;
    readonly Control ui = new Control();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly object writeLock = new object();
    readonly Dictionary<string, FileStream> files = new Dictionary<string, FileStream>();
    volatile NetworkStream stream;
    bool coherence, showTaskbar, clipboardOn = true;
    string lastWindows = "";
    Backdrop backdrop;
    readonly List<IntPtr> hooks = new List<IntPtr>();
    Native.EventProc onWindowEvent;   // пока ловушка стоит, сборщик мусора не должен его убрать
    bool windowsChanged;
    int savedAnimation = -1;
    uint clipboardSequence;
    IntPtr savedTaskbar = new IntPtr(-1);
    readonly string self = System.Reflection.Assembly.GetExecutingAssembly().Location;
    readonly DateTime started = File.GetLastWriteTimeUtc(System.Reflection.Assembly.GetExecutingAssembly().Location);
    DateTime nextCheck = DateTime.UtcNow.AddSeconds(5);
    Dictionary<string, object> share;
    volatile string exchange;   // папка обмена на Mac, когда она подключена
    int[] insets = new int[4];   // место под строку меню и Dock в Coherence: слева, сверху, справа, снизу
    // ticks — время в долях по 30 мс. Пока человек работает, таймер идёт в этом темпе, в покое вчетверо реже.
    const int Step = 30, Rest = 4;
    readonly Stopwatch clock = Stopwatch.StartNew();
    int wantedWidth, wantedHeight, resizeTries, ticks, ticksBefore, busyUntil;
    readonly DropCatcher catcher = new DropCatcher();
    List<string> dragged = new List<string>();
    volatile bool notify;
    const int PrinterPort = 47812;
    public static readonly string OpenQueue = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Okno", "open");
    const long CopyLimit = 500L << 20;

    static DateTime entered, alone;   // для замеров запуска

    [STAThread]
    static void Main(string[] args)
    {
        entered = DateTime.Now;
        if (args.Length > 0 && args[0] == "/service") { ServiceBase.Run(new Updater { ServiceName = "OknoUpdate" }); return; }
        if (args.Length > 0 && args[0] == "/time") { ServiceBase.Run(new Clock { ServiceName = Clock.Service }); return; }
        // Windows открывает документ: передаём путь работающему агенту.
        if (args.Length > 1 && args[0] == "/open")
        {
            Directory.CreateDirectory(Agent.OpenQueue);
            string request = Path.Combine(Agent.OpenQueue, Guid.NewGuid().ToString("N"));
            File.WriteAllText(request + ".tmp", args[1]);
            File.Move(request + ".tmp", request + ".txt");
            return;
        }
        using (var mutex = new Mutex(false, "OknoAgent"))
        {
            // При обновлении ждём, пока завершится прежняя версия.
            try { if (!mutex.WaitOne(10000)) return; } catch (AbandonedMutexException) { }
            alone = DateTime.Now;
            try { Native.SetProcessDpiAwarenessContext(new IntPtr(-4)); } catch (EntryPointNotFoundException) { }
            Application.Run(new Agent());
        }
    }

    Agent()
    {
        string folder = AppDomain.CurrentDomain.BaseDirectory;
        config = Settings.Read();
        ui.CreateControl();
        IntPtr force = ui.Handle;
        clipboardSequence = Native.GetClipboardSequenceNumber();
        try { RegisterMacFiles(); } catch (Exception e) { Debug.WriteLine(e); }
        timer.Interval = Step;
        timer.Tick += delegate { Tick(); };
        timer.Start();
        catcher.Caught = delegate(string[] paths)
        {
            dragged = new List<string>(paths);
            var items = new List<object[]>();
            foreach (string path in paths) items.Add(new object[] { Path.GetFileName(path.TrimEnd('\\')), Directory.Exists(path) });
            Send(new Dictionary<string, object> { { "t", "drag" }, { "items", items } });
        };
        new Thread(Network) { IsBackground = true }.Start();
        new Thread(Printer) { IsBackground = true }.Start();
#if WINRT
        new Thread(Notifications) { IsBackground = true }.Start();
#endif
        Application.ApplicationExit += delegate { coherence = false; Seamless(); SetTaskbar(false); ShareCursors(false); };
        using (var key = Registry.CurrentUser.CreateSubKey("Software\\Okno"))
            if (key.GetValue("Taskbar") is int) { savedTaskbar = new IntPtr((int)key.GetValue("Taskbar")); SetTaskbar(false); }
        // После аварийного завершения указатели могли остаться прозрачными.
        Native.SystemParametersInfo(0x57, 0, IntPtr.Zero, 0);
    }

    void Network()
    {
        // При входе в Windows сеть появляется не сразу: первую минуту пробуем чаще.
        var born = Process.GetCurrentProcess().StartTime;
        double begun = (entered - born).TotalSeconds;
        for (int tries = 1; ; tries++)
        {
            try
            {
                using (var client = new TcpClient())
                {
                    client.NoDelay = true;
                    // Порт Okno служба могла сменить уже после запуска агента.
                    var fresh = Settings.Read();
                    client.Connect("10.0.2.2", Convert.ToInt32(fresh["port"]));
                    var reader = new StreamReader(client.GetStream(), new UTF8Encoding(false));
                    stream = client.GetStream();
                    Send(new Dictionary<string, object> {
                        { "t", "hello" }, { "token", config["token"] },
                        { "gpu", File.Exists(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "gpu.ok")) },
                        { "version", InstalledVersion() }, { "system", SystemBuild() },
                        { "times", new object[] { begun, (alone - born).TotalSeconds, (DateTime.Now - born).TotalSeconds, clock.Elapsed.TotalSeconds, tries } } });
                    SendApps();
                    string line;
                    while ((line = reader.ReadLine()) != null)
                    {
                        var message = Json.Read(line);
                        ui.Invoke((Action)delegate { Hurry(); try { Handle(message); } catch (Exception e) { Debug.WriteLine(e); } });
                    }
                }
            }
            catch (Exception e) { Debug.WriteLine(e); }
            stream = null;
            try { ui.Invoke((Action)Disconnected); } catch (InvalidOperationException) { return; }
            Thread.Sleep(clock.Elapsed.TotalSeconds < 60 ? 250 : 2000);
        }
    }

    void Disconnected()
    {
        coherence = false;
        Seamless();
        ShareCursors(false);
        exchange = null;
        lastWindows = "";
        SetTaskbar(false);
        foreach (var file in files.Values) file.Dispose();
        files.Clear();
    }

    void Send(Dictionary<string, object> message)
    {
        var target = stream;
        if (target == null) return;
        byte[] data = Encoding.UTF8.GetBytes(Json.Write(message) + "\n");
        try { lock (writeLock) target.Write(data, 0, data.Length); } catch (IOException) { } catch (ObjectDisposedException) { }
    }

    void Handle(Dictionary<string, object> m)
    {
        switch ((string)m["t"])
        {
            case "coherence":
                coherence = (bool)m["on"];
                showTaskbar = (bool)m["taskbar"];
                lastWindows = lastPrograms = "";
                insets = new int[4];
                if (m.ContainsKey("insets"))
                {
                    int n = 0;
                    foreach (object value in (System.Collections.IEnumerable)m["insets"]) if (n < 4) insets[n++] = Convert.ToInt32(value);
                }
                SetZones(m);
                SetTaskbar(coherence);
                Seamless();
                break;
            case "activate": Activate(new IntPtr(Convert.ToInt64(m["id"]))); break;
            case "minimize": Native.ShowWindowAsync(new IntPtr(Convert.ToInt64(m["id"])), 6); break;
            case "close": Native.PostMessage(new IntPtr(Convert.ToInt64(m["id"])), 0x10, IntPtr.Zero, IntPtr.Zero); break;
            case "clipboard": clipboardOn = (bool)m["on"]; break;
            case "docback": new Thread(delegate() { ReturnDocument(m); }) { IsBackground = true }.Start(); break;
            case "handlers": RegisterHandlers(m); break;
            case "cursor": ShareCursors((bool)m["on"]); break;
            case "trim":
                // Возвращает свободное место диска Windows на Mac.
                Process.Start(new ProcessStartInfo("powershell.exe", "-NoProfile -Command \"Optimize-Volume -DriveLetter C -ReTrim\"") { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden });
                break;
            case "clip":
                clipFromMac = m;
                clipFails = 0;
                clipFromMacAfter = Native.GetClipboardSequenceNumber();
                TakeClipboard();
                break;
            case "resize":
                wantedWidth = Convert.ToInt32(m["w"]);
                wantedHeight = Convert.ToInt32(m["h"]);
                wantedScale = m.ContainsKey("scale") ? Convert.ToInt32(m["scale"]) : 0;
                resizeTries = 0;
                screen = null;
                Resize();
                break;
            case "time":
                if (Math.Abs(Clock.Drift(m["ms"])) < 2) break;
                using (var service = new ServiceController(Clock.Service)) service.ExecuteCommand(Clock.Sync);
                break;
            case "flush":
                new Thread(delegate()
                {
                    try
                    {
                        var before = File.GetLastWriteTimeUtc(Clock.Flushed);
                        using (var service = new ServiceController(Clock.Service)) service.ExecuteCommand(Clock.Flush);
                        for (int i = 0; i < 200 && File.GetLastWriteTimeUtc(Clock.Flushed) == before; i++) Thread.Sleep(50);
                    }
                    catch (Exception e) { Debug.WriteLine(e); }
                    Send(new Dictionary<string, object> { { "t", "flushed" } });
                }) { IsBackground = true }.Start();
                break;
            case "desktop":
                using (var service = new ServiceController(Clock.Service)) service.ExecuteCommand(Clock.Desktop);
                break;
            case "launch": Open((string)m["path"]); break;
            case "open":
                foreach (object path in (System.Collections.IEnumerable)m["paths"]) Open((string)path);
                break;
            case "notify": notify = (bool)m["on"]; break;
            case "restart": Restart(m.ContainsKey("update") && (bool)m["update"]); break;
            case "report": Report(); break;
            case "bigicon": SendBigIcon((string)m["path"]); break;
            case "dragout": catcher.Offer(); break;
            case "dragfetch": CopyToMac(dragged, "drag"); break;
            case "file": ReceiveFile(m); break;
            case "share":
                share = m;
                new Thread(delegate() { ConnectShares(m); }) { IsBackground = true }.Start();
                break;
            default: SeamlessMessage(m); break;
        }
    }

    // Указатели Windows: номер в системе, имя для Okno. Системные делаем прозрачными, их рисует macOS.
    static readonly int[] CursorIds = { 32512, 32513, 32514, 32515, 32516, 32642, 32643, 32644, 32645, 32646, 32648, 32649, 32650, 32651 };
    Dictionary<IntPtr, string> cursors;
    readonly HashSet<string> sentCursors = new HashSet<string>();
    readonly Dictionary<string, Dictionary<string, object>> cursorImages = new Dictionary<string, Dictionary<string, object>>();
    string lastCursor;

    void ShareCursors(bool on)
    {
        if (cursors != null) Native.SystemParametersInfo(0x57, 0, IntPtr.Zero, 0);
        cursors = null;
        lastCursor = null;
        sentCursors.Clear();
        cursorImages.Clear();
        if (!on) return;
        Native.SystemParametersInfo(0x57, 0, IntPtr.Zero, 0);
        foreach (int id in CursorIds)
        {
            string name = id == 32513 ? "ibeam" : id.ToString();
            var image = CursorImage(Native.LoadCursor(IntPtr.Zero, new IntPtr(id)));
            if (image == null) continue;
            image["t"] = "cursor";
            image["id"] = name;
            cursorImages[name] = image;
        }
        var found = new Dictionary<IntPtr, string>();
        byte[] and = new byte[128], xor = new byte[128];
        for (int i = 0; i < and.Length; i++) and[i] = 255;
        foreach (int id in CursorIds)
        {
            string name = id == 32513 ? "ibeam" : id.ToString();
            if (!cursorImages.ContainsKey(name)) continue;
            Native.SetSystemCursor(Native.CreateCursor(IntPtr.Zero, 0, 0, 32, 32, and, xor), id);
            found[Native.LoadCursor(IntPtr.Zero, new IntPtr(id))] = name;
        }
        cursors = found;
    }

    void SendCursor()
    {
        var info = new Native.CursorInfo { Size = Marshal.SizeOf(typeof(Native.CursorInfo)) };
        if (!Native.GetCursorInfo(ref info)) return;
        string name;
        // Своим указателем программы управляет сама Windows, он остаётся в кадре.
        if ((info.Flags & 1) == 0 || !cursors.TryGetValue(info.Cursor, out name)) name = "";
        if (name == lastCursor) return;
        lastCursor = name;
        Send(name != "" && sentCursors.Add(name) ? cursorImages[name] : new Dictionary<string, object> { { "t", "cursor" }, { "id", name } });
    }

    // Рисуем на чёрном и на белом: по разнице видно прозрачность каждой точки.
    static Dictionary<string, object> CursorImage(IntPtr cursor)
    {
        Native.IconInfo info;
        if (cursor == IntPtr.Zero || !Native.GetIconInfo(cursor, out info)) return null;
        int width, height;
        using (var shape = System.Drawing.Image.FromHbitmap(info.Color != IntPtr.Zero ? info.Color : info.Mask))
        {
            width = shape.Width;
            height = info.Color != IntPtr.Zero ? shape.Height : shape.Height / 2;
        }
        Native.DeleteObject(info.Mask);
        if (info.Color != IntPtr.Zero) Native.DeleteObject(info.Color);
        using (var black = new System.Drawing.Bitmap(width, height, PixelFormat.Format32bppRgb))
        using (var white = new System.Drawing.Bitmap(width, height, PixelFormat.Format32bppRgb))
        using (var result = new System.Drawing.Bitmap(width, height, PixelFormat.Format32bppArgb))
        using (var memory = new MemoryStream())
        {
            foreach (var target in new[] { black, white })
                using (var graphics = System.Drawing.Graphics.FromImage(target))
                {
                    graphics.Clear(target == black ? System.Drawing.Color.Black : System.Drawing.Color.White);
                    IntPtr dc = graphics.GetHdc();
                    Native.DrawIconEx(dc, 0, 0, cursor, width, height, 0, IntPtr.Zero, 3);
                    graphics.ReleaseHdc(dc);
                }
            for (int y = 0; y < height; y++) for (int x = 0; x < width; x++)
            {
                var b = black.GetPixel(x, y); var w = white.GetPixel(x, y);
                int alpha = Math.Min(255, 255 - (w.G - b.G));
                if (alpha <= 0) continue;
                Func<int, int> clean = delegate(int v) { return w.G < b.G ? 0 : Math.Min(255, v * 255 / alpha); };
                result.SetPixel(x, y, System.Drawing.Color.FromArgb(alpha, clean(b.R), clean(b.G), clean(b.B)));
            }
            result.Save(memory, ImageFormat.Png);
            return new Dictionary<string, object> { { "png", Convert.ToBase64String(memory.ToArray()) }, { "x", info.HotX }, { "y", info.HotY } };
        }
    }

    long lastIdle, lastBusy;
    // Версия с диска Okno, из которой поставлен этот агент.
    static string InstalledVersion()
    {
        string file = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "version.txt");
        return File.Exists(file) ? File.ReadAllText(file).Trim() : "";
    }

    static string SystemBuild()
    {
        using (var key = Registry.LocalMachine.OpenSubKey("SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion"))
            return key == null ? "" : key.GetValue("EditionID") + " " + key.GetValue("DisplayVersion") + " " + key.GetValue("CurrentBuild") + "." + key.GetValue("UBR");
    }

    // Новый экземпляр сам дождётся завершения этого. Служба обновления требует прав: их спросит Windows.
    void Restart(bool update)
    {
        if (update) Process.Start(new ProcessStartInfo("sc.exe", "start OknoUpdate") { UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden });
        else { Process.Start(new ProcessStartInfo(Application.ExecutablePath) { UseShellExecute = false }); Application.Exit(); }
    }

    // Состояние драйверов и служб для отчёта: только наши и виртуальные устройства, без имён и путей.
    void Report()
    {
        var lines = new List<string>();
        foreach (string name in new[] { "NetKvm", "VioGpu3D", "VioGpuDod", "BALLOON", "VirtioSerial", "OknoUpdate", "OknoTime", "Spooler" })
            try { using (var service = new ServiceController(name)) lines.Add(name + ": " + service.Status); }
            catch (InvalidOperationException) { lines.Add(name + ": -"); }
        Send(new Dictionary<string, object> { { "t", "report" }, { "lines", lines } });
    }

    string gpuName;
    void SendStats()
    {
        long idle, kernel, user;
        Native.GetSystemTimes(out idle, out kernel, out user);
        long total = kernel + user, spent = total - lastBusy;
        int cpu = lastBusy == 0 || spent <= 0 ? 0 : (int)(100 - 100 * (idle - lastIdle) / spent);
        lastIdle = idle;
        lastBusy = total;
        var memory = new Native.Memory { Size = Marshal.SizeOf(typeof(Native.Memory)) };
        Native.GlobalMemoryStatusEx(ref memory);
        int required;
        Native.CallNtPowerInformation(16, IntPtr.Zero, 0, out required, 4);
        bool active = (required & 2) != 0 || Sound.Playing();   // видео, показ слайдов, звонок
        ReportScreen();
        var disk = new DriveInfo("C");
        var area = new Native.Rect();
        Native.SystemParametersInfo(48, 0, ref area, 0);
        if (gpuName == null || Due(660))
        {
            gpuName = "";
            using (var key = Registry.LocalMachine.OpenSubKey("SYSTEM\\CurrentControlSet\\Services\\VioGpu3D\\Enum"))
                if (key != null && Convert.ToInt32(key.GetValue("Count", 0)) > 0) gpuName = "3D";
        }
        Send(new Dictionary<string, object> { { "t", "stats" }, { "cpu", Math.Max(0, Math.Min(100, cpu)) },
            { "total", memory.Total / 1073741824.0 }, { "used", (memory.Total - memory.Free) / 1073741824.0 },
            { "disk", disk.TotalSize / 1073741824.0 }, { "free", disk.AvailableFreeSpace / 1073741824.0 }, { "gpu", gpuName }, { "active", active }, { "area", new[] { area.L, area.T, area.R, area.B } } });
    }

    // В отдельном потоке: папка Mac может не отвечать, а агент должен работать дальше.
    void Open(string path)
    {
        var thread = new Thread(delegate() { OpenNow(path); }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
    }

    void OpenNow(string path)
    {
        try
        {
            // Документ, который Windows сама отдаёт на Mac, вернулся бы обратно: предлагаем выбрать программу.
            var program = new StringBuilder(1024);
            int length = program.Capacity;
            bool ours = Native.AssocQueryString(0, 2, Path.GetExtension(path), null, program, ref length) == 0
                && string.Equals(program.ToString(), self, StringComparison.OrdinalIgnoreCase);
            if (ours) Process.Start(new ProcessStartInfo("rundll32.exe", "shell32.dll,OpenAs_RunDLL " + path) { UseShellExecute = false });
            else Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
        }
        catch (Exception e) { Send(new Dictionary<string, object> { { "t", "note" }, { "text", Lang.T("Windows не открыла «", "Windows couldn’t open “") + Path.GetFileName(path) + Lang.T("»: ", "”: ") + e.Message } }); }
    }

    // Принтер «Принтер Mac» присылает сюда готовый PDF, одно подключение — один документ.
    void Printer()
    {
        TcpListener listener;
        try { listener = new TcpListener(IPAddress.Loopback, PrinterPort); listener.Start(); }
        catch (SocketException e) { Debug.WriteLine(e); return; }
        while (true)
        {
            string file = Path.Combine(Path.GetTempPath(), "okno-" + Guid.NewGuid().ToString("N") + ".pdf");
            try
            {
                using (var client = listener.AcceptTcpClient())
                using (var output = new FileStream(file, FileMode.CreateNew))
                {
                    client.ReceiveTimeout = 300000;
                    client.GetStream().CopyTo(output);
                }
                if (new FileInfo(file).Length == 0) continue;   // Windows проверяет связь
                for (int i = 0; i < 60 && exchange == null; i++) Thread.Sleep(1000);
                string root = exchange;
                if (root == null) throw new IOException(Lang.T("папки Mac не подключены", "the Mac folders aren’t connected"));
                string id = Guid.NewGuid().ToString("N");
                Directory.CreateDirectory(Path.Combine(root, id));
                File.Copy(file, Path.Combine(root, id, Lang.T("Печать из Windows.pdf", "Printed from Windows.pdf")));
                Send(new Dictionary<string, object> { { "t", "files" }, { "id", id }, { "action", "print" } });
            }
            catch (Exception e) { Send(new Dictionary<string, object> { { "t", "note" }, { "text", Lang.T("Документ не напечатан: ", "The document wasn’t printed: ") + e.Message } }); }
            finally { try { File.Delete(file); } catch (IOException) { } }
        }
    }

#if WINRT
    static T Wait<T>(Windows.Foundation.IAsyncOperation<T> work)
    {
        while (work.Status == Windows.Foundation.AsyncStatus.Started) Thread.Sleep(20);
        return work.GetResults();
    }

    void Notifications()
    {
        try
        {
            var listener = UserNotificationListener.Current;
            var request = (Windows.Foundation.IAsyncOperation<UserNotificationListenerAccessStatus>)ui.Invoke((Func<object>)delegate { return listener.RequestAccessAsync(); });
            var access = Wait(request);
            Send(new Dictionary<string, object> { { "t", "notifyaccess" }, { "status", access.ToString() } });
            if (access != UserNotificationListenerAccessStatus.Allowed) return;
            HashSet<uint> seen = null;
            for (; ; Thread.Sleep(1500))
            {
                if (!notify) { seen = null; continue; }
                var now = new HashSet<uint>();
                foreach (var item in Wait(listener.GetNotificationsAsync(NotificationKinds.Toast)))
                {
                    now.Add(item.Id);
                    if (seen == null || seen.Contains(item.Id)) continue;
                    var texts = new List<string>();
                    string app = "";
                    try { app = item.AppInfo.DisplayInfo.DisplayName; } catch (Exception) { }
                    var binding = item.Notification.Visual.GetBinding(KnownNotificationBindings.ToastGeneric);
                    if (binding != null) foreach (var text in binding.GetTextElements()) texts.Add(text.Text);
                    if (texts.Count > 0) Send(new Dictionary<string, object> { { "t", "toast" }, { "app", app }, { "texts", texts } });
                }
                seen = now;
            }
        }
        catch (Exception e) { Send(new Dictionary<string, object> { { "t", "notifyaccess" }, { "status", e.GetBaseException().Message } }); }
    }
#endif

    // Крупный значок программы для Dock.
    void SendBigIcon(string path)
    {
        int side = 256;
        var bits = IconBits(path, side);
        // Когда крупного значка нет, Windows кладёт мелкий в середину пустой рамки: берём сам значок.
        bool framed = bits != null;
        for (int i = 40; framed && i < 216; i++)
            foreach (int at in new[] { 60 * side + i, 195 * side + i, i * side + 60, i * side + 195 }) if (bits[at * 4 + 3] > 8) framed = false;
        if (framed)
        {
            var small = IconBits(path, 48);
            if (small != null) { bits = small; side = 48; }
        }
        if (bits == null) return;
        using (var bitmap = new System.Drawing.Bitmap(side, side, PixelFormat.Format32bppPArgb))
        using (var memory = new MemoryStream())
        {
            var data = bitmap.LockBits(new System.Drawing.Rectangle(0, 0, side, side), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            Marshal.Copy(bits, 0, data.Scan0, bits.Length);
            bitmap.UnlockBits(data);
            bitmap.Save(memory, ImageFormat.Png);
            Send(new Dictionary<string, object> { { "t", "bigicon" }, { "path", path }, { "png", Convert.ToBase64String(memory.ToArray()) } });
        }
    }

    static byte[] IconBits(string path, int side)
    {
        var id = typeof(Native.IImageFactory).GUID;
        Native.IImageFactory item;
        Native.SHCreateItemFromParsingName(path, IntPtr.Zero, ref id, out item);
        IntPtr shape;
        if (item.GetImage(new Native.Size { W = side, H = side }, 4, out shape) != 0) return null;
        var header = new byte[40];
        BitConverter.GetBytes(40).CopyTo(header, 0);
        BitConverter.GetBytes(side).CopyTo(header, 4);
        BitConverter.GetBytes(-side).CopyTo(header, 8);
        BitConverter.GetBytes((short)1).CopyTo(header, 12);
        BitConverter.GetBytes((short)32).CopyTo(header, 14);
        var bits = new byte[side * side * 4];
        IntPtr dc = Native.GetDC(IntPtr.Zero);
        int lines = Native.GetDIBits(dc, shape, 0, side, bits, header, 0);
        Native.ReleaseDC(IntPtr.Zero, dc);
        Native.DeleteObject(shape);
        return lines == 0 ? null : bits;
    }

    void ReceiveFile(Dictionary<string, object> m)
    {
        string id = (string)m["id"];
        FileStream file;
        if (!files.TryGetValue(id, out file))
        {
            string name = Path.GetFileName((string)m["name"]);
            foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '_');
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            string path = Path.Combine(desktop, name);
            for (int i = 2; File.Exists(path); i++)
                path = Path.Combine(desktop, Path.GetFileNameWithoutExtension(name) + " " + i + Path.GetExtension(name));
            files[id] = file = new FileStream(path, FileMode.CreateNew);
        }
        byte[] data = Convert.FromBase64String((string)m["data"]);
        file.Write(data, 0, data.Length);
        if ((bool)m["last"]) { file.Dispose(); files.Remove(id); }
    }

    readonly Control[] bars = new Control[4];

    // Место под строку меню и Dock держат невидимые панели (AppBar): Проводник учитывает их сам.
    // Прямую запись рабочей области он через секунду отменяет.
    void ReserveInsets()
    {
        var now = new Native.Rect();
        if (!Native.SystemParametersInfo(48, 0, ref now, 0)) return;
        int width = Native.GetSystemMetrics(0), height = Native.GetSystemMetrics(1);
        if (width - insets[0] - insets[2] < 320 || height - insets[1] - insets[3] < 240) return;
        if (now.L == insets[0] && now.T == insets[1] && now.R == width - insets[2] && now.B == height - insets[3]) return;
        for (int edge = 0; edge < 4; edge++)
        {
            if (insets[edge] == 0) { ReleaseBar(edge); continue; }
            if (bars[edge] == null) { bars[edge] = new Control(); bars[edge].CreateControl(); }
            var data = new Native.AppBar { Size = Marshal.SizeOf(typeof(Native.AppBar)), Window = bars[edge].Handle, Message = 0x8001, Edge = edge };
            Native.SHAppBarMessage(0, ref data);
            data.Area = new Native.Rect { R = width, B = height };
            if (edge == 0) data.Area.R = insets[0];
            if (edge == 1) data.Area.B = insets[1];
            if (edge == 2) data.Area.L = width - insets[2];
            if (edge == 3) data.Area.T = height - insets[3];
            Native.SHAppBarMessage(3, ref data);
        }
    }

    void ReleaseBar(int edge)
    {
        if (bars[edge] == null) return;
        var data = new Native.AppBar { Size = Marshal.SizeOf(typeof(Native.AppBar)), Window = bars[edge].Handle };
        Native.SHAppBarMessage(1, ref data);
        bars[edge].Dispose();
        bars[edge] = null;
    }

    // Драйвер добавляет новый размер в список не сразу: ждём точного совпадения до 5 секунд,
    // а потом берём режим с ближайшими пропорциями, чтобы не получить 4:3 на широком экране.
    static readonly int[] Scales = { 100, 125, 150, 175, 200, 225, 250, 300, 350, 400, 450, 500 };
    int wantedScale;

    byte[] ReadScale()
    {
        int paths, modes;
        if (Native.GetDisplayConfigBufferSizes(2, out paths, out modes) != 0 || paths == 0) return null;
        byte[] path = new byte[paths * 72], mode = new byte[modes * 64];
        if (Native.QueryDisplayConfig(2, ref paths, path, ref modes, mode, IntPtr.Zero) != 0) return null;
        // Заголовок: тип, размер, видеокарта (8 байт), источник (4 байта).
        var packet = new byte[32];
        BitConverter.GetBytes(-3).CopyTo(packet, 0);
        BitConverter.GetBytes(32).CopyTo(packet, 4);
        Array.Copy(path, 0, packet, 8, 12);
        return Native.DisplayConfigGetDeviceInfo(packet) == 0 ? packet : null;
    }

    int[] screen;   // что стоит на экране после подгонки: ширина, высота, масштаб
    int[] chosen;
    int chosenTimes;

    // Разрешение или масштаб сменили в самой Windows: Okno запомнит выбор и больше не будет его отменять.
    void ReportScreen()
    {
        if (wantedWidth == 0 || resizeTries > 0) return;
        var packet = ReadScale();
        var mode = new Native.DevMode { Size = (short)Marshal.SizeOf(typeof(Native.DevMode)) };
        var saved = mode;
        if (packet == null || !Native.EnumDisplaySettings(null, -1, ref mode) || !Native.EnumDisplaySettings(null, -2, ref saved)) return;
        int index = BitConverter.ToInt32(packet, 24) - BitConverter.ToInt32(packet, 20);
        if (index < 0 || index >= Scales.Length) return;
        var now = new[] { mode.Width, mode.Height, Scales[index] };
        if (screen == null)
        {
            // Первый замер после подгонки может застать экран на полпути, поэтому ждём двух одинаковых.
            if (chosen != null && chosen.SequenceEqual(now)) { screen = now; chosenTimes = 0; }
            chosen = now;
            return;
        }
        bool size = now[0] != screen[0] || now[1] != screen[1];
        // Программа на весь экран меняет разрешение временно, в настройки Windows оно не попадает.
        if (now.SequenceEqual(screen) || (size && (coherence || saved.Width != mode.Width || saved.Height != mode.Height))) { chosenTimes = 0; return; }
        if (chosen == null || !chosen.SequenceEqual(now)) { chosen = now; chosenTimes = 0; }
        // Новое разрешение Windows сама отменяет через 15 секунд, если его не подтвердили.
        if (++chosenTimes < (size ? 9 : 2)) return;
        Send(new Dictionary<string, object> { { "t", "screen" }, { "w", now[0] }, { "h", now[1] }, { "scale", now[2] }, { "size", size }, { "zoom", now[2] != screen[2] } });
        screen = now;
        chosenTimes = 0;
    }

    void SetScale()
    {
        var packet = wantedScale == 0 ? null : ReadScale();
        if (packet == null) return;
        int least = BitConverter.ToInt32(packet, 20), current = BitConverter.ToInt32(packet, 24), most = BitConverter.ToInt32(packet, 28);
        int target = Math.Max(least, Math.Min(most, Array.IndexOf(Scales, wantedScale) + least));   // отсчёт от рекомендованного
        if (Array.IndexOf(Scales, wantedScale) < 0 || target == current) return;
        var change = new byte[24];
        Array.Copy(packet, change, 20);
        BitConverter.GetBytes(-4).CopyTo(change, 0);
        BitConverter.GetBytes(24).CopyTo(change, 4);
        BitConverter.GetBytes(target).CopyTo(change, 20);
        Native.DisplayConfigSetDeviceInfo(change);
    }

    void Resize()
    {
        int width = wantedWidth, height = wantedHeight;
        var current = new Native.DevMode();
        current.Size = (short)Marshal.SizeOf(typeof(Native.DevMode));
        if (!Native.EnumDisplaySettings(null, -1, ref current)) return;
        if (current.Width == width && current.Height == height) { resizeTries = 0; SetScale(); return; }
        bool last = ++resizeTries > 10;
        if (last) resizeTries = 0;
        var best = new Native.DevMode();
        double bestShare = 0;
        var mode = new Native.DevMode();
        mode.Size = current.Size;
        for (int i = 0; Native.EnumDisplaySettings(null, i, ref mode); i++)
        {
            if (mode.Width == width && mode.Height == height) { best = mode; bestShare = 2; break; }
            if (!last || mode.Width > width || mode.Height > height) continue;
            // Доля экрана без чёрных полос, немного с учётом чёткости.
            double a = (double)mode.Width / mode.Height, b = (double)width / height;
            double score = Math.Min(a / b, b / a) + 0.2 * mode.Width / width;
            if (score > bestShare) { best = mode; bestShare = score; }
        }
        if (bestShare == 0 || (best.Width == current.Width && best.Height == current.Height)) return;
        if (Native.ChangeDisplaySettings(ref best, 0) == 0) { resizeTries = 0; SetScale(); }
    }

    // В Coherence панель задач Windows прячется сама, чтобы развёрнутые окна занимали весь экран.
    void SetTaskbar(bool on)
    {
        var data = new Native.AppBar();
        data.Size = Marshal.SizeOf(typeof(Native.AppBar));
        if (on && !showTaskbar)
        {
            if (savedTaskbar == new IntPtr(-1))
            {
                savedTaskbar = Native.SHAppBarMessage(4, ref data);
                // Windows могут выключить прямо в Coherence: вернём панель при следующем запуске.
                using (var key = Registry.CurrentUser.CreateSubKey("Software\\Okno")) key.SetValue("Taskbar", savedTaskbar.ToInt32());
            }
            data.Param = new IntPtr(1);
            Native.SHAppBarMessage(10, ref data);
        }
        else if (savedTaskbar != new IntPtr(-1))
        {
            for (int edge = 0; edge < 4; edge++) ReleaseBar(edge);
            data.Param = savedTaskbar;
            Native.SHAppBarMessage(10, ref data);
            savedTaskbar = new IntPtr(-1);
            using (var key = Registry.CurrentUser.CreateSubKey("Software\\Okno")) key.DeleteValue("Taskbar", false);
        }
    }

    // Подключает папки Mac: \\Mac\Home и диск Z:, если буква свободна.
    void ConnectShares(Dictionary<string, object> m)
    {
        string host = (string)m["host"], user = host + "\\" + (string)m["user"], password = (string)m["password"];
        string server = "\\\\" + host, root = server + "\\" + (string)m["root"];
        byte[] blob = Encoding.Unicode.GetBytes(password);
        IntPtr memory = Marshal.AllocHGlobal(blob.Length);
        try
        {
            Marshal.Copy(blob, 0, memory, blob.Length);
            // Persist = 2: иначе установщик, запущенный из папки Mac с правами администратора, просит сетевой пароль —
            // у него отдельный сеанс. Windows хранит запись зашифрованной, а сам пароль меняется при каждом включении машины.
            var credential = new Native.Credential { Type = 2, TargetName = host, UserName = user, Blob = memory, BlobSize = blob.Length, Persist = 2 };
            Native.CredWrite(ref credential, 0);
        }
        finally { Marshal.FreeHGlobal(memory); }
        int error = 0;
        for (int i = 0; i < 6 && share == m; i++)
        {
            string letter = null;
            foreach (var drive in DriveInfo.GetDrives()) if (drive.Name[0] == 'Z') letter = drive.DriveType == DriveType.Network ? "ours" : "busy";
            if (letter != "busy") Native.WNetCancelConnection2("Z:", 0, true);
            Native.WNetCancelConnection2(root, 0, true);
            Native.WNetCancelConnection2(server + "\\IPC$", 0, true);
            var resource = new Native.NetResource { Type = 1, RemoteName = root, LocalName = letter == "busy" ? null : "Z:" };
            error = Native.WNetAddConnection2(ref resource, password, user, 4);
            if (error == 0) break;
            Thread.Sleep(3000);
        }
        if (error == 0 && share == m) exchange = server + "\\" + (string)m["exchange"];
        if (share == m) Send(new Dictionary<string, object> { { "t", "shares" }, { "error", error },
            { "text", error == 0 ? "" : new System.ComponentModel.Win32Exception(error).Message } });
    }

    // Раз в n долей, даже если таймер шёл реже.
    bool Due(int n) { return ticks / n != ticksBefore / n; }
    void Hurry() { busyUntil = ticks + 1000 / Step; if (timer.Interval != Step) timer.Interval = Step; }
    void Pace()
    {
        var input = new Native.LastInput { Size = 8 };
        bool typing = Native.GetLastInputInfo(ref input) && unchecked((uint)Environment.TickCount - input.Time) < 1500;
        bool busy = typing || ticks < busyUntil || resizeTries > 0 || clipFromMac != null || clipNext > ticks || (layoutOn && !layoutSettled && layoutTries < 6);
        int interval = busy ? Step : Step * Rest;
        if (timer.Interval != interval) timer.Interval = interval;
    }

    void Tick()
    {
        if (DateTime.UtcNow > nextCheck)
        {
            nextCheck = DateTime.UtcNow.AddSeconds(5);
            if (File.Exists(self) && File.GetLastWriteTimeUtc(self) != started) { Process.Start(self); ExitThread(); return; }
        }
        if (stream == null) return;
        ticksBefore = ticks;
        ticks = (int)(clock.ElapsedMilliseconds / Step);
        Pace();
        if (cursors != null) SendCursor();
        if (!layoutSettled || Due(4)) SyncLayout();
        if (Due(66)) SendStats();
        if (Due(10)) OpenRequested();
        if (Due(15) && resizeTries > 0) Resize();
        // После замены видеодрайвера Windows сбрасывает экран до 1024×768.
        if (Due(100) && resizeTries == 0 && wantedWidth > 1024 && Native.GetSystemMetrics(0) <= 1024) Resize();
        // Проводник сам пересчитывает рабочую область, поэтому периодически проверяем её.
        if (coherence && !showTaskbar && Due(30)) ReserveInsets();
        if (coherence && Due(30)) backdrop.Cover();   // после смены разрешения и «Показать рабочий стол»
        // О переменах окон Windows сообщает сама, в покое только перепроверяем.
        if (coherence && (timer.Interval == Step || Due(16))) SendWindows();
        WatchClipboard();
    }

    // Копирует файлы в папку обмена на Mac и сообщает Okno: clip — в буфер, open — открыть.
    void CopyToMac(List<string> paths, string action)
    {
        string root = exchange;
        if (root == null)
        {
            if (action != "clip") Send(new Dictionary<string, object> { { "t", "note" }, { "text", Lang.T("Документ не открыт: папки Mac ещё не подключены.", "The document wasn’t opened: the Mac folders aren’t connected yet.") } });
            return;
        }
        uint sequence = clipboardSequence;
        new Thread(delegate()
        {
            try
            {
                long total = 0;
                foreach (string path in paths) total += Size(path, CopyLimit - total);
                if (total > CopyLimit)
                {
                    if (action != "clip") Send(new Dictionary<string, object> { { "t", "note" }, { "text", Lang.T("Файлы больше 500 МБ не переданы на Mac. Скопируйте их через диск Z:.", "Files over 500 MB weren’t sent to the Mac. Copy them using drive Z:.") } });
                    return;
                }
                string id = Guid.NewGuid().ToString("N");
                string target = Path.Combine(root, id);
                Directory.CreateDirectory(target);
                bool back = action == "open" && paths.Count == 1 && !paths[0].StartsWith(root + "\\", StringComparison.OrdinalIgnoreCase);
                if (back) Remember(id, paths[0], CopyHashed(paths[0], Path.Combine(target, Path.GetFileName(paths[0]))));
                else foreach (string path in paths) Copy(path, Path.Combine(target, Path.GetFileName(path.TrimEnd('\\'))));
                if (action == "clip" && sequence != Native.GetClipboardSequenceNumber()) return;
                Send(new Dictionary<string, object> { { "t", "files" }, { "id", id }, { "action", action }, { "back", back } });
            }
            catch (Exception e)
            {
                if (action != "clip") Send(new Dictionary<string, object> { { "t", "note" }, { "text", Lang.T("Документ не передан на Mac: ", "The document wasn’t sent to the Mac: ") + e.Message } });
            }
        }) { IsBackground = true }.Start();
    }

    static long Size(string path, long limit)
    {
        if (File.Exists(path)) return new FileInfo(path).Length;
        long total = 0;
        foreach (string file in Directory.EnumerateFiles(path, "*", SearchOption.AllDirectories))
        {
            total += new FileInfo(file).Length;
            if (total > limit) break;
        }
        return total;
    }

    static void Copy(string from, string to)
    {
        if (File.Exists(from)) { File.Copy(from, to); return; }
        Directory.CreateDirectory(to);
        foreach (string item in Directory.EnumerateFileSystemEntries(from)) Copy(item, Path.Combine(to, Path.GetFileName(item)));
    }

    void OpenRequested()
    {
        if (exchange == null || !Directory.Exists(OpenQueue)) return;
        foreach (string request in Directory.GetFiles(OpenQueue, "*.txt"))
        {
            string path = File.ReadAllText(request);
            File.Delete(request);
            if (path.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || path.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                Send(new Dictionary<string, object> { { "t", "link" }, { "url", path } });
            else if (File.Exists(path)) CopyToMac(new List<string> { path }, "open");
        }
    }

    // Документы, для которых в Windows нет программы, открываются на Mac.
    // Связи, оставшиеся от Parallels Tools, без него не работают: направляем их сюда же.
    void RegisterMacFiles()
    {
        string command = "\"" + self + "\" /open \"%1\"";
        using (var classes = Registry.CurrentUser.CreateSubKey("Software\\Classes"))
        {
            foreach (string name in classes.GetSubKeyNames())
            {
                if (!name.StartsWith("PrlsF")) continue;
                using (var key = classes.OpenSubKey(name + "\\shell\\open\\command", true))
                {
                    if (key == null || Convert.ToString(key.GetValue("")) == command) continue;
                    key.SetValue("", command);
                    key.DeleteValue("DelegateExecute", false);
                }
            }
            using (var key = classes.CreateSubKey("Okno.MacFile")) key.SetValue("", Lang.T("Документ (откроется на Mac)", "Document (opens on Mac)"));
            using (var key = classes.CreateSubKey("Okno.MacFile\\shell\\open\\command")) key.SetValue("", command);
            using (var key = classes.CreateSubKey(MacLink)) { key.SetValue("", Lang.T("Ссылка (откроется на Mac)", "Link (opens on Mac)")); key.SetValue("URL Protocol", ""); }
            using (var key = classes.CreateSubKey(MacLink + "\\shell\\open\\command")) key.SetValue("", command);
        }
    }

    // Coherence: фон вместо обоев, без анимации сворачивания, о переменах окон узнаём сразу.
    void Seamless()
    {
        if (coherence == (hooks.Count > 0)) return;
        if (coherence)
        {
            if (backdrop == null) backdrop = new Backdrop();
            backdrop.Cover();
            onWindowEvent = delegate(IntPtr hook, uint what, IntPtr window, int target, int child, uint thread, uint time)
            {
                if (target != 0 || windowsChanged) return;
                windowsChanged = true;
                ui.BeginInvoke((Action)delegate { windowsChanged = false; Hurry(); if (coherence) SendWindows(); });
            };
            // Активное окно, сворачивание, появление и порядок окон, положение и заголовок.
            foreach (var range in new[] { new uint[] { 3, 3 }, new uint[] { 0x16, 0x17 }, new uint[] { 0x8001, 0x8004 }, new uint[] { 0x800B, 0x800C }, new uint[] { 0x8017, 0x8018 } })
                hooks.Add(Native.SetWinEventHook(range[0], range[1], IntPtr.Zero, onWindowEvent, 0, 0, 0));
            savedAnimation = Animation(0);
        }
        else
        {
            foreach (var hook in hooks) Native.UnhookWinEvent(hook);
            hooks.Clear();
            if (backdrop != null) backdrop.Hide();
            if (savedAnimation > 0) Animation(savedAnimation);
            savedAnimation = -1;
        }
    }

    // Только до выхода из Windows: в настройки человека не записывается.
    static int Animation(int value)
    {
        IntPtr memory = Marshal.AllocHGlobal(8);
        try
        {
            Marshal.WriteInt32(memory, 8);
            if (!Native.SystemParametersInfo(0x48, 8, memory, 0)) return -1;
            int old = Marshal.ReadInt32(memory, 4);
            Marshal.WriteInt32(memory, 4, value);
            Native.SystemParametersInfo(0x49, 8, memory, 0);
            return old;
        }
        finally { Marshal.FreeHGlobal(memory); }
    }

    static void Activate(IntPtr window)
    {
        if (!Native.IsWindow(window)) return;
        if (Native.IsIconic(window)) Native.ShowWindowAsync(window, 9);
        if (Native.GetForegroundWindow() == window) return;
        // Менять активное окно Windows разрешает лишь тому, от кого пришёл последний ввод.
        Native.mouse_event(0, 0, 0, 0, IntPtr.Zero);
        Native.SetForegroundWindow(window);
    }

    // «Пуск» и поиск лежат в особом слое, EnumWindows их не видит. Окно «Пуска» размером со весь экран,
    // а видимую панель в нём показывает только UI Automation; спрашиваем её в стороне, чтобы не задерживать остальные окна.
    readonly Dictionary<int, string> hosts = new Dictionary<int, string>();
    Native.Rect panel;
    int panelWidth;
    IntPtr measured;
    void AddStart(List<object[]> list, ref IntPtr front)
    {
        IntPtr start = IntPtr.Zero, search = IntPtr.Zero, window = IntPtr.Zero;
        while ((window = Native.FindWindowEx(IntPtr.Zero, window, "Windows.UI.Core.CoreWindow", null)) != IntPtr.Zero)
        {
            int cloaked, process;
            if (!Native.IsWindowVisible(window) || Native.DwmGetWindowAttribute(window, 14, out cloaked, 4) != 0 || cloaked != 0) continue;
            Native.GetWindowThreadProcessId(window, out process);
            string host;
            if (!hosts.TryGetValue(process, out host))
            {
                try { host = Process.GetProcessById(process).ProcessName; } catch (ArgumentException) { continue; }
                hosts[process] = host;
            }
            if (host == "StartMenuExperienceHost") start = window;
            if (host == "SearchHost") search = window;
        }
        if (start == IntPtr.Zero) measured = IntPtr.Zero;
        Native.Rect r;
        if (start != IntPtr.Zero)
        {
            Native.GetWindowRect(start, out r);
            if (measured != start) { measured = start; var target = start; new Thread(delegate() { Measure(target); }) { IsBackground = true }.Start(); }
            if (panel.R > panel.L && panelWidth == Native.GetSystemMetrics(0)) AddPanel(list, start, panel, Lang.T("Пуск", "Start"));
            // Клавиатуру в открытом «Пуске» держит окно поиска под ним.
            if (front == search) front = start;
        }
        else if (search != IntPtr.Zero)
        {
            Native.GetWindowRect(search, out r);
            if (Trim(search, ref r)) AddPanel(list, search, r, Lang.T("Поиск", "Search"));
        }
    }
    static void AddPanel(List<object[]> list, IntPtr window, Native.Rect r, string title)
    {
        int w = r.R - r.L, h = r.B - r.T;
        if (w > 1 && h > 1) list.Add(new object[] { window.ToInt64(), 1, r.L, r.T, w, h, r.L, r.T, w, h, title });
    }
    void Measure(IntPtr start)
    {
        try
        {
            // Меню выезжает снизу: ждём, пока края не перестанут двигаться.
            var last = new Native.Rect();
            for (int i = 0; i < 12; i++, Thread.Sleep(60))
            {
                double left = double.MaxValue, top = double.MaxValue, right = 0;
                var parts = System.Windows.Automation.AutomationElement.FromHandle(start).FindAll(System.Windows.Automation.TreeScope.Children, System.Windows.Automation.Condition.TrueCondition);
                foreach (System.Windows.Automation.AutomationElement part in parts)
                {
                    var r = part.Current.BoundingRectangle;
                    if (r.IsEmpty || r.Width < 1) continue;
                    left = Math.Min(left, r.Left); top = Math.Min(top, r.Top); right = Math.Max(right, r.Right);
                }
                if (right <= left) continue;
                Native.Rect whole;
                Native.GetWindowRect(start, out whole);
                var now = new Native.Rect { L = (int)left, T = (int)top - 4 * Native.GetDpiForWindow(start) / 192, R = (int)right, B = whole.B - 12 * Native.GetDpiForWindow(start) / 96 };   // под панелью зазор до панели задач
                bool same = now.L == last.L && now.T == last.T && now.R == last.R;
                last = now;
                if (!same) continue;
                ui.BeginInvoke((Action)delegate { panel = now; panelWidth = Native.GetSystemMetrics(0); if (coherence) SendWindows(); });
                return;
            }
        }
        catch (Exception e) { Debug.WriteLine(e); }
    }

    // У меню новых программ вокруг прозрачное поле под тень. Windows рисует такое окно отдельно на чёрном, и поле видно.
    class Edges { public int W, H, Left, Top, Right, Bottom, Same, Seen; }
    readonly Dictionary<IntPtr, Edges> edges = new Dictionary<IntPtr, Edges>();
    int pass;
    bool Trim(IntPtr window, ref Native.Rect r)
    {
        int w = r.R - r.L, h = r.B - r.T;
        if (w <= 1 || h <= 1 || (long)w * h > 12000000) return w > 1 && h > 1;
        Edges e;
        if (!edges.TryGetValue(window, out e) || e.W != w || e.H != h) edges[window] = e = new Edges { W = w, H = h };
        e.Seen = pass;
        // Меню раскрывается постепенно: меряем, пока края не постоят на месте.
        if (e.Same < 3)
        {
            int left = e.Left, top = e.Top, right = e.Right, bottom = e.Bottom;
            FindEdges(window, e);
            e.Same = left == e.Left && top == e.Top && right == e.Right && bottom == e.Bottom && e.Right > 0 ? e.Same + 1 : 0;
        }
        if (e.Right <= e.Left) return false;   // ещё ничего не нарисовано
        r = new Native.Rect { L = r.L + e.Left, T = r.T + e.Top, R = r.L + e.Right, B = r.T + e.Bottom };
        return true;
    }
    static void FindEdges(IntPtr window, Edges e)
    {
        var info = new byte[40];
        BitConverter.GetBytes(40).CopyTo(info, 0);
        BitConverter.GetBytes(e.W).CopyTo(info, 4);
        BitConverter.GetBytes(-e.H).CopyTo(info, 8);
        info[12] = 1; info[14] = 32;
        IntPtr bits, dc = Native.CreateCompatibleDC(IntPtr.Zero), bitmap = Native.CreateDIBSection(dc, info, 0, out bits, IntPtr.Zero, 0);
        if (bitmap == IntPtr.Zero) { Native.DeleteDC(dc); return; }
        IntPtr old = Native.SelectObject(dc, bitmap);
        var p = new byte[e.W * e.H * 4];
        try { Native.PrintWindow(window, dc, 2); Marshal.Copy(bits, p, 0, p.Length); }
        finally { Native.SelectObject(dc, old); Native.DeleteObject(bitmap); Native.DeleteDC(dc); }
        Func<int, int, bool> ink = delegate(int x, int y) { int i = (y * e.W + x) * 4; return p[i] > 16 || p[i + 1] > 16 || p[i + 2] > 16; };
        Func<int, bool> row = delegate(int y) { for (int x = 0; x < e.W; x++) if (ink(x, y)) return true; return false; };
        int top = 0, bottom = e.H, left = 0, right = e.W;
        while (top < bottom && !row(top)) top++;
        while (bottom > top && !row(bottom - 1)) bottom--;
        Func<int, bool> column = delegate(int x) { for (int y = top; y < bottom; y++) if (ink(x, y)) return true; return false; };
        while (left < right && !column(left)) left++;
        while (right > left && !column(right - 1)) right--;
        e.Left = left; e.Top = top; e.Right = right; e.Bottom = bottom;
    }

    // Окна сверху вниз: номер, вид, видимая часть, она же с невидимой рамкой для растягивания, заголовок.
    void SendWindows()
    {
        var list = new List<object[]>();
        var grips = new Dictionary<long, List<Native.Rect>>();
        IntPtr front = Native.GetForegroundWindow();
        pass++;
        AddStart(list, ref front);
        int process;
        IntPtr bar = Native.FindWindowEx(IntPtr.Zero, IntPtr.Zero, "Shell_TrayWnd", null);
        int barThread = Native.GetWindowThreadProcessId(bar, out process);
        Native.EnumWindows(delegate(IntPtr window, IntPtr unused)
        {
            if (!Native.IsWindowVisible(window) || window == catcher.Handle || (backdrop != null && window == backdrop.Handle)) return true;
            int style = Native.GetWindowLong(window, -16), ex = Native.GetWindowLong(window, -20);
            if ((ex & 0x20) != 0) return true; // прозрачные для мыши оверлеи
            int cloaked;
            if (Native.DwmGetWindowAttribute(window, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
            var name = new StringBuilder(64);
            Native.GetClassName(window, name, 64);
            string type = name.ToString();
            if (type == "Progman" || type == "WorkerW") return true;
            if (!showTaskbar && (type == "Shell_TrayWnd" || type == "Shell_SecondaryTrayWnd")) return true;
            bool caption = (style & 0xC00000) == 0xC00000, tool = (ex & 0x08000080) != 0, owned = Native.GetWindow(window, 4) != IntPtr.Zero;
            // Меню, подсказки, списки: отдельной программой Mac они быть не должны.
            bool popup = type == "#32768" || ((ex & 0x40000) == 0 && (tool || (owned && !caption)));
            // Подсказки спрятанной панели задач.
            if (popup && !showTaskbar && (Native.GetWindow(window, 4) == bar || Native.GetWindowThreadProcessId(window, out process) == barThread)) return true;
            bool iconic = Native.IsIconic(window);
            var title = new StringBuilder(256);
            Native.GetWindowText(window, title, 256);
            if (iconic && (popup || title.Length == 0)) return true;
            Native.Rect r, o;
            Native.GetWindowRect(window, out o);
            if (Native.DwmGetWindowAttribute(window, 9, out r, 16) != 0) r = o;
            int w = r.R - r.L, h = r.B - r.T;
            if (w <= 1 || h <= 1) return true;
            // Тени и подсветку краёв такие программы, как 1С, рисуют узкими полупрозрачными окнами. На Mac тень своя,
            // но за эти полоски окно растягивают: запоминаем их как его края.
            if (!iconic && (ex & 0x80000) != 0 && !caption && title.Length == 0 && Math.Min(w, h) <= Native.GetDpiForWindow(window) / 4)
            {
                long owner = Native.GetWindow(window, 4).ToInt64();
                if (owner != 0)
                {
                    List<Native.Rect> strips;
                    if (!grips.TryGetValue(owner, out strips)) grips[owner] = strips = new List<Native.Rect>();
                    strips.Add(r);
                }
                return true;
            }
            // Рамка вокруг окна не видна, но за неё его растягивают.
            bool zoomed = Native.IsZoomed(window);
            if (zones.Count > 1 && !iconic && !popup) KeepInZone(window, zoomed, r, o);
            if (popup && (ex & 0x200000) != 0)
            {
                if (!Trim(window, ref r)) return true;
                w = r.R - r.L; h = r.B - r.T;
            }
            if (zoomed || (style & 0x40000) == 0) o = r;
            list.Add(new object[] { window.ToInt64(), (popup ? 1 : 0) | (iconic ? 2 : 0) | (zoomed ? 4 : 0),
                r.L, r.T, w, h, Math.Min(o.L, r.L), Math.Min(o.T, r.T), Math.Max(o.R, r.R) - Math.Min(o.L, r.L), Math.Max(o.B, r.B) - Math.Min(o.T, r.T), title.ToString() });
            return true;
        }, IntPtr.Zero);
        foreach (var item in list)
        {
            List<Native.Rect> strips;
            if (((int)item[1] & 6) != 0 || !grips.TryGetValue((long)item[0], out strips)) continue;
            int left = (int)item[6], top = (int)item[7], right = left + (int)item[8], bottom = top + (int)item[9];
            int x = left, y = top, x2 = right, y2 = bottom;
            foreach (var s in strips)
            {
                // Только полоски, прилегающие к самому окну.
                if (s.R < left || s.L > right || s.B < top || s.T > bottom) continue;
                x = Math.Min(x, s.L); y = Math.Min(y, s.T); x2 = Math.Max(x2, s.R); y2 = Math.Max(y2, s.B);
            }
            item[6] = x; item[7] = y; item[8] = x2 - x; item[9] = y2 - y;
        }
        foreach (var gone in edges.Where(e => e.Value.Seen != pass).Select(e => e.Key).ToList()) edges.Remove(gone);
        var message = new Dictionary<string, object> {
            { "t", "windows" }, { "w", Native.GetSystemMetrics(0) }, { "h", Native.GetSystemMetrics(1) },
            { "front", front.ToInt64() }, { "list", list } };
        string text = Json.Write(message);
        SendPrograms(list);
        if (text == lastWindows) return;
        lastWindows = text;
        Send(message);
    }

    void SendApps()
    {
        var apps = new SortedDictionary<string, string>(StringComparer.CurrentCultureIgnoreCase);
        foreach (var root in new[] { Environment.SpecialFolder.CommonPrograms, Environment.SpecialFolder.Programs })
        {
            try
            {
                foreach (string path in Directory.GetFiles(Environment.GetFolderPath(root), "*.lnk", SearchOption.AllDirectories))
                    apps[Path.GetFileNameWithoutExtension(path)] = path;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        var list = new List<string[]>();
        foreach (var app in apps) list.Add(new[] { app.Key, app.Value });
        Send(new Dictionary<string, object> { { "t", "apps" }, { "list", list } });
        var icons = new Thread(delegate() { foreach (var app in list) SendIcon(app[1]); }) { IsBackground = true, Priority = ThreadPriority.BelowNormal };
        icons.SetApartmentState(ApartmentState.STA);
        icons.Start();
    }
    /// Значок без стрелки ярлыка. 96 точек хватает и экрану Retina.
    void SendIcon(string path)
    {
        const int side = 96;
        try
        {
            var bits = IconBits(path, side);
            if (bits == null) return;
            using (var bitmap = new System.Drawing.Bitmap(side, side, PixelFormat.Format32bppPArgb))
            using (var memory = new MemoryStream())
            {
                var data = bitmap.LockBits(new System.Drawing.Rectangle(0, 0, side, side), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
                Marshal.Copy(bits, 0, data.Scan0, bits.Length);
                bitmap.UnlockBits(data);
                bitmap.Save(memory, ImageFormat.Png);
                Send(new Dictionary<string, object> { { "t", "icon" }, { "path", path }, { "png", Convert.ToBase64String(memory.ToArray()) } });
            }
        }
        catch (Exception e) { Debug.WriteLine(e); }
    }
}

// Буфер обмена: программы держат его открытым доли секунды, поэтому и чтение, и запись повторяются.
partial class Agent
{
    const int ClipboardTries = 15, RichLimit = 4 << 20;
    readonly uint htmlFormat = Native.RegisterClipboardFormat("HTML Format"), rtfFormat = Native.RegisterClipboardFormat("Rich Text Format");
    Dictionary<string, object> clipFromMac;   // ещё не записано в буфер Windows
    uint clipFromMacAfter, clipTried;
    int clipFails, clipNext;
    string lastClip;
    DateTime lastClipTime;

    void ClipState(bool ok) { Send(new Dictionary<string, object> { { "t", "clipstate" }, { "ok", ok } }); }

    void WatchClipboard()
    {
        if (clipFromMac != null)
        {
            if (Due(5)) TakeClipboard();
            return;
        }
        uint sequence = Native.GetClipboardSequenceNumber();
        if (sequence == clipboardSequence) return;
        if (!clipboardOn) { clipboardSequence = sequence; return; }
        if (sequence != clipTried) { clipTried = sequence; clipFails = 0; clipNext = 0; }
        if (ticks < clipNext) return;
        bool read = false;
        try { read = ReadClipboard(sequence); } catch (ExternalException) { }
        if (read) { clipboardSequence = sequence; if (clipFails > 0) ClipState(true); }
        else if (++clipFails >= ClipboardTries) { clipboardSequence = sequence; ClipState(false); }
        else clipNext = ticks + 5;
    }

    // false — буфер занят другой программой, надо повторить.
    bool ReadClipboard(uint sequence)
    {
        var data = Clipboard.GetDataObject();
        if (data == null) return false;
        // Так менеджеры паролей помечают секреты.
        if (data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing")) return true;
        if (data.GetDataPresent(DataFormats.FileDrop))
        {
            var paths = data.GetData(DataFormats.FileDrop) as string[];
            if (paths == null) return false;
            clipboardSequence = sequence;
            CopyToMac(new List<string>(paths), "clip");
        }
        else if (data.GetDataPresent(DataFormats.UnicodeText))
        {
            string text = data.GetData(DataFormats.UnicodeText) as string;
            if (text == null) return false;
            if (text.Length > 4000000) return true;
            var message = new Dictionary<string, object> { { "t", "clip" }, { "text", text } };
            string html = RawClipboard(htmlFormat), rtf = RawClipboard(rtfFormat);
            if (html != null) message["html"] = html;
            if (rtf != null) message["rtf"] = rtf;
            // Программа может отдавать форматы по одному, и номер буфера меняется от самого чтения.
            string mark = text + "\0" + html + "\0" + rtf;
            if (mark == lastClip && DateTime.UtcNow - lastClipTime < TimeSpan.FromSeconds(1)) return true;
            lastClip = mark.Length < 1 << 20 ? mark : null;
            lastClipTime = DateTime.UtcNow;
            Send(message);
        }
        else if (data.GetDataPresent(DataFormats.Bitmap))
        {
            using (var image = data.GetData(DataFormats.Bitmap) as System.Drawing.Image)
            using (var memory = new MemoryStream())
            {
                if (image == null) return false;
                image.Save(memory, ImageFormat.Png);
                if (memory.Length <= 20 << 20) Send(new Dictionary<string, object> { { "t", "clip" }, { "png", Convert.ToBase64String(memory.ToArray()) } });
            }
        }
        return true;
    }

    // Байты как есть: смещения в «HTML Format» считаются в байтах.
    string RawClipboard(uint format)
    {
        if (!Native.IsClipboardFormatAvailable(format)) return null;
        if (!Native.OpenClipboard(ui.Handle)) throw new ExternalException();
        try
        {
            IntPtr memory = Native.GetClipboardData(format);
            if (memory == IntPtr.Zero) return null;
            long size = (long)Native.GlobalSize(memory);
            if (size == 0 || size > RichLimit) return null;
            IntPtr pointer = Native.GlobalLock(memory);
            if (pointer == IntPtr.Zero) return null;
            try { var bytes = new byte[size]; Marshal.Copy(pointer, bytes, 0, bytes.Length); return Convert.ToBase64String(bytes); }
            finally { Native.GlobalUnlock(memory); }
        }
        finally { Native.CloseClipboard(); }
    }

    void TakeClipboard()
    {
        // Пока буфер был занят, в Windows скопировали что-то новое: оно важнее.
        if (Native.GetClipboardSequenceNumber() != clipFromMacAfter) { clipFromMac = null; return; }
        try
        {
            SetClipboard(clipFromMac);
            clipFromMac = null;
            clipboardSequence = Native.GetClipboardSequenceNumber();
            ClipState(true);
        }
        catch (ExternalException)
        {
            clipFromMacAfter = Native.GetClipboardSequenceNumber();
            if (++clipFails < ClipboardTries) return;
            clipFromMac = null;
            clipboardSequence = clipFromMacAfter;
            ClipState(false);
        }
        catch (Exception) { clipFromMac = null; throw; }   // испорченные данные повторять незачем
    }

    void SetClipboard(Dictionary<string, object> m)
    {
        if (m.ContainsKey("text"))
        {
            string text = (string)m["text"];
            if (text.Length == 0) return;
            var data = new DataObject();
            data.SetData(DataFormats.UnicodeText, text);
            if (m.ContainsKey("html")) data.SetData(DataFormats.Html, new MemoryStream(Convert.FromBase64String((string)m["html"])));
            if (m.ContainsKey("rtf")) data.SetData(DataFormats.Rtf, new MemoryStream(Convert.FromBase64String((string)m["rtf"])));
            Clipboard.SetDataObject(data, true, 2, 50);
        }
        else if (m.ContainsKey("png"))
        {
            using (var memory = new MemoryStream(Convert.FromBase64String((string)m["png"])))
            using (var image = System.Drawing.Image.FromStream(memory)) Clipboard.SetImage(image);
        }
        else if (m.ContainsKey("files"))
        {
            var list = new StringCollection();
            foreach (object path in (System.Collections.IEnumerable)m["files"]) list.Add((string)path);
            if (list.Count > 0) Clipboard.SetFileDropList(list);
        }
    }
}

// Документы, открытые на Mac: сохранённое там возвращается в исходный файл.
partial class Agent
{
    public class Opened { public string Id, Path, Hash; }
    static readonly string OpenedList = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Okno", "opened.json");
    readonly object openedLock = new object();
    List<Opened> opened;

    // Список переживает перезагрузку Windows: документ на Mac может быть ещё открыт. Вызывать под openedLock.
    List<Opened> OpenedDocuments()
    {
        if (opened != null) return opened;
        try
        {
            opened = ((List<object>)Json.Value(File.ReadAllText(OpenedList))).Cast<Dictionary<string, object>>()
                .Select(o => new Opened { Id = (string)o["Id"], Path = (string)o["Path"], Hash = (string)o["Hash"] }).ToList();
        }
        catch (Exception) { }
        return opened ?? (opened = new List<Opened>());
    }
    void SaveOpened()
    {
        try { Directory.CreateDirectory(Path.GetDirectoryName(OpenedList)); File.WriteAllText(OpenedList, Json.Write(opened.Select(o => new Dictionary<string, object> { { "Id", o.Id }, { "Path", o.Path }, { "Hash", o.Hash } }))); } catch (IOException) { }
    }
    void Remember(string id, string path, string hash)
    {
        lock (openedLock)
        {
            var list = OpenedDocuments();
            if (list.Count >= 200) list.RemoveAt(0);
            list.Add(new Opened { Id = id, Path = path, Hash = hash });
            SaveOpened();
        }
    }

    static string Hex(byte[] bytes) { return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant(); }
    static FileStream Read(string path) { return new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); }
    static string Hash(string path) { using (var file = Read(path)) using (var sha = System.Security.Cryptography.SHA256.Create()) return Hex(sha.ComputeHash(file)); }
    // Копия и отпечаток ровно тех байтов, что скопированы.
    static string CopyHashed(string from, string to)
    {
        using (var input = Read(from))
        using (var output = new FileStream(to, FileMode.CreateNew))
        using (var sha = System.Security.Cryptography.SHA256.Create())
        {
            var buffer = new byte[1 << 20];
            int n;
            while ((n = input.Read(buffer, 0, buffer.Length)) > 0) { output.Write(buffer, 0, n); sha.TransformBlock(buffer, 0, n, null, 0); }
            sha.TransformFinalBlock(buffer, 0, 0);
            output.Flush(true);
            return Hex(sha.Hash);
        }
    }

    // Путь берётся только из своего списка: Mac присылает номер документа и папку обмена.
    void ReturnDocument(Dictionary<string, object> m)
    {
        string id = (string)m["id"], drop = (string)m["drop"], sum = (string)m["sum"], root = exchange;
        string state = "saved", reason = "", text = "";
        lock (openedLock)
        {
            try
            {
                var document = OpenedDocuments().Find(delegate(Opened o) { return o.Id == id; });
                if (document == null) throw new IOException(Lang.T("Windows не помнит этот документ", "Windows doesn’t remember this document"));
                Guid checkedDrop;
                if (root == null || !Guid.TryParseExact(drop, "N", out checkedDrop)) throw new IOException(Lang.T("папки Mac не подключены", "the Mac folders aren’t connected"));
                string data = Path.Combine(root, drop, "data");
                if (new FileInfo(data).Length > CopyLimit) throw new IOException(Lang.T("файл больше 500 МБ", "the file is over 500 MB"));
                reason = Replace(document.Path, document.Hash, data, sum);
                if (reason != "")
                {
                    // Дальнейшие сохранения идут в эту же копию.
                    document.Path = text = SaveBeside(document.Path, data, sum, reason);
                    state = "copy";
                }
                document.Hash = sum;
                SaveOpened();
            }
            catch (Exception e) { state = "error"; text = e.Message; }
        }
        Send(new Dictionary<string, object> { { "t", "docsaved" }, { "id", id }, { "drop", drop }, { "state", state }, { "reason", reason }, { "text", text } });
    }

    // Пустая строка — заменён. Иначе исходный файл не тронут, а строка говорит почему.
    static string Replace(string path, string hash, string data, string sum)
    {
        for (int attempt = 0; ; attempt++)
        {
            if (!File.Exists(path)) return "missing";
            string mark = Path.Combine(Path.GetDirectoryName(path), "~okno-" + Guid.NewGuid().ToString("N")), temp = mark + ".tmp", old = mark + ".old";
            try
            {
                if ((File.GetAttributes(path) & FileAttributes.ReadOnly) != 0) return "readonly";
                string now = Hash(path);
                if (now == sum) return "";
                if (now != hash) return "changed";
                if (CopyHashed(data, temp) != sum) throw new InvalidDataException(Lang.T("файл передан с ошибкой", "the file was damaged in transfer"));
                File.Replace(temp, path, old, true);
                // Кто-то успел записать между проверкой и заменой: возвращаем его версию.
                if (Hash(old) != hash) { File.Replace(old, path, null, true); return "changed"; }
                File.Delete(old);
                return "";
            }
            catch (UnauthorizedAccessException) { return "readonly"; }
            catch (IOException) { if (attempt >= 10) return "busy"; }
            finally
            {
                // Замена могла оборваться на полпути: исходный файл тогда лежит под вторым именем.
                try { if (File.Exists(old) && !File.Exists(path)) File.Move(old, path); } catch (IOException) { }
                try { if (File.Exists(temp)) File.Delete(temp); } catch (Exception) { }
            }
            Thread.Sleep(300);
        }
    }

    // «Отчёт (с Mac).xlsx» рядом с исходным. Из временных папок — в «Документы»: там его не найти.
    static string SaveBeside(string path, string data, string sum, string reason)
    {
        string documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), beside = Path.GetDirectoryName(path);
        var folders = new List<string>();
        if (reason != "missing" && !(beside + "\\").StartsWith(Path.GetTempPath(), StringComparison.OrdinalIgnoreCase)) folders.Add(beside);
        folders.Add(documents);
        for (int i = 0; ; i++)
        {
            try
            {
                Directory.CreateDirectory(folders[i]);
                string name = Path.Combine(folders[i], Path.GetFileNameWithoutExtension(path) + Lang.T(" (с Mac", " (from Mac"));
                for (int n = 1; ; n++)
                {
                    string target = name + (n == 1 ? "" : " " + n) + ")" + Path.GetExtension(path);
                    if (File.Exists(target)) continue;
                    if (CopyHashed(data, target) == sum) return target;
                    File.Delete(target);
                    throw new IOException(Lang.T("файл передан с ошибкой", "the file was damaged in transfer"));
                }
            }
            catch (Exception) { if (i + 1 >= folders.Count) throw; }
        }
    }
}

// Чем открывать документы и ссылки: выбирают в настройках Okno.
partial class Agent
{
    const string MacFile = "Okno.MacFile", MacLink = "Okno.MacLink", Previous = "Okno.Previous";

    static List<string> Types(Dictionary<string, object> m, string name)
    {
        var list = new List<string>();
        if (m.ContainsKey(name)) foreach (object type in (System.Collections.IEnumerable)m[name]) list.Add((string)type);
        return list;
    }
    static bool IsLink(string type) { return type == "http" || type == "https"; }

    void RegisterHandlers(Dictionary<string, object> m)
    {
        var mac = Types(m, "mac");
        var refused = new List<string>();
        using (var classes = Registry.CurrentUser.CreateSubKey("Software\\Classes"))
        {
            foreach (string type in Types(m, "windows")) if (!IsLink(type)) Release(classes, "." + type);
            foreach (string type in Types(m, "auto"))
            {
                if (IsLink(type)) continue;
                Release(classes, "." + type);
                using (var merged = Registry.ClassesRoot.OpenSubKey("." + type))
                    if (merged != null && !string.IsNullOrEmpty(Convert.ToString(merged.GetValue("")))) continue;
                using (var key = classes.CreateSubKey("." + type)) key.SetValue("", MacFile);
            }
            foreach (string type in mac)
            {
                if (IsLink(type)) continue;
                using (var key = classes.CreateSubKey("." + type))
                {
                    string now = Convert.ToString(key.GetValue(""));
                    if (now == MacFile) continue;
                    if (now != "") key.SetValue(Previous, now);
                    key.SetValue("", MacFile);
                }
            }
        }
        // Если человек уже выбирал программу сам, сменить её Windows разрешает только ему — в «Приложениях по умолчанию».
        Registry.CurrentUser.DeleteSubKeyTree("Software\\Okno\\Capabilities", false);
        using (var about = Registry.CurrentUser.CreateSubKey("Software\\Okno\\Capabilities"))
        {
            about.SetValue("ApplicationName", Lang.T("Открыть на Mac (Okno)", "Open on Mac (Okno)"));
            about.SetValue("ApplicationDescription", Lang.T("Открывает документы и ссылки программами Mac", "Opens documents and links with Mac apps"));
            using (var files = about.CreateSubKey("FileAssociations")) foreach (string type in mac) if (!IsLink(type)) files.SetValue("." + type, MacFile);
            using (var links = about.CreateSubKey("URLAssociations")) foreach (string type in mac) if (IsLink(type)) links.SetValue(type, MacLink);
        }
        using (var key = Registry.CurrentUser.CreateSubKey("Software\\RegisteredApplications"))
            if (mac.Count > 0) key.SetValue("Okno", "Software\\Okno\\Capabilities"); else key.DeleteValue("Okno", false);
        Native.SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero);
        foreach (string type in mac) if (!Ours(type)) refused.Add(type);
        foreach (string type in Types(m, "windows")) if (Ours(type)) refused.Add(type);
        Send(new Dictionary<string, object> { { "t", "handlers" }, { "ask", refused } });
    }

    bool Ours(string type)
    {
        var program = new StringBuilder(1024);
        int length = program.Capacity;
        return Native.AssocQueryString(0, 2, IsLink(type) ? type : "." + type, null, program, ref length) == 0
            && string.Equals(program.ToString(), self, StringComparison.OrdinalIgnoreCase);
    }

    static void Release(RegistryKey classes, string extension)
    {
        using (var key = classes.OpenSubKey(extension, true))
        {
            if (key == null || Convert.ToString(key.GetValue("")) != MacFile) return;
            string before = Convert.ToString(key.GetValue(Previous));
            if (before != "") key.SetValue("", before); else key.DeleteValue("", false);
            key.DeleteValue(Previous, false);
        }
    }
}
