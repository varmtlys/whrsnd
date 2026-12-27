## Features

- **Popup in any corner** — the new menu item sets where the popup appears: top left, top right, bottom left or bottom right. The choice is saved.

## Fixes

- **The tray menu no longer leaks memory** — each opening left hidden submenu windows behind, about 60 KB and 4 window handles; after a few thousand openings the app would have hit the Windows limit.
- **The popup no longer flashes in the top left corner** when it is shown for the first time.

## Upgrade notes

- Replace the `lang` folder together with `whrsnd.exe`; with the old language packs the new menu item is shown in English.

**Full Changelog**: https://github.com/varmtlys/whrsnd/compare/v0.2...v0.3
