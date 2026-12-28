# Lintel

A Mac app that turns the notch into a small control center. Move your cursor to the notch and it opens. On screens without a notch it's a floating pill.

- **Files:** drop files on the notch to hold them, drag them back out, or AirDrop them
- **Convert:** images, audio, MOV to MP4, and documents
- **Calendar:** your next events, and type things like "gym monday 7am" to add one
- **Timer, clipboard history, Spotify controls, CPU and RAM**
- **Volume and brightness sliders** at the screen edges
- **Red close button** that really quits apps (can be turned off in Settings)
- **Adjustable glass and activation distance:** choose how clear Lintel looks and how far into the notch your cursor goes before it opens

## Install

You need **macOS 26 or later**. Made for and tested on Apple silicon. It includes an Intel version, which hasn't been tested.

1. Download **Lintel.zip** from [Releases](../../releases/latest) and double-click it to unzip.
2. Drag **Lintel** into your **Applications** folder.
3. Open it. macOS will say it can't check the app, because it isn't registered with Apple. Click **Done**.
4. Go to **System Settings > Privacy & Security**, scroll down, and click **Open Anyway** next to Lintel. You only need to do this once.

Only do this if you trust the person who sent you here.

## Good to know

- There's no Dock icon. Settings and Quit are in Lintel's menu bar icon.
- **The red close button quits apps by default.** Change it in Settings > Red close button.
- Clipboard history is kept in memory only. It clears after an hour, when the Mac locks, or when Lintel quits.
- Calendar, Spotify and clipboard history are off until you turn them on, and macOS asks first where permission is needed.
- Tips are optional. Settings shows an address you can copy, and Lintel never handles money itself.
- Nothing is collected or sent anywhere. Lintel only goes online to load Spotify album art.
- Tidying event names uses Apple Intelligence on your Mac. Without it, your words are used as typed.
- Brightness and the red button rely on undocumented parts of macOS, so an update could stop them working.

## Build it yourself

With Apple's Command Line Tools installed, open the `code` folder in Terminal and run `./build.sh`. It builds Lintel, installs it in Applications and opens it.

## License

Copyright (C) 2026 dcousins112233-netizen

Lintel is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.

Lintel is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the [LICENSE](LICENSE) file for the full terms.
