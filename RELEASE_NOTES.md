## Features

- **Updates from the app** — it looks for a new release every 7 days, asks which build to download, C# or assembler, then replaces itself and restarts. The new Updates submenu checks right away and sets the number of days; 0 turns the check off.
- **Build name in About** — the version is followed by `(C#)` or `(asm)`.

## Security

- The update check is the only request the app makes by itself: it asks GitHub over HTTPS for the number of the latest release and sends nothing about you or your sounds. Nothing is downloaded until you choose a build.

## Improvements

- Messages are shown in the app's own windows, which follow the light or dark theme.

## Upgrade notes

- `v0.6` and older cannot update themselves, so download this version by hand once.
- Updates overwrite the bundled language packs. Keep a copy if you edited one; packs you added stay.
- Your own language packs show the new strings in English until you add `updates` and the `update_*` keys from `lang/en.ini`.

**Full Changelog**: https://github.com/varmtlys/whrsnd/compare/v0.6...v0.7
