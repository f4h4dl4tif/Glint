# Glint

A radial, type-to-switch app switcher and launcher for macOS (14+, Apple silicon).

Trigger Glint with the middle mouse button, a modifier key, a global shortcut or a multi-finger trackpad tap. Your apps fan out around the pointer. Start typing to fuzzy-match any running or installed app, then release to switch. Glint learns which apps you use most and ranks them first.

- **Three layouts:** a radial fan around the pointer, a grid palette, or a centered list
- **Works with any keyboard layout:** QWERTY, Dvorak, AZERTY and others
- **Lives in the menu bar,** with preferences for triggers, layout and app management

## Build

```bash
./build.sh            # builds build/Glint.app
./make_dmg.sh         # optional: packages a DMG
```

Glint needs **Accessibility** and **Input Monitoring** permission (System Settings → Privacy & Security) to see global input.

## License

MIT. See [LICENSE](LICENSE).
