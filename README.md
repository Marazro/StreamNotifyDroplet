# Stream Notify

A [Droppy](https://getdroppy.app) droplet that tells you in the notch when your favourite **Twitch** and **Kick** streamers go live, with the title and category the streamer set. Click the notification (or **Watch**) and the stream opens in your browser. The shelf widget lists who is live right now.

## Setup

Twitch and Kick only answer apps they know, so you need a free developer app on each platform you want to watch. It takes two minutes and you only do it once.

### Twitch

1. Open <https://dev.twitch.tv/console/apps> and sign in (two-factor authentication must be on).
2. **Register Your Application**: any name, OAuth Redirect URL `http://localhost`, category *Application Integration*, client type **Confidential**.
3. Open the app, copy the **Client ID**, click **New Secret** and copy the secret.

### Kick

1. Open <https://kick.com/settings/developer> and create an app (any name, redirect URL `http://localhost`, no scopes needed).
2. Copy its **Client ID** and **Client Secret**.

### In Droppy

1. Settings › Stream Notify.
2. Under *Twitch access* / *Kick access*, paste client ID and secret and click **Save**. They are stored in your Keychain.
3. Under *Streamers*, pick the platform, type a channel name or paste a channel link, press the plus.

By default you are only notified about streams that start while Droppy is running. Switch on *Notify about streams already live* to also hear about the ones already on air.

## How it works

- Checks every 2 minutes (1 to 15, adjustable) and only while at least one streamer and its platform's credentials are set up.
- Twitch: [Helix `Get Streams`](https://dev.twitch.tv/docs/api/reference/#get-streams) with an app access token (client credentials).
- Kick: [public API `GET /public/v1/channels`](https://docs.kick.com/apis/channels) with an app access token (client credentials).
- Nothing else leaves your Mac: no account, no analytics.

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
