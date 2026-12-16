# Install Jarvis — instructions for AI agents

Goal: install Jarvis (a voice assistant for macOS and Windows) on the user's computer. Keep it short; don't read the source code.

## macOS

1. Check the system: `sw_vers -productVersion` must be 14 or higher. On Windows use the Windows section below; Linux is not supported.
2. Install (downloads the release, verifies SHA-256, installs to /Applications or ~/Applications, opens the app):
   ```bash
   curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash
   ```
   If piping to bash is not allowed: `git clone https://github.com/dinfy07/jarvis && cd jarvis && ./install.sh`.
3. Tell the user, in their language (Kazakh, Russian or English), what to do in the Jarvis window that opened:
   - get a free Gemini API key at https://aistudio.google.com/apikey (Create API key), paste it into the Jarvis window, click “Check and save”;
   - allow Microphone and Accessibility when asked (the window shows the buttons);
   - then tap the right ⌥ Option key and say a command, for example “open Calculator”.
4. Never ask the user to paste the API key into the chat, never read it from Keychain, never put it in files or commands.

Done when the installer prints “✓ Jarvis is installed”. Finished setup is visible as a small orb under the menu bar.

If something fails:
- “No ready-made release found” → the script builds from source; it needs Xcode Command Line Tools: run `xcode-select --install`, wait for it to finish, run the installer again.
- The app does not react to ⌥: Accessibility is off. Menu bar icon → “Permissions and hotkey…”.
- Log: `~/Library/Logs/Jarvis/jarvis.log` (no keys inside).
- Uninstall: `curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash -s -- --uninstall`.

## Windows (beta, not yet tested on a real PC)

1. Windows 10 1809+ or 11, 64-bit. No admin rights needed.
2. Install (downloads the release, verifies SHA-256, unpacks to `%LOCALAPPDATA%\Programs\Jarvis`, adds Start menu and startup shortcuts, opens the app):
   ```powershell
   powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/dinfy07/jarvis/main/install.ps1 | iex"
   ```
3. Tell the user, in their language, to paste a free Gemini API key from https://aistudio.google.com/apikey into the Jarvis window, click “Check and save”, allow microphone access for desktop apps if Windows asks (Settings → Privacy → Microphone), then press **Ctrl+Alt+J** and speak.
4. Never ask for the key, never read it from Credential Manager, never put it in files or commands.

Done when the installer prints “Jarvis is installed”. Log: `%LOCALAPPDATA%\Jarvis\jarvis.log`.
Uninstall: `powershell -ExecutionPolicy Bypass -c "& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dinfy07/jarvis/main/install.ps1))) -Uninstall"`.
