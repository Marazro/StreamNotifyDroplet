# Changelog

## [2.2.0] - 2026-12-16

- Showed one card for three or more channels that go live together, with their pictures side by side, instead of one card after another over minutes.
- Added quiet hours in their own section (off by default; 11 PM to 8 AM when turned on, in your Mac's time format): no cards then, the notch still shows who is live.
- Added "Alert when the game changes": another card when a live channel switches game (off by default).
- Added "Only alert for certain games": a card only when the stream is in one of the games you list (off by default).
- Added a live count tile in Droppy's Command Center that opens the list of who is live (on by default).
- Added "Watch opens" to open streams in the Twitch app when one is installed (browser by default).
- Kept the header short when the widget sits next to another one, so the title and live count are never cut off.
- Made the bells on the pictures in the notch bigger and easier to hit.
- Stopped cards that were still waiting when "Notify about streams already live" is turned off.
- Store screenshots are back in the manifest (Droppy fixed the decode loop).
- Kept profile pictures for at most 24 hours and deleted them on Disconnect.
- Stopped checking Twitch when no bell is on, the Command Center tile is off and the widget is not on screen.

## [2.1.0] - 2026-12-16

- Checked every minute by default, from 30 seconds to 15 minutes.
- Retried a card Droppy could not show yet, so every alert comes with the streamer's picture.
- Fetched the picture first for a channel you followed only a moment ago.
- Added a new notch icon.
- Fixed the settings page using a full CPU core while it was open.

## [2.0.0] - 2026-12-16

- Signed in with your Twitch account and listed every channel you follow, live ones first with a red ring.
- Added a bell per channel, a filter and a search in Settings.
- Added a sideways row of pictures or a list in the notch.
- Removed Kick and the client ID and secret fields.

## [1.0.0] - 2026-12-16

- Showed a notification in the notch when a Twitch or Kick streamer you follow went live, with the stream title and category.
- Opened the stream in the browser when you clicked the notification or its Watch button.
- Listed who is live right now in a shelf widget.
- Added a settings page for the streamers to watch, how often to check, and each platform's client ID and secret, which are kept in the Keychain.
