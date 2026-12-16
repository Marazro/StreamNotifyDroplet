# Stream Notify

A [Droppy](https://getdroppy.app) droplet that lists every **Twitch** channel you follow, plus the **Kick** channels you add, and tells you in the notch the moment one of them goes live. Live channels come first with a red ring, offline ones are greyed out. A bell next to each channel decides which ones get a live card. The card shows the category and the stream title; click it (or **Watch**) and the stream opens in your browser.

## Setup

### Twitch

1. Droppy › Settings › Stream Notify › **Connect Twitch**.
2. A code appears. Click **Open Twitch**, sign in if asked and confirm the code.
3. Every channel you follow shows up. Turn on the bell for the ones you want a card for.

Stream Notify only asks for `user:read:follows`. The sign-in is kept in your Keychain; **Disconnect** removes it.

### Kick

Kick has no API for the channels you follow, and it only answers apps it knows:

1. Open <https://kick.com/settings/developer> and create an app (any name, redirect URL `http://localhost`).
2. Copy its **Client ID** (26 capital letters and digits, starting with `01`) and **Client Secret**.
3. In the droplet's settings under *Kick*, paste both and click **Save**. They are stored in your Keychain.
4. Add Kick channels by name or link, or drop a `kick.com` link on the shelf widget.

By default you only get a card for streams that start while Droppy is running. Switch on *Notify about streams already live* to also hear about the ones already on air.

## How it works

- Checks every 2 minutes (1 to 15, adjustable). The list of followed channels is refreshed every 10 minutes.
- Twitch: device-code sign-in, then Helix [`Get Followed Streams`](https://dev.twitch.tv/docs/api/reference/#get-followed-streams) and [`Get Followed Channels`](https://dev.twitch.tv/docs/api/reference/#get-followed-channels).
- Kick: [public API `GET /public/v1/channels`](https://docs.kick.com/apis/channels) with an app access token (client credentials).
- Nothing else leaves your Mac: no account of ours, no analytics.

## Build

Needs Xcode 26 or later and the [DroppyKit](https://gitlab.com/droppyformac1/droppykit) checkout next to this folder:

```sh
export PATH="$HOME/Developer/droppykit/Scripts:$PATH"
droppykit build      # .build/Streamnotify.droplet
droppykit validate
droppykit run        # harness window
```

Install: Droppy › Settings › Droplet Store › Local droplets, drop `.build/Streamnotify.droplet` there.

## Credits

Built with DroppyKit. Twitch and Kick are trademarks of their owners; this droplet is not affiliated with either.
