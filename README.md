<p align="center"><img src="docs/icon.png" width="120" alt="Jarvis"></p>

<h1 align="center">Jarvis — голосовой помощник для Mac</h1>

<p align="center">
<b>Қазақша · Русский · English</b><br>
Открывает приложения, пишет текст, отправляет сообщения в WhatsApp и Telegram — голосом.<br>
Понимает казахский, русский и английский. Работает на Gemini Live.
</p>

<p align="center"><a href="#қазақша">Қазақша</a> · <a href="#русский">Русский</a> · <a href="#english">English</a> · <a href="INSTALL_FOR_AI.md">Для ИИ-агентов</a></p>

<p align="center"><img src="docs/orb-states.png" alt="Jarvis orb: listening, working, question, sending"></p>

<p align="center"><img src="docs/welcome.png" width="470" alt="Сәлем! Қош келдіңіз · Привет! Добро пожаловать · Hi! Welcome"></p>

<p align="center"><img src="docs/key.png" width="420" alt="Gemini key window"> <img src="docs/permissions.png" width="420" alt="Permissions"></p>

---

## Қазақша

**Jarvis** — Mac-қа арналған дауыстық көмекші. Экранның жоғарғы жағындағы шарды оң жақтағы **⌥ Option** пернесімен қосасыз да, айтасыз:

- «Калькуляторды аш», «Telegram аш»
- «Айгүлге жаз, кешігемін» → чатты ашып, мәтінді жазады
- «Жібер» → 3 секунд сарғыш «Жіберу» жазуы шығады, **Esc** басып тоқтатуға болады
- «Заметкаға жаңа жазба жаса», «Соңғы хабарламаны оқы»
- «Тоқта» → өшеді

### Орнату (1 минут)

1. **Терминал** ашыңыз (Spotlight: ⌘ Space → «Терминал») да, мына жолды қойып, Enter басыңыз:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash
   ```
2. Jarvis ашылып, сәлемдеседі де **Gemini кілтін** сұрайды. Кілтті тегін алыңыз: [aistudio.google.com/apikey](https://aistudio.google.com/apikey) → **Create API key** → көшіріп, Jarvis терезесіне қойыңыз. Кілт бірден тексеріледі.
3. **Микрофон** мен **Арнайы мүмкіндіктерге** (Accessibility) рұқсат беріңіз — терезе қай жерді басу керегін көрсетеді.

**ИИ-агент арқылы** (Codex, Claude Code, т.б.): агентке жазыңыз —
`Install Jarvis on my Mac: https://github.com/dinfy07/jarvis (follow INSTALL_FOR_AI.md)`.
Кілтті агентке бермеңіз — оны Jarvis терезесіне өзіңіз қоясыз.

**Кілтті ауыстыру/жою:** мәзір жолағындағы белгіше → «Gemini кілті…». **Өшіру (жою):** `… install.sh | bash -s -- --uninstall`.

Құпиялылық, баға және толық сипаттама — төмендегі [орысша](#русский) және [ағылшынша](#english) бөлімдерде.

---

## Русский

**Jarvis** — голосовой помощник для Mac. Сфера под чёлкой включается **правым ⌥ Option** (коротко нажать) или кликом. Скажите:

- «Открой Калькулятор», «Зайди в Телеграм»
- «Напиши Айгуль, что я опоздаю» → откроет чат и вставит текст (мессенджер не назван — WhatsApp)
- «Отправь» → янтарная строка «Отправка» 3 секунды; **Esc**, клик по сфере или правый ⌥ — отменить. «Не отправляй» запрещает отправку до следующего «отправь».
- «Создай заметку…», «Какое последнее сообщение в чате Работа?» — выполнит исполнитель
- «Запомни, что …» — запишет факт в память
- «Стоп», «отключись» — выключится. После 2 минут тишины выключается сам (экономит деньги).

Джарвис молчит и делает. Вслух говорит, только когда задаёт вопрос или пересказывает то, что вы просили прочитать.

### Установка

**Самый простой путь** — откройте **Терминал** (⌘ Пробел → «Терминал»), вставьте строку и нажмите Enter:

```bash
curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash
```

Скрипт скачает готовое приложение из [Releases](https://github.com/dinfy07/jarvis/releases), проверит контрольную сумму, положит Jarvis в «Программы» и запустит. Предупреждения Gatekeeper не будет.

**Через ИИ-агента** (Codex, Claude Code, Cursor и т. п.) — напишите ему:

> Install Jarvis on my Mac: https://github.com/dinfy07/jarvis (follow INSTALL_FOR_AI.md)

Агент поставит всё сам. **Ключ Gemini агенту не давайте** — вы вставите его в окно Jarvis.

**Вручную (.dmg)** — скачайте `Jarvis.dmg` в [Releases](https://github.com/dinfy07/jarvis/releases) и перетащите Jarvis в «Программы». Приложение не подписано сертификатом Apple (это платно), поэтому при первом запуске macOS скажет, что не может проверить разработчика. Откройте **Системные настройки → Конфиденциальность и безопасность** и нажмите **«Всё равно открыть»**. Или в Терминале: `xattr -dr com.apple.quarantine /Applications/Jarvis.app`.

**Из исходников** — нужен Xcode Command Line Tools (`xcode-select --install`): `git clone https://github.com/dinfy07/jarvis && cd jarvis && ./install.sh --source`.

Требования: macOS 14 Sonoma или новее, Apple Silicon или Intel.

### Первый запуск

1. Плашка сверху: «Сәлем! Қош келдіңіз · Привет! Добро пожаловать · Hi! Welcome».
2. Окно ключа **Gemini API**. Ключ бесплатный: [aistudio.google.com/apikey](https://aistudio.google.com/apikey) → **Create API key** → скопировать → вставить (⌘V) → **Проверить и сохранить**. Ключ сразу проверяется настоящим запросом к Gemini, ошибки объясняются понятно: неверный ключ, нет доступа (API не включён), закончились квота или деньги, нет сети, регион не поддерживается.
3. Разрешения: **Микрофон** и **Универсальный доступ** (для клавиши ⌥ и управления приложениями). Окно показывает, что нажать, и ставит галочки сами, как только разрешение дано. После Универсального доступа Jarvis один раз перезапустится сам.
4. Jarvis добавляется в автозапуск (можно выключить в меню).

После **обновления** Jarvis macOS может один раз спросить пароль Mac для доступа к ключу в Связке ключей — введите его и нажмите «Всегда разрешать». Так macOS защищает ключ от чужих программ.

<img src="docs/key-invalid.png" width="420" alt="Неверный ключ">

### Меню (значок в строке меню)

Включить/выключить · **Ключ Gemini…** (сменить или удалить) · Разрешения и горячая клавиша · О себе и память (файлы) · Умный исполнитель (дороже) · Скрывать сферу в покое · Запускать при входе · Язык меню · Открыть журнал · Выйти.

### Сколько стоит

С **бесплатным** ключом AI Studio — $0 в пределах лимитов Google. На платном тарифе (цены Google на декабрь 2026, оценка):

| Что | Модель | Цена |
|---|---|---|
| Голос (слушает и решает) | `gemini-4-live` | вход ≈ $0.005 за минуту вашей речи, голос Джарвиса ≈ $0.018 за минуту |
| Задачи в приложениях | `gemini-3.5-flash-lite` (по умолчанию) | ≈ $0.001–0.005 за задачу |
| «Умный исполнитель» | `gemini-3.8-flash` | примерно в 3–5 раз дороже |

Пример: 30 команд в день ≈ **$0.05–0.10 в день, $1.5–3 в месяц**. Экономия встроена: в Gemini уходит только речь (тишина не отправляется), Джарвис молчит без нужды, короткие промпты, автовыключение после 2 минут тишины. Точный расход — в [AI Studio → Usage](https://aistudio.google.com/usage).

### Конфиденциальность

- Ключ хранится **только в Связке ключей** этого Mac и отправляется только в Google.
- Звук идёт в Google Gemini, **пока сфера включена**, и только когда вы говорите. Записи на диск не сохраняются.
- В Gemini также уходят: ваш файл «О себе», память, имена чатов из WhatsApp/Telegram (чтобы узнавать их на слух) и описание окна приложения, когда выполняется задача. Всё лежит в `~/Library/Application Support/Jarvis/`, можно править или удалить.
- На **бесплатном** тарифе Google может использовать данные для улучшения своих продуктов, на платном — нет ([условия Gemini API](https://ai.google.dev/gemini-api/terms)).
- Журнал `~/Library/Logs/Jarvis/jarvis.log` хранится только локально, без ключа и звука.
- Отправка сообщения — только по вашей команде «отправь», с 3-секундной отменой. Исполнитель не умеет отправлять, удалять и покупать.

### Удаление

```bash
curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash -s -- --uninstall
```

Удалит приложение, ключ из Связки ключей, файлы, журнал, настройки и разрешения.

### Windows

Версия для Windows в работе. Mac-версия — первая.

---

## English

**Jarvis** is a voice assistant for the Mac. Tap the **right ⌥ Option** key (or click the orb under the notch) and say:

- “Open Calculator”, “Open Telegram”
- “Write to Aigul that I’ll be late” → opens the chat and types the text (WhatsApp if no messenger is named)
- “Send” → an amber “Sending” line for 3 seconds; **Esc**, a click on the orb or right ⌥ cancels
- “Create a note…”, “What’s the last message in the Work chat?” → done by the executor
- “Remember that …”, “Stop”. It also turns off after 2 minutes of silence.

Jarvis stays silent and acts. It speaks only to ask a question or to read back what you asked for. It understands Kazakh, Russian and English.

### Install

```bash
curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash
```

Downloads the app from [Releases](https://github.com/dinfy07/jarvis/releases), verifies the checksum, installs to Applications and opens it (no Gatekeeper warning).

- **With an AI agent** (Codex, Claude Code…): “Install Jarvis on my Mac: https://github.com/dinfy07/jarvis (follow INSTALL_FOR_AI.md)”. Don’t give the agent your Gemini key; paste it into the Jarvis window yourself.
- **DMG:** download `Jarvis.dmg` from Releases. The app is not notarized (no paid Apple certificate), so macOS will block the first launch: open **System Settings → Privacy & Security → Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Jarvis.app`.
- **From source:** `git clone https://github.com/dinfy07/jarvis && cd jarvis && ./install.sh --source` (needs `xcode-select --install`).

Requires macOS 14+, Apple Silicon or Intel.

### First launch

A greeting banner in three languages, then the **Gemini API key** window: get a free key at [aistudio.google.com/apikey](https://aistudio.google.com/apikey), paste it, **Check and save**. The key is verified with a real request; errors are explained (invalid key, no access / API not enabled, quota or billing used up, no network, region not supported). Then allow **Microphone** and **Accessibility**; the window ticks them off as soon as they are granted. Change or delete the key later: menu bar icon → **Gemini key…**.
After an **update** macOS may ask once for your Mac password to let Jarvis read its key from Keychain: enter it and click “Always Allow”.

### Cost

Free with a free AI Studio key (within Google’s limits). Paid tier, December 2026 prices, estimate: voice `gemini-4-live` ≈ $0.005 per minute of your speech and ≈ $0.018 per minute of Jarvis speaking; tasks `gemini-3.5-flash-lite` ≈ $0.001–0.005 each. About **$0.05–0.10 a day** for 30 commands. Only speech is streamed (silence is not sent), prompts are short, Jarvis auto-stops after 2 minutes of silence.

### Privacy

The key lives only in your Keychain and goes only to Google. Audio is streamed to Gemini only while the orb is on and you speak; nothing is recorded to disk. Your “About me” file, memory, WhatsApp/Telegram chat names and the app window description (during tasks) are sent to Gemini; they are stored in `~/Library/Application Support/Jarvis/`. On the free tier Google may use data to improve its products. Messages are sent only on your “send”, with a 3-second undo.

### Uninstall

```bash
curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash -s -- --uninstall
```

### Advanced

```bash
defaults write io.github.dinfy07.jarvis model gemini-3.8-live          # voice model
defaults write io.github.dinfy07.jarvis executorModel gemini-3.8-flash # task model
defaults write io.github.dinfy07.jarvis idleOffSec -int 300            # auto-off after N s of silence, 0 = never
defaults write io.github.dinfy07.jarvis streamSilence -bool true       # stream all audio if speech is not picked up
defaults write io.github.dinfy07.jarvis lang kk                        # kk | ru | en
```

How it works: `mac/main.swift` (orb, hotkey, tool queue, send with undo), `Voice.swift` (mic, speaker, Gemini Live WebSocket), `Tools.swift` (prompt, tools), `Chat.swift` (WhatsApp/Telegram via Accessibility), `Engine.swift` + `Executor.swift` (task executor), `Onboarding.swift` + `KeyCheck.swift` (first launch), `Gate.swift` (speech gate, login item), `Orb.swift` + `Shaders.swift` (Metal orb). Build: `mac/build-app.sh`.

## License

[MIT](LICENSE)
