# Install Jarvis — instructions for AI agents

Goal: install Jarvis (a macOS voice assistant) on the user's Mac. Keep it short; don't read the source code.

1. Check the system: `sw_vers -productVersion` must be 14 or higher. On Windows or Linux stop and tell the user: only macOS is supported for now.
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
