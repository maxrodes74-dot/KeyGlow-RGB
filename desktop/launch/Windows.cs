using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using System.Reflection;
[assembly: AssemblyTitle("KeyGlow RGB")]
[assembly: AssemblyProduct("KeyGlow RGB")]
[assembly: AssemblyVersion("2.0.0.0")]

class KeyGlow {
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
            var info = new ProcessStartInfo(exe, "desktop/main.js" +
                (args.Length == 1 && args[0] == "--serve" ? " --serve" : ""));
            info.WorkingDirectory = app;
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardError = true;
            using (var child = Process.Start(info)) {
                string message = child.StandardError.ReadToEnd();
                child.WaitForExit();
                if (child.ExitCode != 0) throw new Exception(message);
            }
        } catch(Exception e) {
            MessageBox.Show(e.Message, "KeyGlow RGB", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
