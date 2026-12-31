# Ego Keys

A small, unofficial macOS menu bar helper for the ego lite browser. It is not made or supported by the ego lite team.

- **Control+1 to Control+9** goes to that Space, in the order of the Space overview.
- **Clicking the profile name** in the toolbar shows the list of profiles. The last line opens ego's normal menu. Hold Command, Option or Shift while clicking to skip the list.

## Install

Needs macOS 14 or later, Xcode or its command line tools, and ego lite with English menus.

```bash
./build.sh
open "$HOME/Applications/Ego Keys.app"
```

Then allow **Ego Keys** in System Settings > Privacy & Security > Accessibility.

## How it works

It uses the macOS Accessibility API to press the same buttons you would: it opens the Space overview and picks the card, or picks an item in the Profiles menu. The overview shows briefly during a switch. To do this it sees key presses and clicks, but it only acts on the ones above. It makes no network requests and stores nothing.

Tested with ego lite 0.6.6.28. A later version may change the button names it looks for.
