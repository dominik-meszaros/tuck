# Tuck

Hide the menu bar icons you rarely need behind one thin line. Click the line, or press ⌃⌘T, to see them again.

![Tuck](Resources/tuck.png)

- **No Screen Recording, ever.** Up to macOS 26 Tuck needs no permissions at all. On macOS 27 it asks for Accessibility once, only to read where icons sit.
- **One thin line.** Icons left of it are tucked, icons right of it stay. ⌘-drag icons to choose.
- **Tucks itself back** after 5, 10, 30 or 60 seconds.
- **Nothing is quit.** Tucked apps keep running. Their icons are just out of sight.
- About 600 lines of Swift, plus a small Objective-C shim.

## How it works

Tuck puts a thin status item in the menu bar. To tuck, it makes that item very wide, which pushes every icon to its left off the edge of the screen. Showing them again shrinks it back. No other app is touched.

## Install with Homebrew

```sh
brew install dominik-meszaros/tap/tuck
```

Homebrew builds Tuck from source (it needs Xcode), then tells you how to open it.

## Build

Requires macOS 14+ and Xcode 15+.

```sh
git clone https://github.com/dominik-meszaros/tuck
cd tuck
scripts/bundle.sh
open build/Tuck.app
```

## Signed build

Don't want to build it? A signed, notarized build with automatic updates is $4.99 at [desktopgoods.app/apps/tuck](https://desktopgoods.app/apps/tuck). It's the same code, and it helps fund the other apps.

## License

MIT. Tuck is made by [Desktop Goods](https://desktopgoods.app), a small shop of native Mac utilities.

## Listed on

[Open Source Alternative](https://opensourcealternative.dev), a directory of open source replacements for paid apps.
