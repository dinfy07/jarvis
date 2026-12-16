// The orb at the top centre of the screen: a transparent, click-through, always-on-top window drawn with SkiaSharp,
// plus a small invisible window over the orb that catches clicks without taking focus.
using System;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using SkiaSharp;

namespace Jarvis.Win;

sealed class OrbWindow : Window
{
    public const double W = 380, H = 200;
    public readonly Orb Orb = new();
    readonly Image image = new();
    readonly TextBlock title = new(), sub = new();
    readonly DispatcherTimer timer = new(DispatcherPriority.Render);
    readonly Stopwatch clock = Stopwatch.StartNew();
    double last;
    WriteableBitmap? bmp;
    double scale = 1;
    public readonly HitWindow Hit = new();
    public bool HideIdle;
    public Func<bool> Active = () => false;

    public OrbWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        ResizeMode = ResizeMode.NoResize;
        Width = W; Height = H;
        Title = "Jarvis";
        var grid = new Grid { IsHitTestVisible = false };
        grid.Children.Add(image);
        var shadow = new DropShadowEffect { Color = Colors.Black, BlurRadius = 6, ShadowDepth = 0, Opacity = 0.9 };
        foreach (var t in new[] { title, sub })
        {
            t.HorizontalAlignment = HorizontalAlignment.Center;
            t.VerticalAlignment = VerticalAlignment.Top;
            t.TextTrimming = TextTrimming.CharacterEllipsis;
            t.MaxWidth = W - 16;
            t.Effect = shadow;
            t.FontFamily = new FontFamily("Segoe UI");
            grid.Children.Add(t);
        }
        title.FontSize = 13; title.FontWeight = FontWeights.SemiBold;
        sub.FontSize = 12; sub.Foreground = new SolidColorBrush(Color.FromArgb(217, 255, 255, 255));
        Content = grid;
        SourceInitialized += (_, _) =>
        {
            var h = new WindowInteropHelper(this).Handle;
            Native.AddExStyle(h, Native.WS_EX_TRANSPARENT | Native.WS_EX_LAYERED | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE);
        };
        timer.Tick += (_, _) => Frame();
        Orb.ModeChanged += _ => Dispatcher.BeginInvoke(Layout);
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += (_, _) => Dispatcher.BeginInvoke(Layout);
    }

    public void Begin()
    {
        Layout();
        Show();
        Hit.Show();
        timer.Interval = TimeSpan.FromMilliseconds(16);
        timer.Start();
    }

    public void Caption(string t, string s)
    {
        title.Text = t;
        sub.Text = s;
    }

    public void CaptionColor(Color c) => title.Foreground = new SolidColorBrush(c);
    public void SubText(string s) => sub.Text = s;
    public string TitleText => title.Text;

    public void Layout()
    {
        var wa = SystemParameters.WorkArea;
        Left = wa.Left + (wa.Width - W) / 2;
        Top = wa.Top;
        bool small = Orb.Mode == Mode.Idle && !Orb.Demo;
        double R = small ? 15 : 46;
        double cTop = small ? 5 + R : 14 + R;
        Orb.TargetRadiusPt = (float)R;
        Orb.TargetCenterTopPt = (float)cTop;
        double labelTop = cTop + R * 1.22 + 4;
        title.Margin = new Thickness(0, labelTop, 0, 0);
        sub.Margin = new Thickness(0, labelTop + 18, 0, 0);
        double hr = R * 1.1;
        Hit.Width = Hit.Height = hr * 2;
        Hit.Left = Left + W / 2 - hr;
        Hit.Top = Top + cTop - hr;
        timer.Interval = TimeSpan.FromMilliseconds(Orb.Mode == Mode.Idle ? 33 : 16);   // save battery when idle
        bool hidden = HideIdle && Orb.Mode == Mode.Idle && !Orb.Demo && !Active();
        Visibility = hidden ? Visibility.Hidden : Visibility.Visible;
        Hit.Visibility = Visibility;
        Topmost = false; Topmost = true;   // stay above windows that became topmost later
        Hit.Topmost = false; Hit.Topmost = true;
    }

    void Frame()
    {
        double now = clock.Elapsed.TotalSeconds;
        Orb.Step((float)(now - last));
        last = now;
        if (Visibility != Visibility.Visible) return;
        var dpi = VisualTreeHelper.GetDpi(this);
        if (bmp == null || Math.Abs(dpi.DpiScaleX - scale) > 0.01)
        {
            scale = dpi.DpiScaleX;
            bmp = new WriteableBitmap((int)(W * scale), (int)(H * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32, null);
            image.Source = bmp;
        }
        bmp.Lock();
        try
        {
            var info = new SKImageInfo(bmp.PixelWidth, bmp.PixelHeight, SKColorType.Bgra8888, SKAlphaType.Premul);
            using var surface = SKSurface.Create(info, bmp.BackBuffer, bmp.BackBufferStride);
            Orb.Render(surface.Canvas, bmp.PixelWidth, bmp.PixelHeight, (float)scale);
            surface.Canvas.Flush();
            bmp.AddDirtyRect(new Int32Rect(0, 0, bmp.PixelWidth, bmp.PixelHeight));
        }
        finally { bmp.Unlock(); }
    }
}

// Invisible circle over the orb: takes the click without taking focus from the current window.
sealed class HitWindow : Window
{
    public event Action? Clicked;

    public HitWindow()
    {
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        ResizeMode = ResizeMode.NoResize;
        Width = Height = 40;
        Content = new Ellipse { Fill = new SolidColorBrush(Color.FromArgb(3, 255, 255, 255)) };   // almost invisible, but clickable
        Cursor = System.Windows.Input.Cursors.Hand;
        SourceInitialized += (_, _) =>
            Native.AddExStyle(new WindowInteropHelper(this).Handle, Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE);
        MouseLeftButtonDown += (_, e) => { e.Handled = true; Clicked?.Invoke(); };
    }
}
