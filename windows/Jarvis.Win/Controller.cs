// Jarvis on Windows: hotkey, tray menu, voice session and tools. Port of the voice part of mac/main.swift.
// Everything here runs on the UI thread; audio and Gemini events are marshalled to it.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Text.Json.Nodes;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using static Jarvis.Text;

namespace Jarvis.Win;

sealed class Controller
{
    readonly OrbWindow orbWin = new();
    Orb orb => orbWin.Orb;
    readonly SetupWindow setup = new();
    readonly AudioIO audio = new();
    readonly LiveSession live = new();
    readonly SpeechGate gate = new();
    readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    Forms.NotifyIcon? tray;
    HwndSource? hotkeyWindow;
    const int HotkeyToggle = 1, HotkeyEsc = 2;

    bool active;
    readonly Queue<List<ToolCall>> toolQueue = new();
    bool toolBusy;
    readonly HashSet<string> cancelledIds = new();
    bool noSend;                                  // the user said "don't send"
    (string App, DateTime At)? composed;          // where Jarvis last typed: sending is allowed only there
    bool ownerAsked;                              // the user asked a question: the answer may be spoken
    string heard = "", turnText = "";
    readonly List<byte[]> turnAudio = new();
    bool speaking, turnDone;
    DispatcherTimer? sendTimer, watchdog;
    Action<JsonObject>? sendDone;
    int sendCount;
    DateTime lastActivity = DateTime.Now;
    bool micWarned;

    public void Start(string[] args)
    {
        Tools.Ui = ui;
        Task.Run(Tools.LoadStartApps);
        orbWin.HideIdle = Settings.Bool("hideIdle");
        orbWin.Active = () => active;
        orbWin.Hit.Clicked += ClickOrb;
        orb.ModeChanged += m => ui.BeginInvoke(() => Apply(m));
        gate.StreamSilence = Settings.Bool("streamSilence");
        SetupVoice();
        SetupTray();
        SetupHotkey();
        setup.KeyChanged += () => { if (active) StopVoice("key changed"); };
        if (args.Contains("--demo")) orb.StartDemo();
        else if (args.SkipWhile(a => a != "--mode").Skip(1).FirstOrDefault() is { } m && Enum.TryParse<Mode>(m, true, out var mode)) orb.SetMode(mode);
        else orb.SetMode(Mode.Idle);
        orbWin.Begin();
        var idle = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        idle.Tick += (_, _) => IdleCheck();
        idle.Start();
        Log.Write($"app: started {AppInfo.Version} (Windows)");
        if (KeyStore.Read() == null) setup.Open(SetupWindow.Step.Key, first: true);
        else if (args.Contains("--listen")) StartVoice();
    }

    public void ShowSetup() => setup.Open(KeyStore.Read() == null ? SetupWindow.Step.Key : SetupWindow.Step.Permissions);

    // ---------- Hotkey: Ctrl+Alt+J toggles, Esc cancels sending (registered only during the countdown) ----------

    void SetupHotkey()
    {
        hotkeyWindow = new HwndSource(new HwndSourceParameters("JarvisHotkeys") { ParentWindow = new IntPtr(-3), WindowStyle = 0 });
        hotkeyWindow.AddHook((IntPtr h, int msg, IntPtr w, IntPtr l, ref bool handled) =>
        {
            if (msg == Native.WM_HOTKEY)
            {
                handled = true;
                if (w.ToInt32() == HotkeyToggle) ClickOrb();
                else if (w.ToInt32() == HotkeyEsc && sendTimer != null) FinishSend(cancelled: true);
            }
            return IntPtr.Zero;
        });
        if (!Native.RegisterHotKey(hotkeyWindow.Handle, HotkeyToggle, Native.MOD_CONTROL | Native.MOD_ALT | Native.MOD_NOREPEAT, 'J'))
        {
            Log.Write("hotkey: Ctrl+Alt+J is taken by another app");
            Flash(L("Ctrl+Alt+J занята другой программой", "Ctrl+Alt+J басқа бағдарламада", "Ctrl+Alt+J is used by another app"),
                  L("Кликните по сфере, чтобы включить", "Қосу үшін шарды басыңыз", "Click the orb to turn on"));
        }
    }

    void EscHotkey(bool on)
    {
        if (hotkeyWindow == null) return;
        if (on) Native.RegisterHotKey(hotkeyWindow.Handle, HotkeyEsc, Native.MOD_NOREPEAT, Native.VK_ESCAPE);
        else Native.UnregisterHotKey(hotkeyWindow.Handle, HotkeyEsc);
    }

    void ClickOrb()
    {
        if (sendTimer != null) { FinishSend(cancelled: true); return; }
        if (active) StopVoice("turned off by the user"); else StartVoice();
    }

    // ---------- Tray ----------

    Forms.ToolStripMenuItem? toggleItem;

    void SetupTray()
    {
        tray = new Forms.NotifyIcon { Text = "Jarvis", Visible = true };
        try { tray.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!); } catch { }
        tray.MouseClick += (_, e) => { if (e.Button == Forms.MouseButtons.Left) ClickOrb(); };
        BuildMenu();
    }

    void BuildMenu()
    {
        var m = new Forms.ContextMenuStrip();
        toggleItem = new Forms.ToolStripMenuItem(OnTitle(), null, (_, _) => ClickOrb());
        m.Items.Add(toggleItem);
        m.Items.Add(new Forms.ToolStripSeparator());
        m.Items.Add(L("Ключ Gemini…", "Gemini кілті…", "Gemini key…"), null, (_, _) => setup.Open(SetupWindow.Step.Key));
        m.Items.Add(L("Настройка…", "Баптау…", "Setup…"), null, (_, _) => setup.Open(SetupWindow.Step.Permissions));
        m.Items.Add(L("О вас (профиль)…", "Сіз туралы (профиль)…", "About you (profile)…"), null, (_, _) => { Store.EnsureProfile(); Open("notepad.exe", Store.ProfilePath); });
        var lang = new Forms.ToolStripMenuItem(L("Язык", "Тіл", "Language"));
        foreach (var l in Enum.GetValues<Lang>())
        {
            var it = new Forms.ToolStripMenuItem(Langs.Title(l)) { Checked = Langs.Current == l };
            it.Click += (_, _) => { Settings.Set("lang", l.ToString()); BuildMenu(); Apply(orb.Mode); };
            lang.DropDownItems.Add(it);
        }
        m.Items.Add(lang);
        var hide = new Forms.ToolStripMenuItem(L("Прятать сферу в покое", "Тыныштықта шарды жасыру", "Hide the orb when idle")) { Checked = orbWin.HideIdle };
        hide.Click += (_, _) => { orbWin.HideIdle = !orbWin.HideIdle; Settings.Set("hideIdle", orbWin.HideIdle); hide.Checked = orbWin.HideIdle; orbWin.Layout(); };
        m.Items.Add(hide);
        var start = new Forms.ToolStripMenuItem(L("Запускать вместе с Windows", "Windows-пен бірге іске қосу", "Start with Windows")) { Checked = Startup.Enabled };
        start.Click += (_, _) => { Startup.Set(!Startup.Enabled); start.Checked = Startup.Enabled; };
        m.Items.Add(start);
        m.Items.Add(new Forms.ToolStripSeparator());
        m.Items.Add(L("Журнал", "Журнал", "Log"), null, (_, _) => Open("notepad.exe", Log.FilePath));
        m.Items.Add("GitHub ↗", null, (_, _) => Open(AppInfo.Repo));
        m.Items.Add(new Forms.ToolStripMenuItem($"Jarvis {AppInfo.Version} (beta)") { Enabled = false });
        m.Items.Add(L("Выйти", "Шығу", "Quit"), null, (_, _) => Quit());
        if (tray != null) { tray.ContextMenuStrip?.Dispose(); tray.ContextMenuStrip = m; }
    }

    string OnTitle() => active ? L("Выключить   Ctrl+Alt+J", "Өшіру   Ctrl+Alt+J", "Turn off   Ctrl+Alt+J")
                               : L("Включить   Ctrl+Alt+J", "Қосу   Ctrl+Alt+J", "Turn on   Ctrl+Alt+J");

    static void Open(string file, string? arg = null)
    {
        try { Process.Start(arg == null ? new ProcessStartInfo(file) { UseShellExecute = true } : new ProcessStartInfo(file, $"\"{arg}\"") { UseShellExecute = true }); }
        catch (Exception e) { Log.Write("open: " + e.Message); }
    }

    public void Quit()
    {
        StopVoice("quit");
        if (tray != null) { tray.Visible = false; tray.Dispose(); }
        Application.Current.Shutdown();
    }

    // ---------- Orb captions ----------

    void Apply(Mode m)
    {
        var L = Look.For(m);
        orbWin.Caption(L.Title, L.Sub);
        orbWin.CaptionColor(Color.FromRgb((byte)(L.Col.X * 255), (byte)(L.Col.Y * 255), (byte)(L.Col.Z * 255)));
        orbWin.Layout();
    }

    void Caption(string t, string s) => orbWin.Caption(t, s);

    void Flash(string t, string s, bool ok = false)
    {
        Log.Write($"flash: {t} {s}");
        orb.SetMode(Mode.Idle);
        Caption(t, s);
        orbWin.CaptionColor(ok ? Color.FromRgb(140, 230, 255) : Color.FromRgb(255, 140, 115));
        orbWin.Visibility = Visibility.Visible;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(5) };
        timer.Tick += (_, _) => { timer.Stop(); if (!active && orbWin.TitleText == t) { Caption("", ""); orbWin.Layout(); } };
        timer.Start();
    }

    void Thinking(string t, string s = "")
    {
        if (orb.Mode != Mode.Think) orb.SetMode(Mode.Think);
        Caption(t, s.Length > 90 ? s[..90] : s);
    }

    // ---------- Voice ----------

    void SetupVoice()
    {
        live.Model = "models/" + AppInfo.LiveModelName;
        live.SetupExtra = SessionSetup.Build;
        audio.OnMic = (pcm, rms) => ui.BeginInvoke(() =>
        {
            if (!active) return;
            // Without echo cancellation the microphone hears Jarvis's own question: do not listen while it speaks.
            if (speaking || audio.Playing) return;
            // Only speech goes to Gemini: silence is billed like speech.
            var g = gate.Feed(pcm, rms, Environment.TickCount64 / 1000.0);
            foreach (var c in g.Send) live.SendAudio(c);
            if (g.Opened) lastActivity = DateTime.Now;
            if (g.Ended) live.SendAudioStreamEnd();
            if (orb.Mode == Mode.Listen) orb.Level = Math.Min(1, rms * 9);
            if (!micWarned && audio.SilentSeconds > 3)
            {
                micWarned = true;
                Log.Write("audio: the microphone gives pure silence — blocked in Windows privacy settings?");
                Flash(L("Микрофон молчит", "Микрофон үнсіз", "The microphone is silent"),
                      L("Проверьте доступ к микрофону в параметрах Windows", "Windows параметрлерінде микрофонға рұқсатты тексеріңіз", "Check microphone access in Windows Settings"));
                StopVoice("microphone silent");
                setup.Open(SetupWindow.Step.Permissions);
            }
        });
        live.Ready += () => ui.BeginInvoke(() =>
        {
            if (active && orb.Mode == Mode.Think && sendTimer == null) orb.SetMode(Mode.Listen);
        });
        live.InText += t => ui.BeginInvoke(() =>
        {
            heard += t;
            lastActivity = DateTime.Now;
            NoteHeard(heard);
        });
        live.OutText += t => ui.BeginInvoke(() => { lastActivity = DateTime.Now; ModelText(t); });
        live.Audio += d => ui.BeginInvoke(() => ModelAudio(d));
        live.TurnComplete += () => ui.BeginInvoke(TurnComplete);
        live.Interrupted += () => ui.BeginInvoke(() => { audio.FlushPlayback(); turnAudio.Clear(); speaking = false; });
        live.ToolCalls += calls => ui.BeginInvoke(() => { lastActivity = DateTime.Now; toolQueue.Enqueue(calls); PumpTools(); });
        live.ToolCancel += ids => ui.BeginInvoke(() =>
        {
            Log.Write($"tool: cancelled {string.Join(",", ids)}");
            foreach (var i in ids) cancelledIds.Add(i);
            if (sendTimer != null) FinishSend(cancelled: true);
        });
        live.Fail += why => ui.BeginInvoke(() => StopVoice(why, error: true));
    }

    void StartVoice()
    {
        if (active) return;
        orb.Demo = false;
        var key = KeyStore.Read();
        if (key == null) { setup.Open(SetupWindow.Step.Key); return; }
        try { audio.Start(); }
        catch (Exception e)
        {
            Log.Write("audio: " + e.Message);
            Flash(L("Микрофон не запустился", "Микрофон қосылмады", "Microphone did not start"), e.Message);
            setup.Open(SetupWindow.Step.Permissions);
            return;
        }
        active = true;
        micWarned = false;
        composed = null;
        noSend = false;
        toolQueue.Clear();
        cancelledIds.Clear();
        ResetTurn();
        gate.Reset();
        lastActivity = DateTime.Now;
        if (toggleItem != null) toggleItem.Text = OnTitle();
        orb.SetMode(Mode.Think);
        Caption(L("Подключаюсь…", "Қосылудамын…", "Connecting…"), "");
        live.Start(key);
        Log.Write("voice: on");
    }

    void StopVoice(string why, bool error = false)
    {
        if (sendTimer != null) FinishSend(cancelled: true);
        if (!active) return;
        active = false;
        live.Stop();
        audio.Stop();
        orb.Level = null;
        ResetTurn();
        toolQueue.Clear();
        if (toggleItem != null) toggleItem.Text = OnTitle();
        Log.Write($"voice: off ({why})");
        if (error) Flash(L("Ошибка", "Қате", "Error"), why); else orb.SetMode(Mode.Idle);
    }

    // "Don't send" blocks sending until an explicit "send".
    void NoteHeard(string text)
    {
        var h = text.ToLowerInvariant();
        string[] qw = { "?", "зовут", "кто ты", "какое", "какой", "какая", "какие", "сколько", "что там", "что пишет", "что написал", "кто ", "когда", "где ",
                        "прочитай", "прочти", "скажи", "расскажи", "есть ли", "қандай", "қанша", "не жазды", "оқы",
                        "what", "who", "how many", "when", "where", "read", "tell me", "is there" };
        if (qw.Any(h.Contains)) ownerAsked = true;
        if (h.Contains("не отправ") || h.Contains("жіберме") || h.Contains("подожди") || h.Contains("don't send") || h.Contains("do not send")) noSend = true;
        else if (h.Contains("отправ") || h.Contains("жібер") || h.Contains("send")) noSend = false;
    }

    void ResetTurn() { turnText = ""; turnAudio.Clear(); speaking = false; turnDone = false; }

    // The model's voice plays only for a question (a "?" in the transcript) or an answer the user asked for; otherwise Jarvis stays silent.
    void ModelAudio(byte[] d)
    {
        if (!active) return;
        if (speaking) audio.Play(d); else turnAudio.Add(d);
        if (orb.Mode == Mode.Speak) orb.Level = Math.Min(1, audio.PlayLevel * 5);
    }

    void ModelText(string t)
    {
        if (!active) return;
        turnText += t;
        bool answer = ownerAsked && turnText.Count(char.IsLetter) >= 12;
        if (!speaking && (turnText.Contains('?') || answer))
        {
            speaking = true;
            orb.SetMode(Mode.Speak);
            Caption(turnText.Contains('?') ? L("Вопрос", "Сұрақ", "Question") : L("Ответ", "Жауап", "Answer"), Tail(turnText, 90));
            foreach (var d in turnAudio) audio.Play(d);
            turnAudio.Clear();
        }
        else if (speaking) orbWin.SubText(Tail(turnText, 90));
    }

    static string Tail(string s, int n) => s.Length > n ? s[^n..] : s;

    void TurnComplete()
    {
        if (!active) return;
        if (heard.Length > 0) { Log.Write("heard: " + heard); heard = ""; }
        if (!speaking && turnText.Length > 0) Log.Write("silent: " + turnText);
        if (speaking) Log.Write("asked: " + turnText);
        if (!toolBusy && toolQueue.Count == 0 && (speaking || turnText.Length > 0)) ownerAsked = false;
        turnText = "";
        turnAudio.Clear();
        turnDone = true;
        lastActivity = DateTime.Now;
        MaybeBackToListen();
    }

    // Auto-off after silence keeps the session (and the bill) short. settings.json "idleOffSec": 0 — never.
    void IdleCheck()
    {
        if (!active || toolBusy || toolQueue.Count > 0 || sendTimer != null || speaking || audio.Playing) return;
        var limit = Settings.Num("idleOffSec") ?? Shared.Num("idleOffSec", 120);
        if (limit > 0 && (DateTime.Now - lastActivity).TotalSeconds > limit)
        {
            StopVoice("silence");
            Flash(L("Выключился: тишина", "Өшті: тыныштық", "Turned off: silence"), L("Ctrl+Alt+J — включить снова", "Ctrl+Alt+J — қайта қосу", "Ctrl+Alt+J turns it on again"), ok: true);
        }
    }

    void MaybeBackToListen()
    {
        if (active && speaking && watchdog == null)   // keep checking while Jarvis speaks
        {
            watchdog = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
            watchdog.Tick += (_, _) =>
            {
                if (!active || !speaking) { watchdog?.Stop(); watchdog = null; return; }
                if (turnDone && !audio.Playing) { watchdog?.Stop(); watchdog = null; MaybeBackToListen(); }
            };
            watchdog.Start();
        }
        if (!active || !turnDone || audio.Playing || sendTimer != null) return;
        if (speaking) Log.Write("listen: listening again");
        speaking = false;
        turnDone = false;
        if (orb.Mode == Mode.Speak) orb.SetMode(Mode.Listen);
    }

    // ---------- Tools: strictly one at a time, batch by batch; cancelled calls are skipped ----------

    void PumpTools()
    {
        if (!active || toolBusy || toolQueue.Count == 0) return;
        toolBusy = true;
        var calls = new Queue<ToolCall>(toolQueue.Dequeue());
        if (heard.Length > 0) { Log.Write("heard: " + heard); heard = ""; }
        var results = new JsonArray();
        void Next()
        {
            if (!active) { toolBusy = false; return; }
            if (calls.Count == 0)
            {
                if (results.Count > 0) live.SendToolResponses(results);
                toolBusy = false;
                lastActivity = DateTime.Now;
                if (orb.Mode == Mode.Think && toolQueue.Count == 0 && sendTimer == null) orb.SetMode(Mode.Listen);
                PumpTools();
                return;
            }
            var c = calls.Dequeue();
            if (cancelledIds.Contains(c.Id)) { Next(); return; }
            Log.Write($"tool: {c.Name} {c.Args.ToJsonString()}");
            var sw = Stopwatch.StartNew();
            Run(c, output =>
            {
                var s = output.ToJsonString();
                Log.Write($"tool: {c.Name} → {(s.Length > 300 ? s[..300] : s)} [{sw.ElapsedMilliseconds} ms]");
                if (!cancelledIds.Contains(c.Id)) results.Add(new JsonObject { ["id"] = c.Id, ["name"] = c.Name, ["response"] = output });
                if (output.ContainsKey("error") || output.ContainsKey("ambiguous")) ownerAsked = true;   // may explain or ask aloud
                Next();
            });
        }
        Next();
    }

    void Background(Func<JsonObject> work, Action<JsonObject> done) =>
        Task.Run(() => { try { return work(); } catch (Exception e) { return new JsonObject { ["error"] = e.Message }; } })
            .ContinueWith(t => ui.BeginInvoke(() => done(t.Result)));

    void Run(ToolCall c, Action<JsonObject> done)
    {
        switch (c.Name)
        {
            case "open_app":
            {
                var name = c.Arg("name");
                Thinking(L("Открываю", "Ашудамын", "Opening") + " " + name);
                Background(() => Tools.OpenApp(name), done);
                break;
            }
            case "open_chat":
            {
                string app = c.Arg("app", "WhatsApp"), name = c.Arg("name");
                Thinking(L("Открываю чат", "Чатты ашудамын", "Opening chat") + ": " + name, app);
                noSend = false;
                Background(() => Tools.OpenChat(app, name), done);
                break;
            }
            case "insert_text":
            {
                var text = c.Arg("text");
                bool replace = c.Flag("replace");
                Thinking(L("Вставляю текст", "Мәтін қоюдамын", "Inserting text"), text);
                Background(() =>
                {
                    // The cursor must be in a text field, otherwise the text goes somewhere else.
                    if (Tools.TextTargetProblem() is { } why) return new JsonObject { ["error"] = $"Not inserted: {why}. Ask the user where to put it." };
                    var front = Tools.ForegroundApp();
                    Tools.Paste(text, selectAll: replace);
                    return new JsonObject { ["result"] = "inserted into " + front, ["app"] = front };
                }, r =>
                {
                    if (r.ContainsKey("result")) composed = (r["app"]?.GetValue<string>() ?? "", DateTime.Now);
                    r.Remove("app");
                    done(r);
                });
                break;
            }
            case "open_url":
            {
                var u = c.Arg("url");
                Thinking(L("Открываю", "Ашудамын", "Opening"), u);
                done(Tools.OpenUrl(u));
                break;
            }
            case "do_task":
                Log.Write("do_task: " + c.Arg("goal"));
                done(new JsonObject { ["error"] = "do_task is not supported in Jarvis for Windows yet (beta). Tell the user so in one short sentence." });
                break;
            case "remember":
            {
                var fact = c.Arg("fact");
                done(Store.Remember(fact) ? new JsonObject { ["result"] = "remembered" } : new JsonObject { ["error"] = "could not remember" });
                break;
            }
            case "send_message":
            {
                var app = Names.Norm(c.Arg("app"));
                if (noSend) { done(new JsonObject { ["error"] = "The user said not to send. Wait for the command “send”." }); return; }
                if (composed is not { } cp || (DateTime.Now - cp.At).TotalMinutes > 10 || app.Length == 0 || !(cp.App.Contains(app) || app.Contains(cp.App.Replace("root", "").Trim())))
                {
                    Log.Write($"send: refused, nothing composed in {app}");
                    done(new JsonObject { ["error"] = $"Nothing to send: you did not type text in {app} in the last 10 minutes. Ask the user what to send and to whom." });
                    return;
                }
                StartSend(c.Arg("app"), c.Arg("recipient"), c.Arg("text"), done);
                break;
            }
            case "stop_listening":
                done(new JsonObject { ["result"] = "ok" });
                var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
                t.Tick += (_, _) => { t.Stop(); StopVoice("by command"); };
                t.Start();
                break;
            default:
                done(new JsonObject { ["error"] = "no such tool" });
                break;
        }
    }

    // Amber "Sending" line for 3 seconds: Esc, a click on the orb or Ctrl+Alt+J cancel it.
    void StartSend(string app, string to, string text, Action<JsonObject> done)
    {
        if (sendTimer != null) FinishSend(cancelled: true);
        sendDone = done;
        sendCount = (int)Shared.Num("sendCountdownSec", 3);
        orb.SetMode(Mode.Send);
        string body = text.Length == 0 ? "" : $"«{(text.Length > 60 ? text[..60] : text)}» · ";
        string Title() => L("Отправка", "Жіберу", "Sending") + $": {to} · {sendCount}";
        Caption(Title(), body + L("Esc — отменить", "Esc — болдырмау", "Esc to cancel"));
        EscHotkey(true);
        sendTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        sendTimer.Tick += (_, _) =>
        {
            sendCount--;
            if (sendCount > 0) { orbWin.Caption(Title(), body + L("Esc — отменить", "Esc — болдырмау", "Esc to cancel")); return; }
            sendTimer?.Stop();
            sendTimer = null;
            EscHotkey(false);
            Background(() => Tools.PressReturn(app), r =>
            {
                Log.Write($"send: {app} → {to}: {r.ToJsonString()}");
                if (r.ContainsKey("result")) composed = null;
                var cb = sendDone;
                sendDone = null;
                orb.SetMode(active ? Mode.Listen : Mode.Idle);
                cb?.Invoke(r);
            });
        };
        sendTimer.Start();
    }

    void FinishSend(bool cancelled)
    {
        sendTimer?.Stop();
        sendTimer = null;
        EscHotkey(false);
        var cb = sendDone;
        sendDone = null;
        Log.Write("send: cancelled");
        if (active) { orb.SetMode(Mode.Listen); Caption(L("Отправка отменена", "Жіберу тоқтатылды", "Sending cancelled"), ""); }
        else orb.SetMode(Mode.Idle);
        cb?.Invoke(new JsonObject { ["result"] = "cancelled", ["note"] = "The user cancelled sending. Do nothing and stay silent." });
    }
}
