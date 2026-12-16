using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using System.Reflection;
using System.Drawing;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
[assembly: AssemblyTitle("KeyGlow RGB")]
[assembly: AssemblyProduct("KeyGlow RGB")]
[assembly: AssemblyVersion("2.0.0.0")]

class KeyGlow {
    static readonly string StartupLink = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.Startup), "KeyGlow RGB.lnk");
    static readonly string BatteryOption = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "KeyGlow RGB", "tray-battery");

    // This is called only on an explicit click and confirmation in the local Windows tray.
    static void ToggleLogin() {
        bool remove = File.Exists(StartupLink);
        string question = remove ? "Remove the KeyGlow RGB shortcut from your Windows Startup folder?" :
            "Add a shortcut to your Windows Startup folder? KeyGlow will start in the tray when you sign in.";
        if (MessageBox.Show(question, "KeyGlow RGB", MessageBoxButtons.YesNo, MessageBoxIcon.Question,
            MessageBoxDefaultButton.Button2) != DialogResult.Yes) return;
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell", true));
        dynamic link = shell.CreateShortcut(StartupLink);
        if (remove) {
            if (!String.Equals(link.TargetPath, Application.ExecutablePath, StringComparison.OrdinalIgnoreCase)
                    || link.Arguments != "--tray")
                throw new Exception("This startup shortcut belongs to another installation. It was left untouched.");
            File.Delete(StartupLink);
        } else {
            link.TargetPath = Application.ExecutablePath;
            link.WorkingDirectory = AppDomain.CurrentDomain.BaseDirectory;
            link.Arguments = "--tray";
            link.Save();
        }
    }

    static async Task<string> LocalSetting(string url, string action) {
        var req = (HttpWebRequest)WebRequest.Create(url + "/settings");
        req.Method = "POST";
        req.Proxy = null;
        req.AllowAutoRedirect = false;
        req.ContentType = "application/json";
        req.Headers.Add("Origin", url);
        req.Headers.Add("X-KeyGlow", "1");
        byte[] bytes = Encoding.UTF8.GetBytes("{\"action\":\"" + action + "\"}");
        req.ContentLength = bytes.Length;
        using (var output = await req.GetRequestStreamAsync()) await output.WriteAsync(bytes, 0, bytes.Length);
        using (var response = await req.GetResponseAsync())
        using (var reader = new StreamReader(response.GetResponseStream())) return await reader.ReadToEndAsync();
    }

    static void Tray(Process child, string app, string url) {
        Application.EnableVisualStyles();
        using (var icon = new Icon(Path.Combine(app, "keyglow.ico"), 32, 32))
        using (var tray = new NotifyIcon())
        using (var menu = new ContextMenuStrip())
        using (var timer = new Timer()) {
            tray.Icon = icon;
            tray.Text = "KeyGlow RGB";
            tray.ContextMenuStrip = menu;
            var open = menu.Items.Add("Open KeyGlow RGB");
            open.Click += delegate { Process.Start(Application.ExecutablePath); };
            tray.MouseClick += delegate(object sender, MouseEventArgs ev) {
                if (ev.Button == MouseButtons.Left) open.PerformClick();
            };
            var login = new ToolStripMenuItem("Open at login");
            menu.Items.Add(login);
            menu.Opening += delegate { login.Checked = File.Exists(StartupLink); };
            login.Click += delegate {
                try { ToggleLogin(); }
                catch (Exception ex) { MessageBox.Show(ex.Message, "KeyGlow RGB"); }
            };
            var battery = new ToolStripMenuItem("Show battery in tray");
            battery.Checked = File.Exists(BatteryOption);
            menu.Items.Add(battery);
            var next = DateTime.MinValue;
            battery.Click += delegate {
                try {
                    if (battery.Checked) File.Delete(BatteryOption);
                    else {
                        Directory.CreateDirectory(Path.GetDirectoryName(BatteryOption));
                        File.WriteAllText(BatteryOption, "on");
                    }
                    battery.Checked = !battery.Checked;
                    battery.Text = "Show battery in tray";
                    tray.Text = "KeyGlow RGB";
                    next = DateTime.MinValue;
                } catch (Exception ex) { MessageBox.Show(ex.Message, "KeyGlow RGB"); }
            };
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("Quit KeyGlow RGB").Click += async delegate {
                try { await LocalSetting(url, "quit"); }
                catch { if (!child.HasExited) MessageBox.Show("Wait for the keyboard to finish saving and try again.", "KeyGlow RGB"); }
            };
            timer.Interval = 1000;
            timer.Tick += async delegate {
                if (child.HasExited) { timer.Stop(); Application.ExitThread(); return; }
                if (!battery.Checked || DateTime.UtcNow < next) return;
                next = DateTime.UtcNow.AddMinutes(5);
                try {
                    var data = await LocalSetting(url, "battery");
                    if (!battery.Checked || child.HasExited) return;
                    var reading = Regex.Match(data, "\"level\":([0-9]+)");
                    string text = reading.Success ? reading.Groups[1].Value + "%" : "No Bluetooth reading";
                    tray.Text = "KeyGlow RGB · " + text;
                    battery.Text = "Show battery in tray · " + text;
                } catch { tray.Text = "KeyGlow RGB"; }
            };
            timer.Start();
            tray.Visible = true;
            Application.Run();
            tray.Visible = false;
        }
    }

    [STAThread]
    static void Main(string[] args) {
        string root = AppDomain.CurrentDomain.BaseDirectory;
        try {
            string installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"nodejs\node.exe");
            string app = Path.Combine(root, "app");
            string exe = Path.Combine(app, "node.exe");
            // Prefer the existing Node 24 installation when available, e.g. on managed desktops.
            if (File.Exists(installed) && FileVersionInfo.GetVersionInfo(installed).FileMajorPart >= 24)
                exe = installed;
            bool serverOnly = args.Length == 1 && args[0] == "--serve";
            bool trayOnly = args.Length == 1 && args[0] == "--tray";
            var info = new ProcessStartInfo(exe, "desktop/main.js" +
                (serverOnly || trayOnly ? " --serve" : ""));
            info.WorkingDirectory = app;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardError = true;
            info.RedirectStandardOutput = true;
            using (var child = Process.Start(info)) {
                var errors = child.StandardError.ReadToEndAsync();
                // Only the process that bound the local port announces a URL.
                string ready = child.StandardOutput.ReadLine();
                if (!serverOnly && ready != null && Regex.IsMatch(ready, @"^KeyGlow RGB http://127\.0\.0\.1:[0-9]+$"))
                    Tray(child, app, ready.Substring("KeyGlow RGB ".Length));
                child.WaitForExit();
                if (child.ExitCode != 0) throw new Exception(errors.Result);
            }
        } catch(Exception e) {
            MessageBox.Show(e.Message, "KeyGlow RGB", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
