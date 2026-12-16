# Stream Notify

A [Droppy](https://getdroppy.app) droplet for **Twitch** live alerts. It shows every channel you follow in the notch, live ones first with a red ring, their category, uptime and viewers. Turn on the bell next to a channel and a card with its picture appears in the notch the moment it goes live; **Watch** opens the stream.

![Live card](Assets/screenshot-1.png)

## Setup

1. Droppy › Settings › Stream Notify › **Connect Twitch**.
2. A code appears and twitch.tv/activate opens. Sign in if asked and confirm the code.
3. Every channel you follow shows up. Turn on the bell for the ones you want a card for, or **All on**.

Stream Notify only asks for `user:read:follows`. The sign-in is kept in your Keychain; **Disconnect** removes it.

## Options

- **Scroll direction**: sideways (a compact row of pictures, the default) or a list. Also in the widget's own options.
- **Show offline channels**: off shows only who is live right now.
- **Show**: filter the list in Settings by all, live or bells on, plus a search.
- **Alert style**: a card in the notch, or a notification in Droppy's banner stack.
- **Bell on for new follows**: channels you follow later get alerts right away.
- **Notify about streams already live**: also announce streams that were on before Droppy started.
- **Check every**: 30 seconds to 15 minutes (1 minute by default).
- Drop a `twitch.tv` link on the widget to turn on that channel's bell.

## Battery

- One request a check for who is live; the follow list only every 30 minutes.
- Waits twice as long in Low Power Mode, and macOS may shift each check a little to bundle wake-ups.
- No checks while your screens sleep; one right after they wake.
- Pictures are downloaded once, shrunk and cached on disk.

## How it works

Device-code sign-in, then Helix [`Get Followed Streams`](https://dev.twitch.tv/docs/api/reference/#get-followed-streams) and [`Get Followed Channels`](https://dev.twitch.tv/docs/api/reference/#get-followed-channels). Nothing else leaves your Mac: no account of ours, no analytics.

## Build

Needs Xcode 26 or later and the [DroppyKit](https://gitlab.com/droppyformac1/droppykit) checkout:

```sh
export PATH="$HOME/Developer/droppykit/Scripts:$PATH"
droppykit build      # .build/Streamnotify.droplet
droppykit validate
droppykit run        # harness window
```

Install: Droppy › Settings › Droplet Store › Local droplets, drop `.build/Streamnotify.droplet` there.

## Credits

Built with DroppyKit. The icon is an own design. Twitch is a trademark of Twitch Interactive, Inc.; this droplet is not affiliated with or endorsed by Twitch.
