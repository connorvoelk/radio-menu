# Radio Menu

A menu-bar radio for your Mac, inspired by the in-car radio picker in GTA VI. A strip of station tiles drops down across the top of the screen over a dark blur. Flip through it and the station starts playing.

## Use

- **Hold ⌥Tab** to drop the strip down. Swipe left and right with two fingers (or use ← → / A D / Q E) to browse. Let go of Tab to keep the station.
- **Tap ⌥Tab** (or choose *Open* from the menu-bar icon) to keep the strip open. Esc or a click below the strip closes it.
- Resting on a tile for a moment starts it playing, so you can flip through stations.
- **Return** turns the selected station on, or off if it's the one playing.
- **S** turns shuffle on or off. With shuffle on, Spotify stations start on a random song.
- **Swipe up or down** (or press ↑ ↓) to switch tabs.

## Tabs

- **Leonida Radio**: the 21 GTA VI music stations (Flash FM, Vice City FM, VCRR, V-Rock and the rest). These are the station playlists Spotify publishes, plus The Vault's from CircoLoco Records. They have the songs only, without DJs or ads, and Spotify adds to them as more of the game's music comes out.
- **Spotify**: your own playlists, including ones you follow, once you choose **Connect Spotify…** (see below). You can also add any playlist, album or artist link in settings.
- **Radio**: real radio stations' live web streams. [KEXP](https://www.kexp.org) (Seattle, 90.3 FM) is there to start, showing the song and artist, or the show and host between songs. Add more in settings.

Spotify plays in the background: Radio Menu tells the Spotify app what to play and keeps its window out of the way. The first time, macOS asks you to let Radio Menu control Spotify.

## Connecting Spotify

Playing music needs no sign-in. Listing your own playlists in the Spotify tab does, so you register a free Spotify developer app (about two minutes):

1. Go to [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and choose **Create app**.
2. Give it any name and description. Add this **Redirect URI** exactly: `http://127.0.0.1:43821/callback`
3. Under the APIs it will use, tick **Web API** (nothing else is needed).
4. Save, then copy the app's **Client ID**.
5. In Radio Menu's menu-bar icon, choose **Connect Spotify…**, paste the Client ID, and approve access in your browser.

Notes:

- Spotify only runs these personal developer apps while the account that owns the app has **Premium**.
- Radio Menu asks only to read your playlists.
- The sign-in is kept in `~/Library/Application Support/Radio Menu/spotify-token.json` (readable only by you). **Disconnect Spotify** deletes it.

## Settings

Choose **Edit Settings…** from the menu-bar icon to open `~/Library/Application Support/Radio Menu/config.json`, then **Reload Settings** after editing. You can change:

- the hotkey (for example `"ctrl+option+r"`) and the keys for previous, next and shuffle
- the auto-play delay (`0` = only play on release or Return)
- which tabs appear and in what order (`leonida`, `spotify`, `radio`)
- the stations in the Radio tab
- your Spotify Client ID and extra Spotify links

To add a station, put its stream link (a direct stream, or a `.pls` / `.m3u` playlist from the station's "listen" page) in `stations`:

```json
"stations": [
  {"name": "KEXP", "frequency": "90.3", "city": "Seattle", "stream": "https://kexp.streamguys1.com/kexp160.aac"},
  {"name": "WFMU", "frequency": "91.1", "city": "Jersey City", "stream": "https://stream0.wfmu.org/freeform-128k"}
]
```

## Build

```bash
./build.sh
open "build/Radio Menu.app"
```

Requires Xcode / Swift 5.9+ and macOS 14+.

Not affiliated with Rockstar Games, Spotify or KEXP.
