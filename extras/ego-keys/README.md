# Ego Keys

A small, unofficial macOS background helper for the ego lite browser. It is not made or supported by the ego lite team.

- **Control+1 to Control+9** goes to that Space, in the order of the Space overview.
- **Clicking the profile name** in the toolbar shows the list of profiles, last used first. The last line opens ego's normal menu. Hold Command, Option or Shift while clicking to skip the list.

## Install

Needs macOS 14 or later, Xcode or its command line tools, and ego lite with English menus.

```bash
./build.sh
open "$HOME/Applications/Ego Keys.app"
```

Then allow it to control ego lite:

- **macOS 27.3 or later:** System Settings > Privacy & Security > System & App Protection Override. Click +, pick **Ego Keys**, choose **Choose Apps**, add **ego lite** and set it to **Always**. It does not need "Override System Protections".
- **Earlier versions:** System Settings > Privacy & Security > Accessibility (called Device Control and Data Access in macOS 27.0 to 27.2).

## Options

It runs without an icon in the menu bar or the Dock. To start it at login or quit it, open **Ego Keys** again while it is running.

## How it works

It uses the macOS Accessibility API to press the same buttons you would: it opens the Space overview and picks the card, or picks an item in the Profiles menu. The overview shows briefly during a switch.

It does not watch the keyboard or mouse. The shortcuts are registered with macOS while ego is the front app, and a small invisible window over the profile name takes the click. It makes no network requests, and stores only the order in which profiles were last used.

Tested with ego lite 0.6.6.28 on macOS 27.3.1. A later version may change the button names it looks for.
