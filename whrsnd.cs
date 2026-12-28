// whrsnd: сидит в трее и показывает, какое приложение издало звук.
// Сборка: build.cmd (компилятор уже есть в Windows). Проверка: whrsnd.exe --test (код выхода 0 = ок).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

class SoundEvent
{
    public DateTime Time = DateTime.Now;
    public uint Pid; // 0 = системный звук
    public string App, Process, Path, ActiveWindow;
    public List<string> Parents = new List<string>();

    // Текст собирается при показе, чтобы история тоже переводилась при смене языка.
    public string Title { get { return Pid == 0 ? Language.Text("system_sound") : App ?? Process ?? Language.Text("process_exited"); } }
    public string Detail
    {
        get
        {
            if (Pid == 0) return Language.Text("active_window") + ": " + (ActiveWindow ?? Language.Text("process_exited"));
            var s = (Process ?? Language.Text("process_exited")) + ", PID " + Pid;
            return Parents.Count == 0 ? s : s + "\n" + Language.Text("started_by") + ": " + string.Join(" \u2190 ", Parents);
        }
    }
}

static class Settings
{
    const string Key = @"HKEY_CURRENT_USER\Software\whrsnd";
    public static string Get(string name, string fallback) { return Registry.GetValue(Key, name, null) as string ?? fallback; }
    public static void Set(string name, string value) { Registry.SetValue(Key, name, value); }
}

// Языковой пакет = lang\<код культуры>.ini рядом с программой, строки "ключ=значение" в UTF-8.
// Отсутствующие и испорченные строки берутся из английского пакета, встроенного в exe при сборке.
class Language
{
    static readonly Dictionary<string, string> English = ReadBuiltIn();
    public static readonly List<Language> All = LoadAll(Path.Combine(Path.GetDirectoryName(typeof(Language).Assembly.Location), "lang"));
    static Language current = Choose();

    public readonly string Code;
    readonly Dictionary<string, string> strings;

    public Language(string code, Dictionary<string, string> strings) { Code = code; this.strings = strings; }

    public string Name { get { return strings.ContainsKey("name") ? strings["name"] : Code; } }
    public string this[string key] { get { string v; return strings.TryGetValue(key, out v) || English.TryGetValue(key, out v) ? v : key; } }
    public IEnumerable<string> Missing { get { return English.Keys.Except(strings.Keys); } }

    public static string Text(string key) { return current[key]; }
    public static bool IsEnglish { get { return current.Code == "en"; } }

    public static bool RightToLeft
    {
        get
        {
            try { return CultureInfo.GetCultureInfo(current.Code).TextInfo.IsRightToLeft; }
            catch (CultureNotFoundException) { return false; }
        }
    }

    // "" = как в системе
    public static string Mode
    {
        get { return Settings.Get("Language", ""); }
        set { Settings.Set("Language", value); current = Choose(); }
    }

    static Language Choose() { return Find(Mode) ?? ForCulture(CultureInfo.CurrentUICulture); }

    static Language Find(string code) { return All.Find(l => l.Code.Equals(code, StringComparison.OrdinalIgnoreCase)); }

    // pt-BR -> pt -> английский
    public static Language ForCulture(CultureInfo c)
    {
        for (; c.Name != ""; c = c.Parent)
        {
            var found = Find(c.Name);
            if (found != null) return found;
        }
        return Find("en");
    }

    public static Dictionary<string, string> Parse(string text)
    {
        var result = new Dictionary<string, string>();
        foreach (var raw in text.Split('\n'))
        {
            var line = raw.Trim();
            int eq = line.IndexOf('=');
            if (line.StartsWith("#") || eq < 1) continue;
            var value = line.Substring(eq + 1).Trim();
            // пусто, битая кодировка или явно не подпись меню
            if (value == "" || value.Contains("\uFFFD") || value.Length > 200) continue;
            result[line.Substring(0, eq).Trim()] = value;
        }
        return result;
    }

    static Dictionary<string, string> ReadBuiltIn()
    {
        using (var r = new StreamReader(typeof(Language).Assembly.GetManifestResourceStream("en.ini"))) return Parse(r.ReadToEnd());
    }

    static List<Language> LoadAll(string dir)
    {
        var all = new List<Language>();
        if (Directory.Exists(dir))
            foreach (var file in Directory.GetFiles(dir, "*.ini"))
                try { all.Add(new Language(Path.GetFileNameWithoutExtension(file), Parse(File.ReadAllText(file)))); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
        if (!all.Any(l => l.Code.Equals("en", StringComparison.OrdinalIgnoreCase))) all.Add(new Language("en", English));
        return all.OrderBy(l => l.Name, StringComparer.InvariantCultureIgnoreCase).ToList();
    }
}

static class Program
{
    const int HistorySize = 10;
    public const string Repo = "https://github.com/varmtlys/whrsnd";
    static readonly List<SoundEvent> History = new List<SoundEvent>();
    static bool paused, restarting;
    static NotifyIcon tray;
    static Popup popup;

    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Contains("--test")) return SelfTest();

        bool first;
        using (new Mutex(true, "whrsnd-single-instance", out first))
        {
            if (!first) return 0;
            SetProcessDPIAware();
            Application.EnableVisualStyles();

            popup = new Popup();
            var menu = new ContextMenuStrip();
            menu.Opening += (s, e) => { e.Cancel = false; Fill(menu); };
            tray = new NotifyIcon { ContextMenuStrip = menu, Icon = TrayIcon(Theme.LightTaskbar), Visible = true };
            UpdateTip();
            SystemEvents.UserPreferenceChanged += (s, e) => // в том числе смена темы Windows
            {
                var old = tray.Icon;
                tray.Icon = TrayIcon(Theme.LightTaskbar);
                if (old != null) old.Dispose();
            };

            var handle = popup.Handle; // создаём окно заранее, чтобы работал BeginInvoke
            Watcher.Start(ev => popup.BeginInvoke((Action)(() =>
            {
                Remember(ev);
                if (!paused) popup.Add(ev);
            })));
            Updater.Start();
            Application.Run();
            tray.Dispose();
        }
        // Только после освобождения мьютекса, иначе новая копия решит, что она вторая.
        if (restarting) Process.Start(typeof(Program).Assembly.Location);
        return 0;
    }

    // Чёрный контур для светлой панели задач, белый для тёмной.
    static Icon TrayIcon(bool lightTaskbar)
    {
        using (var ico = typeof(Program).Assembly.GetManifestResourceStream(lightTaskbar ? "tray-black.ico" : "tray-white.ico"))
            return new Icon(ico, SystemInformation.SmallIconSize);
    }

    static void UpdateTip()
    {
        var tip = "whrsnd: " + Language.Text("tray_tip");
        tray.Text = tip.Length > 63 ? tip.Substring(0, 63) : tip; // предел NotifyIcon
    }

    static void Remember(SoundEvent ev)
    {
        History.Insert(0, ev);
        if (History.Count > HistorySize) History.RemoveAt(HistorySize);
    }

    // Меню собирается заново при каждом открытии, поэтому галочки и тема всегда актуальны.
    static void Fill(ContextMenuStrip menu)
    {
        // Именно Dispose: Clear только убирает пункты, а окна подменю остаются жить до выхода из программы.
        foreach (var old in menu.Items.Cast<ToolStripItem>().ToList()) old.Dispose();
        Theme.Apply(menu);

        menu.Items.Add(new ToolStripMenuItem(Language.Text(History.Count == 0 ? "no_sounds" : "recent_sounds")) { Enabled = false });
        foreach (var ev in History)
        {
            var path = ev.Path;
            var text = ev.Time.ToString("HH:mm:ss") + "   " + ev.Title + "  (" + ev.Detail.Replace("\n", ", ") + ")";
            var item = new ToolStripMenuItem(text.Replace("&", "&&"));
            if (path != null)
            {
                item.ToolTipText = path + "\n" + Language.Text("show_in_folder");
                item.Click += (s, e) => Process.Start("explorer.exe", "/select,\"" + path + "\"");
            }
            menu.Items.Add(item);
        }
        menu.Items.Add(new ToolStripSeparator());

        // Слово Language остаётся в любом языке, чтобы можно было вернуться из незнакомого.
        var languages = new List<string[]> { new[] { "", Language.Text("language_system") } };
        languages.AddRange(Language.All.Select(l => new[] { l.Code, l.Name }));
        menu.Items.Add(Choice(Language.Text("language") + (Language.IsEnglish ? "" : " (Language)"), languages, Language.Mode,
            v => { Language.Mode = v; UpdateTip(); }));
        menu.Items.Add(Choice(Language.Text("theme"), new List<string[]> {
            new[] { "system", Language.Text("theme_system") },
            new[] { "light", Language.Text("theme_light") },
            new[] { "dark", Language.Text("theme_dark") } }, Theme.Mode, v => Theme.Mode = v));
        menu.Items.Add(Choice(Language.Text("popup_corner"),
            new[] { "top_left", "top_right", "bottom_left", "bottom_right" }.Select(c => new[] { c, Language.Text("corner_" + c) }).ToList(),
            Popup.Corner, v => { Popup.Corner = v; popup.Preview(); }));
        menu.Items.Add(new ToolStripMenuItem(Language.Text("autostart"), null, (s, e) => ToggleAutostart()) { Checked = File.Exists(Shortcut) });
        menu.Items.Add(new ToolStripMenuItem(Language.Text("mute_popups"), null, (s, e) => paused = !paused) { Checked = paused });
        menu.Items.Add(Choice(Language.Text("updates"), new List<string[]> {
            new[] { "now", Language.Text("update_now") },
            new[] { "days", Language.Text("update_period") + ": " + Updater.Days } }, null,
            v => { if (v == "now") Updater.Check(true); else Updater.AskDays(); }));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(Choice(Language.Text("about"), new List<string[]> {
            new[] { Repo + "/releases", "whrsnd " + Version() + " (C#)\u200E" },
            new[] { "https://github.com/varmtlys", "Ildar Latypov" },
            new[] { "mailto:varmtlys@gmail.com", "varmtlys@gmail.com" },
            new[] { Repo, "github.com/varmtlys/whrsnd" },
            new[] { Repo + "/blob/HEAD/LICENSE", "MIT License" } }, null, Open));
        menu.Items.Add(Language.Text("restart"), null, (s, e) => Restart());
        menu.Items.Add(Language.Text("exit"), null, (s, e) => Application.Exit());
    }

    public static void Restart() { restarting = true; Application.Exit(); }

    // Записывается при сборке из git-тега (build.cmd).
    public static string Version()
    {
        using (var r = new StreamReader(typeof(Program).Assembly.GetManifestResourceStream("version.txt"))) return r.ReadToEnd().Trim();
    }

    static void Open(string url)
    {
        try { Process.Start(url); }
        catch (System.ComponentModel.Win32Exception ex) { Dialog.Say(url + "\n" + ex.Message); } // например, нет почтовой программы
    }

    // Подменю, где отмечен один вариант. options: { значение, подпись }
    static ToolStripMenuItem Choice(string title, List<string[]> options, string current, Action<string> choose)
    {
        var menu = new ToolStripMenuItem(title);
        Theme.Apply(menu.DropDown);
        foreach (var o in options)
        {
            var value = o[0];
            menu.DropDownItems.Add(new ToolStripMenuItem(o[1].Replace("&", "&&"), null, (s, e) => choose(value)) { Checked = value == current });
        }
        return menu;
    }

    // Автозапуск = ярлык в папке автозагрузки.
    static string Shortcut { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "whrsnd.lnk"); } }

    static void ToggleAutostart()
    {
        try
        {
            if (File.Exists(Shortcut)) { File.Delete(Shortcut); return; }
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            dynamic link = shell.CreateShortcut(Shortcut);
            link.TargetPath = typeof(Program).Assembly.Location;
            link.Save();
            if (!File.Exists(Shortcut)) throw new IOException(Language.Text("autostart_missing") + ": " + Shortcut);
        }
        catch (Exception ex) { Dialog.Say(Language.Text("autostart_error") + ": " + ex.Message); }
    }

    static bool LanguagesOk()
    {
        var broken = new Language("xx", Language.Parse("name=Test\nmusor\n=x\nexit=\ntheme=\uFFFD\nrestart=Again"));
        return broken.Name == "Test" && broken["restart"] == "Again" && broken["exit"] == "Exit" && broken["theme"] == "Theme"
            && Language.ForCulture(new CultureInfo("pt-BR")).Code == "pt"
            && Language.ForCulture(new CultureInfo("zh-CN")).Code == "zh-Hans"
            && Language.ForCulture(new CultureInfo("sv-SE")).Code == "en"
            && Language.All.All(l => !l.Missing.Any());
    }

    // Код выхода: 0 = ок, 1 = не поймали собственный звук, 2 = ошибка в языках, 3 = ошибка в сравнении версий.
    static int SelfTest()
    {
        if (!LanguagesOk()) return 2;
        if (!Updater.VersionsOk()) return 3;
        var caught = new ManualResetEvent(false);
        uint me = (uint)Process.GetCurrentProcess().Id;
        Watcher.Start(ev => { if (ev.Pid == me) caught.Set(); });
        Thread.Sleep(500);
        using (var p = new System.Media.SoundPlayer(Environment.ExpandEnvironmentVariables(@"%WINDIR%\Media\ding.wav")))
            p.PlaySync();
        return caught.WaitOne(2000) ? 0 : 1;
    }
}

// Последняя версия узнаётся по перенаправлению releases/latest -> releases/tag/vX.Y, архив берётся из того же релиза.
static class Updater
{
    static readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 60 * 1000 };
    static bool busy;

    static string Exe { get { return typeof(Program).Assembly.Location; } }

    public static int Days // 0 = не проверять
    {
        get { int d; return int.TryParse(Settings.Get("UpdateDays", ""), out d) && d >= 0 && d <= 365 ? d : 7; }
        set { Settings.Set("UpdateDays", value.ToString()); }
    }

    static int Today { get { return (int)(DateTime.UtcNow.ToFileTimeUtc() / TimeSpan.TicksPerDay); } }

    static bool Due
    {
        get
        {
            int last;
            int.TryParse(Settings.Get("UpdateChecked", ""), out last);
            return Days > 0 && (Today - last >= Days || Today < last); // часы могли перевести назад
        }
    }

    // Через минуту после запуска, потом раз в час: если сети не было, попробуем снова.
    public static void Start()
    {
        timer.Tick += (s, e) =>
        {
            timer.Interval = 60 * 60 * 1000;
            try { File.Delete(Exe + ".old"); } // осталась от прошлого обновления
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            if (Due) Check(false);
        };
        timer.Start();
    }

    // Сама проверка молчит, если сети нет или обновлять нечего; по просьбе пользователя отвечает всегда.
    public static async void Check(bool answer)
    {
        if (busy) return;
        busy = true;
        try
        {
            var tag = await Task.Run(() => Latest());
            Settings.Set("UpdateChecked", Today.ToString());
            if (Number(tag) <= Number(Program.Version()))
            {
                if (answer) Dialog.Say(Language.Text("update_latest") + ": " + Program.Version());
                return;
            }
            answer = true;
            var build = Ask(tag);
            if (build == null) return;
            await Task.Run(() => Install(tag, build));
            Program.Restart();
        }
        catch (Exception ex) { if (answer) Dialog.Say(Language.Text("update_error") + ": " + ex.GetBaseException().Message); }
        finally { busy = false; }
    }

    // -> окончание имени архива или null, если обновлять не нужно
    static string Ask(string tag)
    {
        var cs = Dialog.Button("C#\u200E", DialogResult.Yes); // без \u200E в арабском выйдет "#C"
        var asm = Dialog.Button("asm", DialogResult.No);
        var later = Dialog.Button(Language.Text("update_later"), DialogResult.Cancel);
        using (var d = new Dialog("whrsnd " + Program.Version() + " \u2192 " + tag + "\n" + Language.Text("update_found"), cs, asm, later) { AcceptButton = cs })
            switch (d.ShowDialog())
            {
                case DialogResult.Yes: return "";
                case DialogResult.No: return "-asm";
                default: return null;
            }
    }

    public static void AskDays()
    {
        if (busy) return;
        busy = true;
        var days = new TextBox { Text = Days.ToString(), MaxLength = 3, Width = 76, Anchor = AnchorStyles.None, BackColor = Theme.Back, ForeColor = Theme.Fore };
        days.KeyPress += (s, e) => e.Handled = !char.IsControl(e.KeyChar) && (e.KeyChar < '0' || e.KeyChar > '9');
        var ok = Dialog.Button("OK", DialogResult.OK);
        using (var d = new Dialog(Language.Text("update_period") + " (" + Language.Text("update_never") + ")", days, ok) { AcceptButton = ok })
        {
            int number;
            if (d.ShowDialog() == DialogResult.OK && int.TryParse(days.Text, out number) && number >= 0) Days = Math.Min(number, 365);
        }
        busy = false;
    }

    static string Latest()
    {
        ServicePointManager.SecurityProtocol |= (SecurityProtocolType)3072; // TLS 1.2, сам .NET 4 его не включает
        var request = (HttpWebRequest)WebRequest.Create(Program.Repo + "/releases/latest");
        request.Method = "HEAD";
        request.AllowAutoRedirect = false;
        request.UserAgent = "whrsnd";
        string tag;
        using (var response = request.GetResponse()) tag = Path.GetFileName(response.Headers["Location"] ?? "");
        // Тег попадает в адрес архива, поэтому ничего, кроме номера версии, не принимаем.
        if (!Regex.IsMatch(tag, @"^v\d{1,4}(\.\d{1,4}){1,2}\z")) throw new IOException("releases/latest");
        return tag;
    }

    // "v0.6.1-2-gabc" -> 0.6.1; всё непонятное считается самой старой версией
    static Version Number(string version)
    {
        var m = Regex.Match(version, @"^v(\d{1,4})\.(\d{1,4})(?:\.(\d{1,4}))?");
        return m.Success ? new Version(int.Parse(m.Groups[1].Value), int.Parse(m.Groups[2].Value), m.Groups[3].Success ? int.Parse(m.Groups[3].Value) : 0) : new Version(0, 0, 0);
    }

    public static bool VersionsOk()
    {
        return Number("v0.10") > Number("v0.9") && Number("v1.0") > Number("v0.99.9") && Number("v0.6.1") > Number("v0.6")
            && Number("v0.6-2-gabc-dirty") == Number("v0.6.0") && Number("dev") < Number("v0.1");
    }

    // Работающий exe нельзя перезаписать, но можно переименовать. Он уходит в .old последним шагом, когда новый уже распакован.
    static void Install(string tag, string build)
    {
        var dir = Path.GetDirectoryName(Exe);
        var file = Path.Combine(dir, "whrsnd-update.zip"); // рядом с программой: если туда нельзя писать, узнаем сразу
        try
        {
            using (var web = new WebClient()) web.DownloadFile(Program.Repo + "/releases/download/" + tag + "/whrsnd-" + tag + build + ".zip", file);
            using (var zip = ZipFile.OpenRead(file))
            {
                zip.GetEntry("whrsnd.exe").ExtractToFile(Exe + ".new", true);
                foreach (var e in zip.Entries.Where(e => e.Name != "" && e.FullName != "whrsnd.exe"))
                {
                    var to = Path.GetFullPath(Path.Combine(dir, e.FullName));
                    if (!to.StartsWith(dir.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)) throw new IOException(e.FullName);
                    Directory.CreateDirectory(Path.GetDirectoryName(to));
                    e.ExtractToFile(to, true);
                }
            }
            File.Delete(Exe + ".old");
            File.Move(Exe, Exe + ".old");
            try { File.Move(Exe + ".new", Exe); }
            catch { File.Move(Exe + ".old", Exe); throw; }
        }
        finally
        {
            File.Delete(file);
            File.Delete(Exe + ".new");
        }
    }
}

// Окно с вопросом: текст и ряд элементов под ним. Крестик и Esc = отказ.
class Dialog : Form
{
    public Dialog(string text, params Control[] row)
    {
        Text = "whrsnd";
        Icon = Icon.ExtractAssociatedIcon(typeof(Program).Assembly.Location);
        Font = new Font("Segoe UI", 10);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        TopMost = KeyPreview = true;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(12);
        BackColor = Theme.Back;
        ForeColor = Theme.Fore;
        RightToLeft = Language.RightToLeft ? RightToLeft.Yes : RightToLeft.No;
        RightToLeftLayout = true;
        KeyDown += (s, e) => { if (e.KeyCode == Keys.Escape) Close(); };

        var line = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0, 10, 0, 0) };
        foreach (var c in row) c.HandleCreated += (s, e) => Theme.Apply((Control)s);
        line.Controls.AddRange(row);
        var all = new FlowLayoutPanel { AutoSize = true, WrapContents = false, FlowDirection = FlowDirection.TopDown, Dock = DockStyle.Fill };
        all.Controls.Add(new Label { Text = text, AutoSize = true, MaximumSize = new Size(420, 0), UseMnemonic = false });
        all.Controls.Add(line);
        Controls.Add(all);
        Theme.TitleBar(Handle);
    }

    public static void Say(string text)
    {
        var ok = Button("OK", DialogResult.OK);
        using (var d = new Dialog(text, ok) { AcceptButton = ok }) d.ShowDialog();
    }

    public static Button Button(string text, DialogResult result)
    {
        return new Button { Text = text, DialogResult = result, AutoSize = true, Size = new Size(88, 28), FlatStyle = FlatStyle.System, UseMnemonic = false };
    }
}

static class Theme
{
    const string WindowsKey = @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize";

    public static string Mode // system, light, dark
    {
        get { return Settings.Get("Theme", "system"); }
        set { Settings.Set("Theme", value); }
    }

    // Цвет панели задач задаётся в Windows отдельно от темы приложений и не зависит от темы, выбранной в меню.
    public static bool LightTaskbar { get { return Equals(Registry.GetValue(WindowsKey, "SystemUsesLightTheme", 0), 1); } }

    static bool Dark
    {
        get { return Mode == "dark" || Mode == "system" && Equals(Registry.GetValue(WindowsKey, "AppsUseLightTheme", 1), 0); }
    }

    public static Color Back { get { return Dark ? Color.FromArgb(32, 32, 32) : Color.FromArgb(249, 249, 249); } }
    public static Color Fore { get { return Dark ? Color.White : Color.FromArgb(27, 27, 27); } }
    public static Color Dim { get { return Dark ? Color.FromArgb(160, 160, 160) : Color.FromArgb(100, 100, 100); } }
    public static Color Hover { get { return Dark ? Color.FromArgb(58, 58, 58) : Color.FromArgb(229, 229, 229); } }

    public static void Apply(ToolStripDropDown menu)
    {
        menu.Renderer = new MenuRenderer();
        menu.BackColor = Back;
        menu.RightToLeft = Language.RightToLeft ? RightToLeft.Yes : RightToLeft.No;
        Round(menu.Handle);
    }

    // Скруглённые углы Windows 11; на Windows 10 вызов просто ничего не делает.
    public static void Round(IntPtr window)
    {
        int round = 2;
        DwmSetWindowAttribute(window, 33, ref round, 4);
    }

    public static void TitleBar(IntPtr window)
    {
        int dark = Dark ? 1 : 0;
        DwmSetWindowAttribute(window, 20, ref dark, 4);
    }

    // Кнопки и поля рисует сама Windows (в Windows 11 они скруглённые), но тёмными делает только по просьбе.
    public static void Apply(Control control)
    {
        if (Dark) SetWindowTheme(control.Handle, control is TextBox ? "DarkMode_CFD" : "DarkMode_Explorer", null);
    }

    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr h, string app, string ids);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
}

class MenuRenderer : ToolStripProfessionalRenderer
{
    public MenuRenderer() : base(new MenuColors()) { RoundedEdges = false; }

    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
    {
        // Базовый класс рисует выключенные пункты системным серым, поэтому рисуем текст сами.
        TextRenderer.DrawText(e.Graphics, e.Text, e.TextFont, e.TextRectangle, e.Item.Enabled ? Theme.Fore : Theme.Dim, e.TextFormat);
    }

    protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e) { e.ArrowColor = Theme.Fore; base.OnRenderArrow(e); }

    protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
    {
        TextRenderer.DrawText(e.Graphics, "\u2713", e.Item.Font, e.ImageRectangle, Theme.Fore,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding);
    }
}

class MenuColors : ProfessionalColorTable
{
    public override Color ToolStripDropDownBackground { get { return Theme.Back; } }
    public override Color ImageMarginGradientBegin { get { return Theme.Back; } }
    public override Color ImageMarginGradientMiddle { get { return Theme.Back; } }
    public override Color ImageMarginGradientEnd { get { return Theme.Back; } }
    public override Color MenuBorder { get { return Theme.Back; } }
    public override Color MenuItemBorder { get { return Theme.Hover; } }
    public override Color MenuItemSelected { get { return Theme.Hover; } }
    public override Color SeparatorDark { get { return Theme.Hover; } }
    public override Color SeparatorLight { get { return Theme.Back; } }
}

// Одно окошко в углу. Не системное уведомление: оно само издаёт звук.
class Popup : Form
{
    readonly Label label = new Label { AutoSize = true, Font = new Font("Segoe UI", 10), UseMnemonic = false };
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer { Interval = 5000 };
    readonly List<SoundEvent> shown = new List<SoundEvent>();

    public Popup()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        Padding = new Padding(14);
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        label.Location = new Point(14, 12);
        Controls.Add(label);
        timer.Tick += (s, e) => Clear();
        label.Click += (s, e) => Clear();
        Click += (s, e) => Clear();
        Theme.Round(Handle);
    }

    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get
        {
            var p = base.CreateParams;
            p.ExStyle |= 0x08000000 | 0x80 | 0x8; // NOACTIVATE | TOOLWINDOW | TOPMOST
            return p;
        }
    }

    public static string Corner // top_left, top_right, bottom_left, bottom_right
    {
        get { return Settings.Get("Corner", "bottom_right"); }
        set { Settings.Set("Corner", value); }
    }

    void Clear() { timer.Stop(); shown.Clear(); Hide(); }

    public void Add(SoundEvent ev)
    {
        shown.Add(ev);
        if (shown.Count > 4) shown.RemoveAt(0);
        Display(string.Join("\n\n", shown.Select(x => "\u266A " + x.Title + "\n" + x.Detail)));
    }

    // Пример на новом месте сразу после выбора угла.
    public void Preview()
    {
        shown.Clear();
        Display("\u266A " + Language.Text("popup_corner") + "\n" + Language.Text("corner_" + Corner));
    }

    void Display(string text)
    {
        BackColor = Theme.Back;
        label.ForeColor = Theme.Fore;
        label.RightToLeft = Language.RightToLeft ? RightToLeft.Yes : RightToLeft.No;
        label.Text = text;
        // Место задаём до показа, иначе окошко мелькает там, где было в прошлый раз.
        Size = PreferredSize;
        var area = Screen.PrimaryScreen.WorkingArea;
        Location = new Point(Corner.EndsWith("left") ? area.Left + 16 : area.Right - Width - 16,
            Corner.StartsWith("top") ? area.Top + 16 : area.Bottom - Height - 16);
        if (!Visible) Show();
        timer.Stop();
        timer.Start();
    }
}

static class Watcher
{
    // Подстройка: порог слышимости, частота опроса и сколько тишины нужно, чтобы звук считался новым.
    const float Threshold = 0.001f;
    const int PollMs = 100;
    static readonly TimeSpan Silence = TimeSpan.FromSeconds(3);
    // Эквалайзеры и микшеры переигрывают чужой звук, сами они не источник.
    static readonly string[] Passthrough = { "FxSound" };

    public static void Start(Action<SoundEvent> onSound)
    {
        var t = new Thread(() => Loop(onSound)) { IsBackground = true };
        t.SetApartmentState(ApartmentState.MTA);
        t.Start();
    }

    static void Loop(Action<SoundEvent> onSound)
    {
        var managers = new List<IAudioSessionManager2>();
        var lastHeard = new Dictionary<uint, DateTime>();
        var refreshAt = DateTime.MinValue;
        for (; ; Thread.Sleep(PollMs))
        {
            try
            {
                if (DateTime.UtcNow >= refreshAt) // подхватываем подключённые наушники и т.п.
                {
                    refreshAt = DateTime.UtcNow.AddSeconds(2);
                    foreach (var m in managers) Marshal.ReleaseComObject(m);
                    managers.Clear();
                    OpenManagers(managers);
                }
                foreach (var m in managers)
                    foreach (var pid in Sounding(m))
                    {
                        DateTime last;
                        var now = DateTime.UtcNow;
                        bool isNew = !lastHeard.TryGetValue(pid, out last) || now - last > Silence;
                        lastHeard[pid] = now;
                        if (isNew && !Passthrough.Contains(NameOf(pid), StringComparer.OrdinalIgnoreCase)) onSound(Describe(pid));
                    }
            }
            catch (Exception ex) // устройство отключили или перезапустилась служба звука
            {
                Debug.WriteLine(ex);
                refreshAt = DateTime.UtcNow.AddSeconds(1);
                foreach (var m in managers) Marshal.ReleaseComObject(m);
                managers.Clear();
            }
        }
    }

    static void OpenManagers(List<IAudioSessionManager2> result)
    {
        var en = (IMMDeviceEnumerator)new MMDeviceEnumerator();
        IMMDeviceCollection devices;
        en.EnumAudioEndpoints(0, 1, out devices); // eRender, DEVICE_STATE_ACTIVE
        uint n;
        devices.GetCount(out n);
        for (uint i = 0; i < n; i++)
        {
            IMMDevice d;
            object o;
            devices.Item(i, out d);
            var iid = typeof(IAudioSessionManager2).GUID;
            d.Activate(ref iid, 23, IntPtr.Zero, out o);
            result.Add((IAudioSessionManager2)o);
            Marshal.ReleaseComObject(d);
        }
        Marshal.ReleaseComObject(devices);
        Marshal.ReleaseComObject(en);
    }

    // PID процессов, которые звучат прямо сейчас. 0 = системные звуки.
    static List<uint> Sounding(IAudioSessionManager2 manager)
    {
        var pids = new List<uint>();
        IAudioSessionEnumerator sessions;
        manager.GetSessionEnumerator(out sessions);
        try
        {
            int n;
            sessions.GetCount(out n);
            for (int i = 0; i < n; i++)
            {
                object s;
                sessions.GetSession(i, out s);
                try
                {
                    float peak;
                    ((IAudioMeterInformation)s).GetPeakValue(out peak);
                    if (peak < Threshold) continue;
                    var c = (IAudioSessionControl2)s;
                    uint pid = 0;
                    if (c.IsSystemSoundsSession() != 0) c.GetProcessId(out pid);
                    pids.Add(pid);
                }
                finally { Marshal.ReleaseComObject(s); }
            }
        }
        finally { Marshal.ReleaseComObject(sessions); }
        return pids;
    }

    static SoundEvent Describe(uint pid)
    {
        if (pid == 0)
        {
            // Windows не сообщает, кто попросил системный звук; активное окно - лучшая подсказка.
            uint fg;
            GetWindowThreadProcessId(GetForegroundWindow(), out fg);
            return new SoundEvent { ActiveWindow = NameOf(fg) };
        }
        var ev = new SoundEvent { Pid = pid, Process = NameOf(pid), Path = PathOf(pid), Parents = Parents(pid) };
        if (ev.Path != null)
            try
            {
                var d = FileVersionInfo.GetVersionInfo(ev.Path).FileDescription;
                if (!string.IsNullOrWhiteSpace(d)) ev.App = d.Trim();
            }
            catch (IOException) { }
        return ev;
    }

    static string NameOf(uint pid)
    {
        try { using (var p = Process.GetProcessById((int)pid)) return p.ProcessName; }
        catch (Exception) { return null; } // процесс уже завершился
    }

    static string PathOf(uint pid)
    {
        var h = OpenProcess(0x1000, false, pid); // QUERY_LIMITED_INFORMATION: работает и для процессов администратора
        if (h == IntPtr.Zero) return null;
        try
        {
            var sb = new System.Text.StringBuilder(1024);
            int len = sb.Capacity;
            return QueryFullProcessImageName(h, 0, sb, ref len) ? sb.ToString() : null;
        }
        finally { CloseHandle(h); }
    }

    static long StartOf(uint pid)
    {
        var h = OpenProcess(0x1000, false, pid);
        if (h == IntPtr.Zero) return 0;
        long created, b, c, d;
        bool ok = GetProcessTimes(h, out created, out b, out c, out d);
        CloseHandle(h);
        return ok ? created : 0;
    }

    // Цепочка родителей: для node/python важнее, кто их запустил.
    static List<string> Parents(uint pid)
    {
        var all = new Dictionary<uint, PROCESSENTRY32>();
        var snap = CreateToolhelp32Snapshot(2, 0);
        var e = new PROCESSENTRY32 { dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32)) };
        for (bool ok = Process32FirstW(snap, ref e); ok; ok = Process32NextW(snap, ref e)) all[e.pid] = e;
        CloseHandle(snap);

        var chain = new List<string>();
        PROCESSENTRY32 cur, parent;
        while (chain.Count < 4 && all.TryGetValue(pid, out cur) && all.TryGetValue(cur.parentPid, out parent))
        {
            if (parent.pid == 0 || StartOf(parent.pid) > StartOf(pid)) break; // PID родителя уже занят другим процессом
            var name = Path.GetFileNameWithoutExtension(parent.exe);
            if (name == "explorer" || name == "services" || name == "svchost") break;
            if (name != Path.GetFileNameWithoutExtension(cur.exe)) chain.Add(name);
            pid = parent.pid;
        }
        return chain;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PROCESSENTRY32
    {
        public uint dwSize, usage, pid;
        public IntPtr heap;
        public uint module, threads, parentPid;
        public int pri;
        public uint flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string exe;
    }

    [DllImport("kernel32.dll")] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr h, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr h, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GetProcessTimes(IntPtr h, out long created, out long exited, out long kernel, out long user);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, int flags, System.Text.StringBuilder path, ref int len);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
}

// --- Windows Core Audio. Порядок методов = порядок в vtable, не менять; _N - неиспользуемые. ---

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumerator { }

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator { void EnumAudioEndpoints(int flow, int mask, out IMMDeviceCollection devices); }

[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceCollection { void GetCount(out uint n); void Item(uint i, out IMMDevice d); }

[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice { void Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }

[ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionManager2 { void _1(); void _2(); void GetSessionEnumerator(out IAudioSessionEnumerator e); }

[ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionEnumerator { void GetCount(out int n); void GetSession(int i, [MarshalAs(UnmanagedType.IUnknown)] out object s); }

[ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionControl2
{
    void _1(); void _2(); void _3(); void _4(); void _5(); void _6(); void _7(); void _8(); void _9(); void _10(); void _11();
    void GetProcessId(out uint pid);
    [PreserveSig] int IsSystemSoundsSession(); // 0 = да
}

[ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation { void GetPeakValue(out float peak); }
