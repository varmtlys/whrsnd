First release: a Windows tray utility that shows which app just made a sound.

## Features

- **Sound popup** — a silent popup names the app that made a sound, its process, PID and the chain of processes that started it.
- **Sound history** — the tray menu keeps the last 10 sounds with their time; a click shows the app file in its folder.
- **20 languages** — packs are stored in separate `lang/*.ini` files; the Windows language is used by default, English when it has no pack.
- **Themes** — system, light and dark for both the menu and the popup.
- Tray menu items to start with Windows, turn popups off and restart the app.
- Audio passthrough apps such as FxSound are skipped, so only the real source is shown.

**Full Changelog**: https://github.com/varmtlys/whrsnd/commits/v0.1
