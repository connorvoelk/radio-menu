<img src="docs/icon.png" width="128" alt="Radio Menu icon">

# Radio Menu

A menu-bar radio for your Mac, inspired by the in-car radio picker in GTA VI. A strip of station tiles drops down across the top of the screen over a dark blur. Flip through it and the station starts playing.

## Use

- **Hold ⌥Tab** to drop the strip down. Swipe left and right with two fingers (or use ← → / A D / Q E) to browse. Let go to keep the station.
- **Tap ⌥Tab** (or choose *Open* from the menu-bar icon) to keep the strip open. Esc or a click below the strip closes it.
- Resting on a tile for a moment starts it playing, so you can flip through stations.
- **Return** turns the selected station on, or off if it's the one playing.
- **S** turns shuffle on or off. With shuffle on, Spotify stations start on a random song.
- **Swipe up or down** (or press ↑ ↓) to switch tabs.
- While the radio is on, your keyboard's **play/pause** key pauses and resumes it, and **⏭ ⏮** change station.

Every key can be changed. Choose **Change Hotkey…** in the menu-bar menu and press the shortcut you want (for example ⌃⌥R, or F5 on its own). The keys used while the strip is open are in settings.

## Tabs

- **Leonida Radio**: the 21 GTA VI music stations (Flash FM, Vice City FM, VCRR, V-Rock and the rest). These are the station playlists Spotify publishes, plus The Vault's from CircoLoco Records. They have the songs only, without DJs or ads, and Spotify adds to them as more of the game's music comes out.
- **Spotify**: your own playlists, including ones you follow, once you choose **Connect Spotify…** (see below). You can also add any playlist, album or artist link in settings.
- **Radio**: real radio stations' live web streams, with their logos:
  - [KEXP](https://www.kexp.org) (Seattle, 90.3 FM), showing the song and artist, or the show and host between songs.
  - [Dance 89.5](https://www.dance895.org) (Seattle, KNHC, formerly C89.5).
  - [KALX](https://www.kalx.berkeley.edu) (Berkeley, 90.7 FM).

  Add more in settings. While the strip is open, every station connects quietly in the background, so picking one starts right away instead of after a few seconds of buffering.

Only one thing plays at a time. Picking a radio station pauses Spotify, picking a Spotify station stops the radio, and if Spotify starts playing some other way (say, from its own window), the radio turns off.

## Spotify in the background

Once you've connected Spotify (below), Radio Menu starts your stations through Spotify Connect. That plays them on the Spotify app on this Mac without its window ever showing. Your keyboard stays on the strip, and Spotify doesn't come forward. If Spotify isn't running, it's started hidden. This needs Spotify Premium.

Without a connection, Radio Menu tells the Spotify app what to play directly (macOS asks you once to allow this). Spotify then tries to pop up its window, and Radio Menu hides it again right away.

## Connecting Spotify

You register a free Spotify developer app (about two minutes):

1. Go to [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard) and choose **Create app**.
2. Give it any name and description. Add this **Redirect URI** exactly: `http://127.0.0.1:43821/callback`
3. Under the APIs it will use, tick **Web API** (nothing else is needed).
4. Save, then copy the app's **Client ID**.
5. In Radio Menu's menu-bar icon, choose **Connect Spotify…**, paste the Client ID, and approve access in your browser.

If you connected before background playback was added, the menu shows **Reconnect Spotify to Play in the Background…**. Choose it once to approve the extra access.

Notes:

- Spotify only runs these personal developer apps while the account that owns the app has **Premium**.
- Radio Menu asks to read your playlists, and to see and control what's playing (to start stations on this Mac).
- The sign-in is kept in `~/Library/Application Support/Radio Menu/spotify-token.json` (readable only by you). **Disconnect Spotify** deletes it.
- `docs/icon.png` works as the app icon on the Spotify dashboard.

## Settings

Choose **Edit Settings…** from the menu-bar icon to open `~/Library/Application Support/Radio Menu/config.json`, then **Reload Settings** after editing. You can change:

- `hotkey`: for example `"ctrl+option+r"` or `"f5"` (or use **Change Hotkey…**)
- the keys while the strip is open, each a list: `previousKeys`, `nextKeys` (stations), `previousTabKeys`, `nextTabKeys`, `toggleKeys` (on/off), `shuffleKeys`, `closeKeys`
- `autoPlayDelay`: seconds resting on a tile before it plays (`0` = only on release or Return)
- `sources`: which tabs appear and in what order (`leonida`, `spotify`, `radio`)
- `stations`: the Radio tab
- `spotifyClientId` and `spotify` (extra Spotify links)

Key names are `a`–`z`, `0`–`9`, `left`, `right`, `up`, `down`, `tab`, `space`, `return`, `escape`, `delete`, `f1`–`f20`, `keypad0`–`keypad9`, `home`, `end`, `pageup`, `pagedown`, and `` ` [ ] , . / ; ' - = ``.

To add a station, put its stream link (a direct stream, or a `.pls` / `.m3u` playlist from the station's "listen" page) in `stations`. Optionally add a logo: `logoBackground` puts it on a solid color, and `logoCrop` uses part of the image (`[x, y, width, height]` as fractions from the top left):

```json
"stations": [
  {"name": "KEXP", "frequency": "90.3", "city": "Seattle", "stream": "https://kexp.streamguys1.com/kexp160.aac",
   "logo": "https://www.kexp.org/static/assets/img/KEXP_ios_safari_152px.png", "logoBackground": "#000000"},
  {"name": "WFMU", "frequency": "91.1", "city": "Jersey City", "stream": "https://stream0.wfmu.org/freeform-128k"}
]
```

## Build

```bash
./build.sh
open "build/Radio Menu.app"
```

Requires Xcode / Swift 5.9+ and macOS 14+.

Not affiliated with Rockstar Games, Spotify, KEXP, KNHC or KALX. Station logos are loaded from each station's own website.
