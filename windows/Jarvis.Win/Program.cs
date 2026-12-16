// Jarvis for Windows (beta): a voice assistant on Gemini Live. One instance; starting it again opens the setup window.
using System;
using System.Threading;
using System.Windows;

namespace Jarvis.Win;

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        using var single = new Mutex(true, @"Local\Jarvis.dinfy07", out bool first);
        using var showSetup = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Jarvis.dinfy07.show");
        if (!first) { showSetup.Set(); return 0; }

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.DispatcherUnhandledException += (_, e) => { Jarvis.Log.Write("crash: " + e.Exception); e.Handled = true; };
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Jarvis.Log.Write("crash: " + e.ExceptionObject);
        var c = new Controller();
        app.Startup += (_, _) => c.Start(args);
        var watcher = new Thread(() =>
        {
            while (showSetup.WaitOne()) app.Dispatcher.BeginInvoke(c.ShowSetup);
        }) { IsBackground = true };
        watcher.Start();
        return app.Run();
    }
}
