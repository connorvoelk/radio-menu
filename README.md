# Radio Wheel

A menu-bar radio for your Mac, styled after the in-car station picker in driving games. A strip of station tiles drops down across the top of the screen over a dark blur. Scroll through it and the station starts playing.

The **Radio** tab has the GTA VI radio stations, played from the station playlists on Spotify.

## Use

- **Hold ⌥Tab** to drop the strip down. Swipe left and right with two fingers (or use ← → / A D / Q E) to browse. Let go of Tab to keep the station.
- **Tap ⌥Tab** (or choose *Open* from the menu-bar icon) to keep the strip open. Return plays the station and closes the strip. Esc or a click below the strip closes it.
- Resting on a tile for a moment starts it playing, so you can flip through stations.
- **Swipe up or down** (or press ↑ ↓) to switch tabs: **Radio**, **Live Radio**, **Apple Music**, **Spotify**.
- **Delete** turns the music off.

## Tabs

- **Radio**: the 21 GTA VI music stations (Flash FM, Vice City FM, VCRR, V-Rock and the rest). These are the station playlists Spotify publishes, plus The Vault's from CircoLoco Records. They play in the Spotify desktop app and have the songs only, without DJs or ads. Spotify adds to them as more of the game's music comes out.
- **Live Radio**: internet radio stations that play inside the app with no account needed. The names and art are made up; the audio is SomaFM's free, listener-supported channels.
- **Apple Music**: your playlists from the Music app, with their cover art.
- **Spotify**: your own Spotify playlists, including ones you follow, once you choose **Connect Spotify…** (see below). You can also add any playlist, album or artist link in settings.

The first time each app is used, macOS asks you to let Radio Wheel control Music or Spotify.

## Connecting Spotify

Spotify only lists your playlists to apps registered with it, so you register your own (free, about two minutes):

1. Go to [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and choose **Create app**.
2. Give it any name and description. Add this **Redirect URI** exactly: `http://127.0.0.1:43821/callback`
3. Under the APIs it will use, tick **Web API** (nothing else is needed).
4. Save, then copy the app's **Client ID**.
5. In Radio Wheel's menu-bar icon, choose **Connect Spotify…**, paste the Client ID, and approve access in your browser.

Notes:

- Spotify only runs these personal developer apps while the account that owns the app has **Premium**.
- Radio Wheel asks only to read your playlists. Playback goes through the Spotify app.
- The sign-in is kept in `~/Library/Application Support/Radio Wheel/spotify-token.json` (readable only by you). **Disconnect Spotify** deletes it.

## Settings

Choose **Edit Settings…** from the menu-bar icon to open `~/Library/Application Support/Radio Wheel/config.json`. You can change:

- the hotkey (for example `"ctrl+option+r"`)
- the keys for previous and next
- the auto-play delay (`0` = only play on release or Return)
- which tabs appear and in what order (`radio`, `live`, `applemusic`, `spotify`)
- your Spotify Client ID and extra Spotify links

Then choose **Reload Settings**.

## Build

```bash
./build.sh
open "build/Radio Wheel.app"
```

Requires Xcode / Swift 5.9+ and macOS 14+.

Not affiliated with Rockstar Games, Spotify, Apple or SomaFM.
