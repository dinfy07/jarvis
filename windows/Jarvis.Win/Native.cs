// Win32 calls Jarvis needs: hotkeys, keyboard input, foreground window, window styles, Credential Manager.
using System;
using System.Runtime.InteropServices;
using System.Text;

namespace Jarvis.Win;

static class Native
{
    public const int WM_HOTKEY = 0x0312;
    public const uint MOD_ALT = 0x1, MOD_CONTROL = 0x2, MOD_NOREPEAT = 0x4000;
    public const ushort VK_RETURN = 0x0D, VK_ESCAPE = 0x1B, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_DOWN = 0x28;

    [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder s, int max);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] public static extern IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] public static extern IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr v);

    public const int GWL_EXSTYLE = -20;
    public const long WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_LAYERED = 0x80000, WS_EX_NOACTIVATE = 0x08000000;

    public static void AddExStyle(IntPtr hwnd, long flags) =>
        SetWindowLongPtr(hwnd, GWL_EXSTYLE, new IntPtr(GetWindowLongPtr(hwnd, GWL_EXSTYLE).ToInt64() | flags));

    public static string WindowTitle(IntPtr h)
    {
        var sb = new StringBuilder(512);
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString();
    }

    public static int ForegroundPid()
    {
        GetWindowThreadProcessId(GetForegroundWindow(), out var pid);
        return (int)pid;
    }

    // Keyboard input
    [StructLayout(LayoutKind.Sequential)]
    struct INPUT { public uint type; public InputUnion u; }
    [StructLayout(LayoutKind.Explicit)]
    struct InputUnion { [FieldOffset(0)] public KEYBDINPUT ki; [FieldOffset(0)] public MOUSEINPUT mi; }
    [StructLayout(LayoutKind.Sequential)]
    struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Sequential)]
    struct MOUSEINPUT { public int dx; public int dy; public uint mouseData; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] inputs, int size);
    const uint INPUT_KEYBOARD = 1, KEYEVENTF_KEYUP = 0x2;

    static INPUT Key(ushort vk, bool up) => new() { type = INPUT_KEYBOARD, u = new InputUnion { ki = new KEYBDINPUT { wVk = vk, dwFlags = up ? KEYEVENTF_KEYUP : 0 } } };

    // Press a key with optional modifiers, e.g. Press('V', VK_CONTROL).
    public static void Press(ushort vk, params ushort[] mods)
    {
        var list = new System.Collections.Generic.List<INPUT>();
        foreach (var m in mods) list.Add(Key(m, false));
        list.Add(Key(vk, false));
        list.Add(Key(vk, true));
        for (int i = mods.Length - 1; i >= 0; i--) list.Add(Key(mods[i], true));
        SendInput((uint)list.Count, list.ToArray(), Marshal.SizeOf<INPUT>());
    }

    // Lets this process bring another window to the front (Windows only allows it right after input).
    public static bool BringToFront(IntPtr hwnd)
    {
        if (IsIconic(hwnd)) ShowWindow(hwnd, 9);   // SW_RESTORE
        SendInput(2, new[] { Key(VK_MENU, false), Key(VK_MENU, true) }, Marshal.SizeOf<INPUT>());
        return SetForegroundWindow(hwnd);
    }

    // Credential Manager (Generic credential, current user only).
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct CREDENTIAL
    {
        public uint Flags; public uint Type; public string TargetName; public string? Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint CredentialBlobSize; public IntPtr CredentialBlob; public uint Persist;
        public uint AttributeCount; public IntPtr Attributes; public string? TargetAlias; public string? UserName;
    }
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredWriteW(ref CREDENTIAL c, uint flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredReadW(string target, uint type, uint flags, out IntPtr c);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDeleteW(string target, uint type, uint flags);
    [DllImport("advapi32.dll")] static extern void CredFree(IntPtr p);
    const uint CRED_TYPE_GENERIC = 1, CRED_PERSIST_LOCAL_MACHINE = 2;

    public static string? CredRead(string target)
    {
        if (!CredReadW(target, CRED_TYPE_GENERIC, 0, out var p)) return null;
        try
        {
            var c = Marshal.PtrToStructure<CREDENTIAL>(p);
            if (c.CredentialBlobSize == 0) return null;
            var bytes = new byte[c.CredentialBlobSize];
            Marshal.Copy(c.CredentialBlob, bytes, 0, bytes.Length);
            return Encoding.UTF8.GetString(bytes);
        }
        finally { CredFree(p); }
    }

    public static bool CredWrite(string target, string user, string secret)
    {
        var bytes = Encoding.UTF8.GetBytes(secret);
        var blob = Marshal.AllocHGlobal(bytes.Length);
        try
        {
            Marshal.Copy(bytes, 0, blob, bytes.Length);
            var c = new CREDENTIAL
            {
                Type = CRED_TYPE_GENERIC, TargetName = target, UserName = user, Comment = "Jarvis — Gemini API key",
                CredentialBlobSize = (uint)bytes.Length, CredentialBlob = blob, Persist = CRED_PERSIST_LOCAL_MACHINE,
            };
            return CredWriteW(ref c, 0);
        }
        finally
        {
            for (int i = 0; i < bytes.Length; i++) Marshal.WriteByte(blob, i, 0);
            Marshal.FreeHGlobal(blob);
        }
    }

    public static bool CredDelete(string target) => CredDeleteW(target, CRED_TYPE_GENERIC, 0) || Marshal.GetLastWin32Error() == 1168;   // ERROR_NOT_FOUND
}

// The Gemini key lives only in Windows Credential Manager (current user).
static class KeyStore
{
    public static string? Read()
    {
        var k = Native.CredRead(Jarvis.AppInfo.CredentialTarget)?.Trim();
        return string.IsNullOrEmpty(k) ? null : k;
    }
    public static bool Save(string key) => Native.CredWrite(Jarvis.AppInfo.CredentialTarget, "gemini", key.Trim());
    public static bool Delete() => Native.CredDelete(Jarvis.AppInfo.CredentialTarget);
}

static class Mouse
{
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern void mouse_event(uint flags, uint dx, uint dy, uint data, System.IntPtr extra);
    struct POINT { public int X, Y; }

    // Click at screen pixels and put the pointer back.
    public static void Click(int x, int y)
    {
        GetCursorPos(out var old);
        SetCursorPos(x, y);
        mouse_event(0x2, 0, 0, 0, System.IntPtr.Zero);   // left down
        mouse_event(0x4, 0, 0, 0, System.IntPtr.Zero);   // left up
        System.Threading.Thread.Sleep(30);
        SetCursorPos(old.X, old.Y);
    }
}
