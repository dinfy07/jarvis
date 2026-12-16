// Jarvis tools on Windows: open apps, sites and chats, insert text, press Enter to send. Called off the UI thread.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Windows.Automation;
using static Jarvis.Text;

namespace Jarvis.Win;

static class Tools
{
    public static System.Windows.Threading.Dispatcher Ui = System.Windows.Threading.Dispatcher.CurrentDispatcher;

    static JsonObject Ok(string r) => new() { ["result"] = r };
    static JsonObject Err(string e) => new() { ["error"] = e };

    // ---------- Apps ----------

    // Start menu apps (name → AppID), read once in the background: classic and Store apps alike.
    static List<(string Name, string Id)> startApps = new();
    static readonly ManualResetEventSlim startAppsReady = new(false);

    public static void LoadStartApps()
    {
        try
        {
            var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -NonInteractive -Command \"[Console]::OutputEncoding=[Text.Encoding]::UTF8; Get-StartApps | Select-Object Name,AppID | ConvertTo-Json -Compress\"")
            {
                RedirectStandardOutput = true, UseShellExecute = false, CreateNoWindow = true, StandardOutputEncoding = System.Text.Encoding.UTF8,
            };
            using var p = Process.Start(psi)!;
            var json = p.StandardOutput.ReadToEnd();
            p.WaitForExit(15000);
            var list = new List<(string, string)>();
            var node = JsonNode.Parse(json);
            IEnumerable<JsonNode?> items = node is JsonArray a ? a : new[] { node };
            foreach (var it in items)
                if (it?["Name"]?.GetValue<string>() is { } n && it["AppID"]?.GetValue<string>() is { } id) list.Add((n, id));
            startApps = list;
            Log.Write($"apps: {list.Count} in Start menu");
        }
        catch (Exception e) { Log.Write("apps: Get-StartApps failed " + e.Message); }
        finally { startAppsReady.Set(); }
    }

    // App names in any language: «калькулятор», «ватсап», «телега», «есептегіш».
    static readonly Dictionary<string, string> Aliases = new()
    {
        ["ватсап"] = "WhatsApp", ["вотсап"] = "WhatsApp", ["уатсап"] = "WhatsApp", ["вацап"] = "WhatsApp",
        ["телеграм"] = "Telegram", ["телега"] = "Telegram", ["телеграмм"] = "Telegram",
        ["калькулятор"] = "Calculator", ["есептегіш"] = "Calculator", ["блокнот"] = "Notepad", ["пейнт"] = "Paint", ["паинт"] = "Paint",
        ["хром"] = "Google Chrome", ["эдж"] = "Microsoft Edge", ["едж"] = "Microsoft Edge", ["яндекс"] = "Yandex", ["яндекс браузер"] = "Yandex",
        ["ворд"] = "Word", ["эксель"] = "Excel", ["поверпоинт"] = "PowerPoint", ["пауэрпоинт"] = "PowerPoint",
        ["проводник"] = "File Explorer", ["настройки"] = "Settings", ["параметры"] = "Settings", ["баптаулар"] = "Settings",
        ["терминал"] = "Terminal", ["почта"] = "Mail", ["outlook"] = "Outlook", ["аутлук"] = "Outlook", ["заметки"] = "Sticky Notes",
    };

    public static (string Name, string Id)? ResolveApp(string raw)
    {
        startAppsReady.Wait(TimeSpan.FromSeconds(20));
        var wants = new List<string> { Names.Norm(raw) };
        if (Aliases.TryGetValue(Names.Norm(raw), out var a)) wants.Add(Names.Norm(a));
        (string, string)? best = null; int bestScore = 0;
        foreach (var (name, id) in startApps)
        {
            var n = Names.Norm(name);
            foreach (var want in wants)
            {
                if (want.Length == 0) continue;
                int score = n == want ? 3 : n.StartsWith(want) ? 2 : n.Contains(want) && want.Length > 3 ? 1 : 0;
                if (score > bestScore || (score == bestScore && score > 0 && best is { } b && name.Length < b.Item1.Length)) { best = (name, id); bestScore = score; }
            }
        }
        return best;
    }

    public static JsonObject OpenApp(string name)
    {
        if (string.IsNullOrWhiteSpace(name)) return Err("no app name");
        if (ResolveApp(name) is { } app)
        {
            try
            {
                Process.Start(new ProcessStartInfo("explorer.exe", "shell:AppsFolder\\" + app.Id) { UseShellExecute = true });
                return Ok($"opened: {app.Name}");
            }
            catch (Exception e) { Log.Write("open_app: " + e.Message); }
        }
        try { Process.Start(new ProcessStartInfo(name) { UseShellExecute = true }); return Ok($"opened: {name}"); }
        catch { return Err($"App “{name}” not found"); }
    }

    public static JsonObject OpenUrl(string u)
    {
        if (!u.Contains("://")) u = "https://" + u;
        if (!Uri.TryCreate(u, UriKind.Absolute, out var url) || (url.Scheme != "http" && url.Scheme != "https")) return Err("an http(s) link is needed");
        try { Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true }); return Ok("opened"); }
        catch (Exception e) { return Err(e.Message); }
    }

    // ---------- Text ----------

    static readonly ControlType[] NotText =
    {
        ControlType.Button, ControlType.List, ControlType.ListItem, ControlType.Menu, ControlType.MenuItem, ControlType.MenuBar,
        ControlType.Tree, ControlType.TreeItem, ControlType.Tab, ControlType.TabItem, ControlType.Hyperlink, ControlType.Image,
        ControlType.ScrollBar, ControlType.TitleBar, ControlType.ToolBar, ControlType.CheckBox, ControlType.RadioButton, ControlType.Slider,
    };

    public static AutomationElement? Focused()
    {
        try { return AutomationElement.FocusedElement; } catch { return null; }
    }

    static string Describe(AutomationElement? e)
    {
        try { return e == null ? "no focus" : $"{e.Current.ControlType.ProgrammaticName.Replace("ControlType.", "")} “{Short(e.Current.Name, 30)}”"; }
        catch { return "?"; }
    }

    static string Short(string s, int n) => s.Length > n ? s[..n] : s;

    // Can text go where the cursor is? Returns null when yes, otherwise the reason.
    public static string? TextTargetProblem()
    {
        var e = Focused();
        if (e == null) return "nothing has keyboard focus";
        try
        {
            if (e.Current.ProcessId == Environment.ProcessId) return "the cursor is in Jarvis’s own window";
            if (NotText.Contains(e.Current.ControlType)) return $"the cursor is not in a text field ({Describe(e)})";
        }
        catch { }
        return null;
    }

    public static string ForegroundApp()
    {
        try { return Names.Norm(Process.GetProcessById(Native.ForegroundPid()).ProcessName); } catch { return ""; }
    }

    // Paste through the clipboard; the old clipboard text comes back a second later.
    public static void Paste(string text, bool selectAll = false)
    {
        string? old = null;
        Ui.Invoke(() =>
        {
            try { if (System.Windows.Clipboard.ContainsText()) old = System.Windows.Clipboard.GetText(); } catch { }
            try { System.Windows.Clipboard.SetDataObject(text, true); } catch (Exception e) { Log.Write("clipboard: " + e.Message); }
        });
        Thread.Sleep(40);
        if (selectAll) { Native.Press('A', Native.VK_CONTROL); Thread.Sleep(40); }
        Native.Press('V', Native.VK_CONTROL);
        var restore = old;
        _ = System.Threading.Tasks.Task.Delay(1000).ContinueWith(_ => Ui.BeginInvoke(() =>
        {
            try
            {
                if (System.Windows.Clipboard.ContainsText() && System.Windows.Clipboard.GetText() == text)
                {
                    if (restore != null) System.Windows.Clipboard.SetDataObject(restore, true); else System.Windows.Clipboard.Clear();
                }
            }
            catch { }
        }));
    }

    // ---------- Messengers ----------

    static string[] ProcessNames(string app) => app.ToLowerInvariant().Contains("telegram") ? new[] { "telegram" } : new[] { "whatsapp", "whatsapp.root" };

    static Process? FindMessenger(string app)
    {
        var names = ProcessNames(app);
        return Process.GetProcesses()
            .Where(p => { try { return names.Contains(p.ProcessName.ToLowerInvariant()) && p.MainWindowHandle != IntPtr.Zero; } catch { return false; } })
            .FirstOrDefault();
    }

    static bool IsForeground(string app)
    {
        try { return ProcessNames(app).Contains(Process.GetProcessById(Native.ForegroundPid()).ProcessName.ToLowerInvariant()); } catch { return false; }
    }

    // Open or switch to the messenger and wait until it is in front.
    static IntPtr Activate(string app)
    {
        var p = FindMessenger(app);
        if (p == null)
        {
            OpenApp(app);
            for (int i = 0; i < 50 && p == null; i++) { Thread.Sleep(200); p = FindMessenger(app); }
            if (p == null) return IntPtr.Zero;
            Thread.Sleep(800);
        }
        var h = p.MainWindowHandle;
        for (int i = 0; i < 8 && !IsForeground(app); i++) { Native.BringToFront(h); Thread.Sleep(150); }
        return IsForeground(app) ? Native.GetForegroundWindow() : IntPtr.Zero;
    }

    static readonly string[] SearchWords = { "search", "поиск", "іздеу", "найти" };
    static readonly string[] ComposerWords = { "message", "сообщени", "хабар", "написать", "type", "введите" };

    static AutomationElement? FindEdit(AutomationElement win, string[] words)
    {
        try
        {
            var edits = win.FindAll(TreeScope.Descendants, new OrCondition(
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Edit),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Document)));
            foreach (AutomationElement e in edits)
            {
                var label = (e.Current.Name + " " + e.Current.HelpText).ToLowerInvariant();
                if (words.Any(label.Contains)) return e;
            }
        }
        catch (Exception ex) { Log.Write("uia: " + ex.Message); }
        return null;
    }

    static string RowName(string n) => n.Split(',', '\n')[0].Trim();

    // Chat rows matching the query, in the left column of the window.
    static List<(AutomationElement El, string Name)> Rows(AutomationElement win, string query)
    {
        var o = new List<(AutomationElement, string)>();
        try
        {
            var wr = win.Current.BoundingRectangle;
            var items = win.FindAll(TreeScope.Descendants, new OrCondition(
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.ListItem),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.DataItem),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TreeItem),
                new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Button)));
            foreach (AutomationElement e in items)
            {
                var r = e.Current.BoundingRectangle;
                if (r.IsEmpty || r.Width < 150 || r.Height < 30) continue;
                if (wr.Width > 600 && r.Left + r.Width / 2 > wr.Left + wr.Width * 0.45) continue;
                var n = RowName(e.Current.Name);
                if (n.Length == 0 || n.Length > 60) continue;
                if (Names.StartsWord(n, query)) o.Add((e, n));
            }
        }
        catch (Exception ex) { Log.Write("uia rows: " + ex.Message); }
        return o;
    }

    static bool OpenRow(AutomationElement e)
    {
        try
        {
            if (e.TryGetCurrentPattern(InvokePattern.Pattern, out var ip)) { ((InvokePattern)ip).Invoke(); return true; }
            if (e.TryGetCurrentPattern(SelectionItemPattern.Pattern, out var sp)) { ((SelectionItemPattern)sp).Select(); return true; }
            var r = e.Current.BoundingRectangle;
            if (!r.IsEmpty) { Mouse.Click((int)(r.Left + r.Width / 2), (int)(r.Top + r.Height / 2)); return true; }
        }
        catch (Exception ex) { Log.Write("uia open: " + ex.Message); }
        return false;
    }

    static (string Query, string[] Names)? lastAmbiguous;
    static readonly Dictionary<string, string> chatAliases = LoadAliases();
    static Dictionary<string, string> LoadAliases()
    {
        try { return JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(Path.Combine(AppInfo.DataDir, "chat-aliases.json"))) ?? new(); }
        catch { return new(); }
    }
    static void SaveAlias(string spoken, string chat)
    {
        chatAliases[Names.Norm(spoken)] = chat;
        chatAliases["#" + Names.Phonetic(spoken)] = chat;
        try { File.WriteAllText(Path.Combine(AppInfo.DataDir, "chat-aliases.json"), JsonSerializer.Serialize(chatAliases)); } catch { }
    }

    static readonly List<string> seenChats = new();

    // Beta: opens a chat through UI Automation (search field, result row, message field). Never guesses a chat blindly.
    public static JsonObject OpenChat(string app, string rawQuery)
    {
        bool isTG = app.ToLowerInvariant().Contains("telegram");
        if (!isTG && !app.ToLowerInvariant().Contains("whatsapp")) return Err("open_chat supports WhatsApp and Telegram");
        var appKey = isTG ? "Telegram" : "WhatsApp";
        var raw = rawQuery.Trim();
        if (lastAmbiguous is { } amb && amb.Names.FirstOrDefault(n => Names.Norm(n) == Names.Norm(raw)) is { } chosen)
        {
            SaveAlias(amb.Query, chosen);
            lastAmbiguous = null;
        }
        var query = chatAliases.TryGetValue(Names.Norm(raw), out var al) || chatAliases.TryGetValue("#" + Names.Phonetic(raw), out al) ? al : raw;

        var hwnd = Activate(appKey);
        if (hwnd == IntPtr.Zero) return Err($"{appKey} did not open or did not come to the front");
        AutomationElement win;
        try { win = AutomationElement.FromHandle(hwnd); } catch (Exception e) { return Err($"{appKey} window is not readable: {e.Message}"); }

        var term = Names.SearchTerm(query, seenChats);
        var field = FindEdit(win, SearchWords);
        if (field != null)
        {
            try { field.SetFocus(); } catch { }
            Thread.Sleep(150);
        }
        else
        {
            // No search field visible: the messenger's own shortcut.
            if (isTG) { Native.Press(Native.VK_ESCAPE); Thread.Sleep(120); Native.Press(Native.VK_ESCAPE); }
            else Native.Press('F', Native.VK_CONTROL);
            Thread.Sleep(300);
        }
        Paste(term, selectAll: true);
        List<(AutomationElement El, string Name)> found = new();
        for (int i = 0; i < 12 && found.Count == 0; i++) { Thread.Sleep(150); found = Rows(win, term); }
        if (found.Count == 0 && term != query) { Paste(query, selectAll: true); for (int i = 0; i < 8 && found.Count == 0; i++) { Thread.Sleep(150); found = Rows(win, query); } }
        foreach (var f in found) if (!seenChats.Contains(f.Name)) seenChats.Add(f.Name);
        Log.Write($"chat: {appKey} «{term}» → {string.Join("; ", found.Select(f => f.Name).Take(8))}");
        var pick = Names.Pick(query, found.Select(f => f.Name).ToList());
        if (pick.Kind == Names.PickKind.None)
        {
            Native.Press(Native.VK_ESCAPE);
            return Err($"Chat “{raw}” not found. Ask the user how the contact is named, or to open the chat by hand and then dictate.");
        }
        if (pick.Kind == Names.PickKind.Ambiguous)
        {
            lastAmbiguous = (raw, pick.Options.ToArray());
            return new JsonObject
            {
                ["ambiguous"] = new JsonArray(pick.Options.Select(n => (JsonNode)JsonValue.Create(n)!).ToArray()),
                ["note"] = "Ask the user briefly which of these chats they mean, then call open_chat with the exact name from the list.",
            };
        }
        var (el, chatName) = found[pick.Index];
        if (!OpenRow(el)) return Err($"could not open chat “{chatName}”");
        bool focused = false;
        for (int i = 0; i < 8 && !focused; i++)
        {
            Thread.Sleep(150);
            var c = FindEdit(win, ComposerWords);
            if (c != null) { try { c.SetFocus(); focused = true; } catch { } }
        }
        Log.Write($"chat: opened «{chatName}» in {appKey}, message field {(focused ? "focused" : "not found")}");
        return new JsonObject
        {
            ["opened"] = chatName, ["composerFocused"] = focused,
            ["next"] = "To write the text call insert_text. Do not send without the command “send”.",
        };
    }

    // Bring the messenger forward and press Enter, only if it is really in front and the message field has text.
    public static JsonObject PressReturn(string app)
    {
        var p = FindMessenger(app);
        if (p == null) return Err($"{app} is not running");
        for (int i = 0; i < 6 && !IsForeground(app); i++) { Native.BringToFront(p.MainWindowHandle); Thread.Sleep(200); }
        if (!IsForeground(app)) return Err($"{app} did not come to the front, not sent. The text is still in the field: do not insert it again.");
        var e = Focused();
        try
        {
            if (e != null && NotText.Contains(e.Current.ControlType)) return Err("The message field is not focused, not sent.");
            if (e != null && e.TryGetCurrentPattern(ValuePattern.Pattern, out var vp) && string.IsNullOrWhiteSpace(((ValuePattern)vp).Current.Value))
                return Err("The message field is empty, not sent.");
        }
        catch { }
        Native.Press(Native.VK_RETURN);
        return Ok("sent");
    }
}
