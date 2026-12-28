# <img src="docs/icon.png" width="36" alt=""> whrsnd

A tiny Windows tray utility that answers one question: **what just made that sound?**

When an app makes a sound, a silent popup in the corner of the screen shows which one it was.

![Popup showing the apps that made a sound](docs/popup.png)

## Features

- **Names the source** — app name, process, PID and the chain of processes that started it, so you can tell which `node` or `python` it was.
- **Keeps history** — the tray menu lists the last 10 sounds with their time. Click one to show the app file in its folder.
- **Doesn't spam** — continuous sound such as music is reported once, then again only after more than 3 seconds of silence.
- **Skips passthrough apps** — FxSound replays the sound of other apps, so it is never reported as the source.
- **Speaks 20 languages** — follows the Windows language, or pick one in the menu.
- **Light, dark and system themes** for the menu and the popup.
- **Popup in any corner** — bottom right by default; pick another one in the menu and a sample popup shows up there.
- **Start with Windows**, turn popups off, or restart the app from the menu.
- **Updates itself** — looks for a new release every 7 days, asks which build to download, C# or assembler, and restarts. Set the number of days in the menu, 0 turns the check off.
- **About** submenu — version, build (C# or asm), author, contacts and a link to this page.

![Tray menu in the dark theme with the language list](docs/menu-dark.png)

![Tray menu in the light theme](docs/menu-light.png)

## Install

You need Windows 10 or 11 and nothing else: the .NET Framework 4.5 or later that the app runs on is already part of Windows.

1. Download the zip from [Releases](https://github.com/varmtlys/whrsnd/releases/latest) and unpack it anywhere.
2. Run `whrsnd.exe`. The icon appears in the tray, possibly behind the `^` arrow.

Keep the `lang` folder next to `whrsnd.exe`: without it only English is available. The app is not signed, so Windows SmartScreen may show a warning on the first run.

The update check is the only time the app goes online by itself: it asks GitHub for the number of the latest release and sends nothing about you or your sounds. An update replaces `whrsnd.exe` and the bundled language packs; settings and packs you added stay.

The archive ending in `-asm` holds the same app written in x64 assembler. It needs nothing but Windows itself, not even .NET (updating from the app takes Windows 10 version 1803 or later). It takes about 4 MB of memory instead of 26 and uses the native Windows menu. Settings and language packs are shared, so you can switch between the two at any time.

## Adding a language

Each language is a separate UTF-8 text file in the `lang` folder.

1. Copy `lang/en.ini` to `lang/<culture code>.ini`, for example `nl.ini` for Dutch or `pt-PT.ini` for European Portuguese.
2. Set `name` to what the language menu should show, and translate the text after each `=`. Leave the keys on the left unchanged.

   ```ini
   name=Nederlands
   theme=Thema
   exit=Afsluiten
   ```

3. Choose **Restart** in the tray menu. The new language appears in the list.

Good to know:

- The file name decides when a pack is picked automatically: on a `pt-BR` system the app looks for `pt-BR.ini`, then `pt.ini`, then uses English.
- Missing, empty or damaged lines, and lines over 200 characters, are replaced with English ones. A bad pack never breaks the app.
- Lines starting with `#` are comments.
- Right-to-left languages are mirrored automatically.
- An update overwrites the bundled packs, so keep a copy if you edit one of them.

## Limitations

- Windows does not tell which app asked for a system sound, so the active window is shown as a hint.
- For browsers the app is known, but not the tab.
- Sounds shorter than about 0.1 seconds may be missed.

## Build

Run `build.cmd`. It uses the C# compiler that ships with Windows, so there is nothing to install. Close the app first, otherwise the file is locked.

The assembler version lives in the [`asm`](https://github.com/varmtlys/whrsnd/tree/asm) branch.

`whrsnd.exe --test` plays a short sound and checks that the app catches itself. Exit code `0` means everything works, `1` means the sound was not detected, `2` means a language pack is incomplete, `3` means versions are compared incorrectly.

## License

[MIT](LICENSE) © 2026 [Ildar Latypov](https://github.com/varmtlys) &lt;varmtlys@gmail.com&gt;
