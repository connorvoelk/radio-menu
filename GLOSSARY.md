# Glossary

| Term | Means | Avoid |
|---|---|---|
| **Strip** | The row of tiles that drops down across the top of the screen over a dark blur. (`StripView`, `StripModel`) | menu, overlay, wheel, picker |
| **Tile** | One station's square in the strip, with its art or logo and name. | card, button, item |
| **Station** | Anything a tile plays: a Leonida Radio station, a Spotify playlist/album/artist, a radio station or a stream. The code calls it `Channel`. | channel (in user-facing text) |
| **Source** | One group of stations, shown as a row of tabs above the strip: Leonida Radio, Spotify, Radio, Streams. More will be added in the future. Swipe up or down to switch. | tab, category, provider |
| **Leonida Radio** | The source with the 21 GTA VI stations, as Spotify playlists. (`GTAStations`) | GTA tab, game radio |
| **Radio station** | A real station's live web stream, played by `Player`. | live station, internet radio, stream |
| **Stream** | A YouTube or Twitch live stream, played in their own player in a small video window. (`WebStream`) | video, radio stream |
| **Hotkey** | The key, or modifiers held on their own (⌃⇧ by default), that opens the strip. Hold to browse; tap to keep it open. | shortcut, trigger |
| **Keys** | The keys used while the strip is open (browse, switch source, turn on/off, shuffle). | bindings, controls |
| **Rest** | Staying on a tile for a moment, which starts it playing. | hover, dwell |
| **Connect Spotify** | Signing in with the user's own Spotify developer app, so Spotify stations play in the background via Spotify Connect. (`SpotifyAccount`) | log in, link, authorize |
| **Song and artist** | What's playing on a radio station, from its own feed, Spinitron, or the stream's metadata. Shown on the tile and in Now Playing. (`NowPlayingFeed`) | track info, metadata (in user-facing text) |
| **On Air** | What a radio station's tile shows when it publishes no song. | Live, Unknown |
| **Suggestions** | The checked, built-in list of college, community and online stations in Settings › Radio. | presets, defaults |
| **Find a station** | Searching the Radio Browser directory from Settings › Radio. (`RadioDirectory`) | station search |
| **Update** | A new version installed from inside the app by Sparkle, from the release's `appcast.xml`. | upgrade, patch |
| **Release** | A tagged version published by the Release workflow, with its zip and appcast. | build, deploy |
