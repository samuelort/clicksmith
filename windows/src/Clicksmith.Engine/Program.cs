using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Windows.Forms;

namespace Clicksmith.Engine;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        if (args is ["--stop-installed-processes"] && Clicksmith.Core.ManagedPolicy.Current.IsManaged)
            return StopInstalledProcesses();

        using var single = new Mutex(true, @"Local\Clicksmith.Engine", out var created);
        if (!created) return 0; // already running
        Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
        Application.Run(new EngineHost());
        return 0;
    }

    private static int StopInstalledProcesses()
    {
        var success = true;
        foreach (var name in new[] { "Clicksmith", "Clicksmith.Engine" })
        {
            var installed = Path.Combine(AppContext.BaseDirectory, name + ".exe");
            foreach (var process in Process.GetProcessesByName(name))
            {
                using (process)
                {
                    if (process.Id == Environment.ProcessId) continue;
                    try
                    {
                        if (!string.Equals(process.MainModule?.FileName, installed, StringComparison.OrdinalIgnoreCase)) continue;
                        process.Kill();
                        success &= process.WaitForExit(5000);
                    }
                    catch (InvalidOperationException) { }
                    catch (System.ComponentModel.Win32Exception) { success = false; }
                }
            }
        }
        return success ? 0 : 1;
    }
}
