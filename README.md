<p align="center">
  <img src="Assets/Creator.png" width="128" alt="Stream Notify icon">
</p>

<h1 align="center">Stream Notify</h1>

<p align="center">
  <b>Twitch live alerts in your notch.</b><br>
  A <a href="https://getdroppy.app">Droppy</a> droplet: sign in with Twitch once and everyone you follow shows up in the notch. When a channel with its bell on goes live, a card with the streamer's picture drops down. Click <b>Watch</b> to open the stream.
</p>

<p align="center">
  Droppy for macOS · 27 languages · free and open source
</p>

<p align="center">
  <img src="Assets/screenshot-1.png" width="720" alt="A live card in the notch with the streamer's picture, category, title and a Watch button">
</p>

## Features

- **Everyone you follow**: no names to type. Stream Notify reads your Twitch follows. Live channels come first with a red ring, offline ones are greyed out.
- **A bell per channel**: turn it on and you get a card the moment that channel goes live, or use **All on**.
- **Cards with pictures**: name, category, stream title, viewers and a **Watch** button. If Droppy is busy, the card waits and comes a moment later, still with the picture.
- **Many at once**: when three or more go live together you get one card with their pictures side by side.
- **In the notch**: a row of pictures you scroll sideways, or a list with category, uptime and viewers. Next to another widget, such as the music player, the header stays short so nothing gets cut off.
- **Command Center tile**: the live count under Droppy's menu bar icon, with the list one click away.
- **Quiet hours**: optionally no cards at night, for example 11 PM to 8 AM in your Mac's time format. The notch still shows who is live.
- **Game changes**: optionally get another card when a channel switches game, or only get cards for the games you list.
- **Light on battery**: one request per check. No checks while your screens sleep or when nothing needs them, and longer waits in Low Power Mode.

<p align="center">
  <img src="Assets/screenshot-2.png" width="720" alt="Everyone you follow as a row of pictures in the notch, live ones with a red ring">
</p>

<p align="center">
  <img src="Assets/screenshot-3.png" width="720" alt="The notch list with category, uptime and viewers">
</p>

## Install

1. Install [Droppy](https://getdroppy.app).
2. Open **Droppy › Settings › Droplet Store** and search for **Stream Notify**.
3. In **Settings › Stream Notify**, click **Connect Twitch**. A code appears and twitch.tv/activate opens. Sign in if asked and confirm the code.
4. Turn on the bells for the channels you want cards for.

Stream Notify only asks for `user:read:follows`. Your sign-in is kept in your Mac's Keychain, and **Disconnect** removes it.

## Settings

<p align="center">
  <img src="Assets/screenshot-4.png" width="720" alt="Stream Notify settings with the account, the follow list and the bells">
</p>

| | |
|---|---|
| **Show** | the follow list filtered by all, live or bells on, plus a search |
| **Scroll direction** | a sideways row of pictures (default) or a list |
| **Show offline channels** | off shows only who is live right now |
| **Live count in the Command Center** | a tile under Droppy's menu bar icon (on by default) |
| **Alert style** | a card in the notch, or a notification in Droppy's banner stack |
| **Bell on for new follows** | channels you follow later get alerts right away |
| **Notify about streams already live** | also announce streams that were on before Droppy started |
| **Check every** | 30 seconds to 15 minutes (1 minute by default) |
| **Watch opens** | the browser (default) or the Twitch app, shown only when the app is installed |
| **Alert when the game changes** | another card when a live channel switches game, for example from Fortnite to Just Chatting (off by default) |
| **Only alert for certain games** | a comma-separated list, part of a name is enough (off by default) |
| **Quiet hours** | pause alerts at night, from and until in your Mac's time format (off by default) |

You can also drop a `twitch.tv` link on the widget to turn on that channel's bell.

## Privacy

Stream Notify runs on your Mac and talks only to Twitch. There is no server of ours, no account and no analytics.

- **What it reads from Twitch:** your user name and picture, the channels you follow and which of them are live, with category, title, viewers and their pictures. It uses [`Get Followed Streams`](https://dev.twitch.tv/docs/api/reference/#get-followed-streams), [`Get Followed Channels`](https://dev.twitch.tv/docs/api/reference/#get-followed-channels) and [`Get Users`](https://dev.twitch.tv/docs/api/reference/#get-users), with the `user:read:follows` permission only.
- **What it keeps, and where:** your Twitch sign-in in your Mac's Keychain; your follow list, bells and settings in Droppy's preferences; profile pictures in your Mac's cache folder for at most 24 hours.
- **What it shares:** nothing. No data leaves your Mac except the requests to Twitch.
- **How to remove it:** **Disconnect** in Settings deletes the sign-in, the follow list and the cached pictures. Removing the droplet removes the rest.

Questions: open an issue on [GitHub](https://github.com/Marazro/StreamNotifyDroplet/issues).

## Source and support

The source code, releases and issue tracker are on GitHub: **[github.com/Marazro/StreamNotifyDroplet](https://github.com/Marazro/StreamNotifyDroplet)**.

## Build from source

You need Xcode 26 or later and a [DroppyKit](https://gitlab.com/droppyformac1/droppykit) checkout:

```sh
git clone https://github.com/Marazro/StreamNotifyDroplet.git
cd StreamNotifyDroplet
export PATH="$HOME/Developer/droppykit/Scripts:$PATH"
droppykit build      # .build/Streamnotify.droplet
droppykit validate
droppykit run        # harness window
```

`STREAMNOTIFY_SAMPLES=1 droppykit run` shows sample channels, so you don't need to sign in. To install your build, open **Droppy › Settings › Droplet Store › Local droplets** and drop `.build/Streamnotify.droplet` there.

## License

MIT, see [LICENSE](LICENSE). Twitch is a trademark of Twitch Interactive, Inc. Stream Notify is not affiliated with or endorsed by Twitch.

---

<details>
<summary><b>🇩🇪 Deutsch</b></summary>

**Stream Notify** bringt Twitch-Live-Meldungen in die Notch deines Macs. Es ist ein Droplet für [Droppy](https://getdroppy.app). Du meldest dich einmal mit Twitch an, und alle Kanäle, denen du folgst, erscheinen in der Notch. Geht ein Kanal mit eingeschalteter Glocke live, kommt eine Karte mit seinem Profilbild. **Watch** öffnet den Stream.

**Installieren:** In Droppy unter **Einstellungen › Droplet Store** nach „Stream Notify“ suchen. Danach unter **Einstellungen › Stream Notify** auf **Connect Twitch** klicken und den Code auf twitch.tv/activate bestätigen.

**Extras:** eine Sammelkarte, wenn viele gleichzeitig live gehen, Ruhezeiten in der Nacht, ein Filter für bestimmte Spiele und eine Live-Kachel im Kontrollzentrum von Droppy.

**Datenschutz:** Stream Notify spricht nur mit Twitch. Die Anmeldung liegt im Schlüsselbund deines Macs, und es gibt keine Analyse.

Das Droplet folgt der Sprache von Droppy, 27 Sprachen.
</details>
