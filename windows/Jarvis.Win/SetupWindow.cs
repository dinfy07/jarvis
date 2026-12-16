// First launch: a greeting in three languages, the Gemini key step and the microphone / hotkey step.
// The same window opens later from the tray menu to change or delete the key.
using System;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using static Jarvis.Text;

namespace Jarvis.Win;

sealed class SetupWindow : Window
{
    public enum Step { Key, Permissions }
    public event Action? KeyChanged;
    public event Action? Finished;
    readonly StackPanel stack = new() { Margin = new Thickness(28, 22, 28, 22) };
    PasswordBox? keyField;
    TextBlock? status;
    Button? checkButton;
    bool firstRun;
    Step step;

    static readonly Brush Bg = new SolidColorBrush(Color.FromRgb(16, 18, 28));
    static readonly Brush Fg = new SolidColorBrush(Color.FromRgb(236, 240, 248));
    static readonly Brush Dim = new SolidColorBrush(Color.FromRgb(160, 170, 190));
    static readonly Brush Accent = new SolidColorBrush(Color.FromRgb(90, 200, 255));
    static readonly Brush Red = new SolidColorBrush(Color.FromRgb(255, 120, 100));
    static readonly Brush Green = new SolidColorBrush(Color.FromRgb(120, 230, 170));

    public SetupWindow()
    {
        Width = 560;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Bg;
        Foreground = Fg;
        FontFamily = new FontFamily("Segoe UI");
        FontSize = 14;
        Content = stack;
        Closing += (_, e) => { e.Cancel = true; Hide(); Finished?.Invoke(); };   // reused: the tray opens it again
        try { Icon = System.Windows.Media.Imaging.BitmapFrame.Create(new Uri("pack://application:,,,/jarvis.ico")); } catch { }
    }

    public void Open(Step s, bool first = false)
    {
        firstRun = first;
        Build(s);
        if (!IsVisible) Show();
        Activate();
        Topmost = true; Topmost = false;
        if (s == Step.Key) keyField?.Focus();
    }

    void Build(Step s)
    {
        step = s;
        stack.Children.Clear();
        Title = s == Step.Key ? L("Джарвис — ключ Gemini", "Джарвис — Gemini кілті", "Jarvis — Gemini key")
                              : L("Джарвис — настройка", "Джарвис — баптау", "Jarvis — setup");
        if (firstRun) Banner();
        if (s == Step.Key) BuildKey(); else BuildPermissions();
    }

    // «Сәлем! Қош келдіңіз» / «Привет! Добро пожаловать» / «Hi! Welcome»
    void Banner()
    {
        var b = new Border
        {
            CornerRadius = new CornerRadius(18), Padding = new Thickness(20, 14, 20, 14), Margin = new Thickness(0, 0, 0, 18),
            Background = new SolidColorBrush(Color.FromRgb(10, 12, 20)), BorderBrush = new SolidColorBrush(Color.FromArgb(115, 90, 190, 255)), BorderThickness = new Thickness(1),
        };
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var orb = new System.Windows.Shapes.Ellipse
        {
            Width = 44, Height = 44, Margin = new Thickness(0, 0, 18, 0), VerticalAlignment = VerticalAlignment.Center,
            Fill = new RadialGradientBrush(new GradientStopCollection
            {
                new(Color.FromRgb(190, 242, 255), 0), new(Color.FromRgb(51, 140, 255), 0.55), new(Color.FromArgb(0, 90, 51, 230), 1),
            }),
        };
        row.Children.Add(orb);
        var lines = new StackPanel();
        string[] t = { "Сәлем! Қош келдіңіз", "Привет! Добро пожаловать", "Hi! Welcome" };
        for (int i = 0; i < t.Length; i++)
            lines.Children.Add(new TextBlock { Text = t[i], FontSize = i == 0 ? 21 : 17, FontWeight = i == 0 ? FontWeights.Bold : FontWeights.SemiBold, Foreground = i == 0 ? Brushes.White : Dim });
        row.Children.Add(lines);
        b.Child = row;
        stack.Children.Add(b);
    }

    TextBlock Heading(string s) => new() { Text = s, FontSize = 20, FontWeight = FontWeights.Bold, Margin = new Thickness(0, 0, 0, 10) };
    TextBlock Para(string s, Brush? c = null) => new() { Text = s, TextWrapping = TextWrapping.Wrap, Foreground = c ?? Fg, Margin = new Thickness(0, 0, 0, 10) };
    Button Btn(string s, Action a, bool primary = false)
    {
        var b = new Button { Content = s, Padding = new Thickness(16, 7, 16, 7), Margin = new Thickness(0, 0, 10, 0), MinWidth = 90 };
        if (primary) { b.Background = Accent; b.Foreground = Brushes.Black; b.FontWeight = FontWeights.SemiBold; }
        b.Click += (_, _) => a();
        return b;
    }

    void BuildKey()
    {
        bool has = KeyStore.Read() != null;
        stack.Children.Add(Heading(has ? L("Ключ Gemini сохранён", "Gemini кілті сақталған", "Gemini key is saved")
                                       : L("Подключите Gemini", "Gemini-ді қосыңыз", "Connect Gemini")));
        stack.Children.Add(Para(L(
            "Джарвису нужен ваш личный ключ Gemini API. Его можно получить бесплатно: откройте Google AI Studio, войдите в Google-аккаунт, нажмите «Create API key» и вставьте ключ сюда (Ctrl+V).",
            "Джарвиске жеке Gemini API кілті керек. Оны тегін алуға болады: Google AI Studio-ны ашып, Google аккаунтқа кіріңіз, «Create API key» батырмасын басып, кілтті осында қойыңыз (Ctrl+V).",
            "Jarvis needs your own Gemini API key. It is free: open Google AI Studio, sign in with Google, click “Create API key” and paste the key here (Ctrl+V).")));
        var link = new Hyperlink(new Run(L("Получить ключ в Google AI Studio ↗", "Google AI Studio-да кілт алу ↗", "Get a key in Google AI Studio ↗"))) { Foreground = Accent };
        link.Click += (_, _) => OpenUrl(AppInfo.KeyPage);
        stack.Children.Add(new TextBlock(link) { Margin = new Thickness(0, 0, 0, 12), FontWeight = FontWeights.SemiBold });
        keyField = new PasswordBox { FontFamily = new FontFamily("Consolas"), FontSize = 14, Padding = new Thickness(6), Margin = new Thickness(0, 0, 0, 4) };
        keyField.KeyDown += (_, e) => { if (e.Key == Key.Enter) _ = CheckKey(); };
        stack.Children.Add(keyField);
        stack.Children.Add(new TextBlock
        {
            Text = has ? L("Новый ключ — чтобы заменить", "Жаңа кілт — ауыстыру үшін", "A new key replaces the old one") : "AIza…",
            Foreground = Dim, FontSize = 12, Margin = new Thickness(2, 0, 0, 10),
        });
        status = Para("", Dim);
        stack.Children.Add(status);
        stack.Children.Add(Para(L(
            "Ключ хранится только в диспетчере учётных данных Windows на этом компьютере и уходит только в Google.",
            "Кілт тек осы компьютердегі Windows тіркелгі деректері менеджерінде сақталады және тек Google-ға жіберіледі.",
            "The key is stored only in Windows Credential Manager on this PC and is sent only to Google."), Dim));
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 6, 0, 0) };
        checkButton = Btn(L("Проверить и сохранить", "Тексеріп, сақтау", "Check and save"), () => _ = CheckKey(), true);
        row.Children.Add(checkButton);
        row.Children.Add(Btn(has ? L("Закрыть", "Жабу", "Close") : L("Позже", "Кейін", "Later"), Close));
        if (has) row.Children.Add(Btn(L("Удалить ключ", "Кілтті жою", "Delete key"), DeleteKey));
        stack.Children.Add(row);
    }

    void Say(string s, Brush c) { if (status != null) { status.Text = s; status.Foreground = c; } }

    async Task CheckKey()
    {
        var k = keyField?.Password.Trim() ?? "";
        if (k.Length == 0) { Say(L("Вставьте ключ в поле выше.", "Кілтті жоғарыдағы өріске қойыңыз.", "Paste the key into the field above."), Red); return; }
        if (checkButton != null) checkButton.IsEnabled = false;
        Say(L("Проверяю ключ…", "Кілтті тексерудемін…", "Checking the key…"), Dim);
        var r = await KeyCheck.CheckAsync(k);
        if (checkButton != null) checkButton.IsEnabled = true;
        Log.Write($"key check: {r.Kind}");
        if (!r.IsOK) { Say(r.Message, Red); return; }
        if (!KeyStore.Save(k)) { Say(L("Не удалось сохранить ключ в диспетчер учётных данных.", "Кілтті тіркелгі деректері менеджеріне сақтау мүмкін болмады.", "Could not save the key to Credential Manager."), Red); return; }
        if (keyField != null) keyField.Password = "";
        KeyChanged?.Invoke();
        Say(r.Message, Green);
        await Task.Delay(700);
        Build(Step.Permissions);
    }

    void DeleteKey()
    {
        var a = MessageBox.Show(this,
            L("Джарвис перестанет работать, пока вы не добавите ключ снова.", "Кілтті қайта қоспайынша Джарвис жұмыс істемейді.", "Jarvis will stop working until you add a key again."),
            L("Удалить ключ Gemini?", "Gemini кілтін жою керек пе?", "Delete the Gemini key?"), MessageBoxButton.OKCancel, MessageBoxImage.Warning, MessageBoxResult.Cancel);
        if (a != MessageBoxResult.OK) return;
        KeyStore.Delete();
        Log.Write("key: deleted by user");
        KeyChanged?.Invoke();
        Build(Step.Key);
        Say(L("Ключ удалён.", "Кілт жойылды.", "The key was deleted."), Dim);
    }

    void BuildPermissions()
    {
        stack.Children.Add(Heading(L("Почти готово", "Дайын дерлік", "Almost done")));
        stack.Children.Add(Para(L(
            "Джарвис слушает только когда сфера активна, и отправляет в Gemini только речь.",
            "Джарвис тек шар белсенді кезде тыңдайды және Gemini-ге тек сөзді жібереді.",
            "Jarvis listens only while the orb is active and sends only speech to Gemini.")));
        var mic = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
        mic.Children.Add(new TextBlock { Text = "🎙  " + L("Микрофон: разрешите доступ приложениям", "Микрофон: қолданбаларға рұқсат беріңіз", "Microphone: allow apps to use it"), VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 12, 0) });
        mic.Children.Add(Btn(L("Открыть параметры", "Параметрлерді ашу", "Open Settings"), () => OpenUrl("ms-settings:privacy-microphone")));
        stack.Children.Add(mic);
        stack.Children.Add(Para(L(
            "В «Параметры → Конфиденциальность → Микрофон» включите «Доступ к микрофону» и «Разрешить классическим приложениям доступ к микрофону».",
            "«Параметрлер → Құпиялылық → Микрофон» бөлімінде «Микрофонға қол жеткізу» және «Классикалық қолданбаларға микрофонды пайдалануға рұқсат беру» қосқыштарын қосыңыз.",
            "In Settings → Privacy → Microphone, turn on “Microphone access” and “Let desktop apps access your microphone”."), Dim));
        var auto = new CheckBox
        {
            Content = L("Запускать вместе с Windows", "Windows-пен бірге іске қосу", "Start with Windows"), Foreground = Fg,
            IsChecked = Startup.Enabled, Margin = new Thickness(0, 4, 0, 14),
        };
        auto.Checked += (_, _) => Startup.Set(true);
        auto.Unchecked += (_, _) => Startup.Set(false);
        stack.Children.Add(auto);
        stack.Children.Add(new Border
        {
            Background = new SolidColorBrush(Color.FromRgb(24, 28, 42)), CornerRadius = new CornerRadius(10), Padding = new Thickness(14, 10, 14, 10), Margin = new Thickness(0, 0, 0, 14),
            Child = Para(L(
                "Горячая клавиша: Ctrl+Alt+J — Джарвис слушает. Ещё раз — выключить. Или кликните по сфере вверху экрана. Esc отменяет отправку сообщения.\nПопробуйте: «открой Калькулятор».",
                "Жылдам перне: Ctrl+Alt+J — Джарвис тыңдайды. Тағы бір рет — өшіру. Немесе экранның жоғарғы жағындағы шарды басыңыз. Esc хабарлама жіберуді тоқтатады.\nБайқап көріңіз: «Калькуляторды аш».",
                "Hotkey: Ctrl+Alt+J — Jarvis listens. Press again to stop. Or click the orb at the top of the screen. Esc cancels sending a message.\nTry: “open Calculator”.")),
        });
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(Btn(L("Готово", "Дайын", "Done"), Close, true));
        stack.Children.Add(row);
    }

    static void OpenUrl(string u)
    {
        try { Process.Start(new ProcessStartInfo(u) { UseShellExecute = true }); } catch (Exception e) { Log.Write("open: " + e.Message); }
    }
}

// Start with Windows: a shortcut in the user's Startup folder (removed by the uninstaller too).
static class Startup
{
    static string LinkPath => System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "Jarvis.lnk");
    public static bool Enabled => System.IO.File.Exists(LinkPath);

    public static void Set(bool on)
    {
        try
        {
            if (!on) { if (Enabled) System.IO.File.Delete(LinkPath); return; }
            var t = Type.GetTypeFromProgID("WScript.Shell")!;
            dynamic shell = Activator.CreateInstance(t)!;
            dynamic link = shell.CreateShortcut(LinkPath);
            link.TargetPath = Environment.ProcessPath;
            link.WorkingDirectory = AppContext.BaseDirectory;
            link.Description = "Jarvis voice assistant";
            link.Save();
        }
        catch (Exception e) { Log.Write("startup: " + e.Message); }
    }
}
