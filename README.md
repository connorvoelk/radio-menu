<img src="docs/icon.png" width="128" alt="Radio Menu icon">

# Radio Menu

A menu-bar radio for your Mac, inspired by the in-car radio picker in GTA VI. A strip of station tiles drops down across the top of the screen over a dark blur. Flip through it and the station starts playing.

![The Radio Menu strip, showing the Leonida Radio tab with Vice City FM playing](docs/screenshot.png)

## Install

1. Download the latest **Radio-Menu-*.zip** from [Releases](https://github.com/connorvoelk/radio-menu/releases/latest), open it, and drag **Radio Menu** into Applications.
2. Open it. macOS warns that Apple could not verify it, because Radio Menu isn't notarized (that needs Apple's paid developer program). Choose **Done**, then go to **System Settings › Privacy & Security** and choose **Open Anyway**. You only do this once. Radio Menu then sits in the menu bar as a headphones icon: hold **⌃⇧** (Control and Shift together) to open the strip, or click the icon and choose **Open**.
3. To play Spotify stations in the background, [connect Spotify](#connecting-spotify). It takes about two minutes and needs Spotify Premium. Radio stations and streams work without it.

It needs macOS 14 or later, on an Apple silicon or Intel Mac. Or build it yourself (below).

### Updates

Radio Menu checks GitHub for a new version once a day. When there is one, it shows what's new and installs it with one click, without the **Open Anyway** step. You can also choose **Check for Updates…** from the menu-bar icon, or turn automatic checks off in **Settings › General**.

Note: Versions before 0.4.0 can't update themselves: quit the old one and replace it in Applications with the latest download.

## Use

- **Hold ⌃⇧** (Control and Shift, on their own) to drop the strip down. Swipe left and right with two fingers (or use ← → / A D / Q E) to browse. Let go to keep the station.
- **Tap ⌃⇧** (or choose *Open* from the menu-bar icon) to keep the strip open. Esc or a click below the strip closes it.
- Resting on a tile for a moment starts it playing, so you can flip through stations.
- **Swipe up or down** (or press ↑ ↓) to switch sources. The source's station starts playing too, after the same short pause.
- **Return** turns the selected station on, or off if it's the one playing.
- **S** turns shuffle on or off. With shuffle on, Spotify stations start on a random song.
- While the radio is on, your keyboard's **play/pause** key pauses and resumes it, and **⏭ ⏮** change station.

Every key can be changed in **Settings…** (⌘, from the menu-bar icon). The hotkey can be a key with modifiers (⌃⌥R), a function key on its own (F5), or two or more modifiers on their own (⌃⌘). Holding modifiers on their own needs no extra permission, and takes no shortcut away from other apps. A key with modifiers does: with ⇧⇥ as the hotkey, for example, Shift-Tab stops working in every other app.

## Sources

- **Leonida Radio**: the 21 GTA VI music stations (Flash FM, Vice City FM, VCRR, V-Rock and the rest). These are the station playlists Spotify publishes, plus The Vault's from CircoLoco Records. They have the songs only, without DJs or ads, and Spotify adds to them as more of the game's music comes out.
- **Spotify**: what you've played most recently, once you connect Spotify (see below). That covers playlists, albums and artists, newest first, then the rest of your library. It shows 30 by default; change that, or show everything, in Settings › Spotify. You can also add any playlist, album or artist link there, and those always show.
- **Radio**: real radio stations' live web streams, with their logos. It starts with [KEXP](https://www.kexp.org) (Seattle), [Dance 89.5](https://www.dance895.org) (Seattle, KNHC, formerly C89.5) and [KALX](https://www.kalx.berkeley.edu) (Berkeley). Add more in Settings › Radio (see below).
- **Streams**: YouTube and Twitch live streams, such as [Lofi Girl](https://www.youtube.com/@LofiGirl). Paste a link in Settings › Streams.

Only one thing plays at a time. Picking a radio station pauses Spotify, picking a Spotify station stops the radio, and if Spotify starts playing some other way (say, from its own window), the radio turns off.

Spotify stations pick up where you left them. Switch from a playlist to the radio (or to another playlist) and back, and the same song carries on from the same spot. This is remembered between launches too.

While the strip is open, every radio station connects quietly in the background. Picking one then starts right away instead of after a few seconds of buffering.

## Radio stations

Settings › Radio has:

- **Suggestions**: independent, college and community stations, each checked to play and shown with its logo:
  - College: KXLU, KDVS, WPRB, WHRB, WNYU, WRCT, WMBR, KFJC, WXYC, KZSU, WREK.
  - Public and community: WFMU, KBCS, KUTX, KCRW Eclectic24, WXPN, The Current, KRCL.
  - Online: NTS 1 and 2, dublab, Radio Paradise.
- **Find a station**: searches [Radio Browser](https://www.radio-browser.info), a free directory of more than 50,000 stations.
- **Add by link**: paste the stream link from a station's "Listen" page. It can be a direct stream or a `.pls` / `.m3u` playlist.

You can reorder, edit and remove stations there too. The edit sheet takes a logo link and a background color for it.

### Song and artist

Each station's tile and macOS's Now Playing show the current song where the station publishes it:

- **KEXP** has its own public playlist feed. It also shows the show and host between songs.
- **Stations that list their playlist on [Spinitron](https://spinitron.com)**, which many college stations do (KALX, KXLU, KDVS, WPRB and others), show it from there. To set one up, put the station's Spinitron page in *Playlist page* when editing it.
- **Many other stations** send the song title inside the stream itself, so it shows up without any setup. Dance 89.5, WFMU and Radio Paradise work this way.
- **Stations that publish neither** show *On Air*.

## Streams

A stream plays in YouTube's or Twitch's own player, shown as a small video window in the corner of the screen. You can drag it, resize it, or close it to stop. A channel link (like `youtube.com/@LofiGirl` or `twitch.tv/name`) plays whatever the channel is streaming live. A video link plays that video.

Please leave **Show the video window** (in Settings › Streams) on. YouTube's and Twitch's rules require their players to stay visible, so turning it off breaks them.

The option is there if you turn it off anyway. Streams then play without their video: the player keeps running in an invisible window, and the page is told it's still on screen.

The hidden player still downloads the video, at full quality on Twitch (a smaller player makes Twitch lower the quality mid-stream, and a hidden player can stall when it does). So it uses as much data as watching.

## Spotify in the background

Once you've connected Spotify (below), Radio Menu starts your stations through Spotify Connect. That plays them on the Spotify app on this Mac without its window ever showing. Your keyboard stays on the strip, and Spotify doesn't come forward. If Spotify isn't running, it's started hidden. This needs Spotify Premium.

Without a connection, Radio Menu tells the Spotify app what to play directly (macOS asks you once to allow this). Spotify then tries to pop up its window, and Radio Menu hides it again right away.

## Connecting Spotify

Spotify stations play without this, but Spotify's window pops up each time you pick one. Once connected, they play in the background, and the Spotify tab lists your own playlists.

Spotify doesn't let apps like this connect on their own, so you make a free Spotify developer app for Radio Menu to use. It takes about two minutes. The same steps are in Radio Menu under **Settings… › Spotify**.

1. Open the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard), sign in, and choose **Create app**.
2. Give it any name and description, and add this as its **Redirect URI**:
   ```
   http://127.0.0.1:43821/callback
   ```
3. Where it asks which APIs you'll use, tick **Web API**. Accept the terms and choose **Save**.
4. Spotify then shows your app's page. Copy its **Client ID**, then in Radio Menu open **Settings… › Spotify** (⌘, from the menu-bar icon) and paste it into step 4.
5. Choose **Connect Spotify**, then approve in your browser.

If you connected with an earlier version, Settings › Spotify shows **Reconnect**. Choose it once to approve the newer access: playing in the background, and seeing what you've played recently.

Notes:

- Spotify only runs these personal developer apps while the account that owns the app has **Premium**.
- Radio Menu asks to read your playlists, to see what you've played recently (to list it first), and to see and control what's playing (to start stations on this Mac).
- The sign-in is kept in `~/Library/Application Support/Radio Menu/spotify-token.json` (readable only by you). **Disconnect** deletes it.
- `docs/icon.png` works as the app icon on the Spotify dashboard.

## Settings

Everything is in the Settings window (⌘, from the menu-bar icon), and changes apply as you make them:

- **General**: the hotkey, how long to rest on a tile before it plays, shuffle, and which sources show (drag them into the order you want).
- **Keys**: the keys used while the strip is open.
- **Spotify**: connecting, how many recently played items the Spotify tab shows, and extra playlist, album or artist links.
- **Radio**: your stations, suggestions, and the station directory.
- **Streams**: your YouTube and Twitch streams.

It's all saved in `~/Library/Application Support/Radio Menu/config.json`. You can also edit that file by hand: General has buttons to open it and reload it.

## Build

```bash
./build.sh
open "build/Radio Menu.app"
```

Requires Xcode / Swift 5.9+ and macOS 14+. With Xcode 26 or later the build also includes the icon that macOS 26 and later show, which keeps its light background in the dark icon style. With an older Xcode the app gets a plain icon, and macOS repaints that one dark.

`build.sh` signs the app with your Apple Development certificate if you have one. It's free with any Apple ID, no paid membership needed: in Xcode, open **Settings › Accounts**, add your Apple ID, then choose **Manage Certificates › + › Apple Development**. With it, macOS remembers the permissions you give Radio Menu (such as controlling Spotify) from one build to the next. Without it, the app is signed ad hoc and macOS may ask again after each build. The first signed build may ask to use your keychain; choose **Always Allow**.

## Releases

To publish a new version, push a version tag, or open the repository's **Actions** tab, choose **Release**, then **Run workflow**:

```bash
git tag v0.4.1 && git push origin v0.4.1
```

GitHub builds the app for Apple silicon and Intel, signs it ad hoc, and attaches the zip to a new release with install steps. Use a new, higher version number each time: installed copies compare it to decide whether to update. The release commit's message (after its title) becomes the "what's new" text installed copies show.

The release also attaches `appcast.xml`, the feed installed copies check, and signs the zip with the project's update key ([Sparkle](https://sparkle-project.org)'s EdDSA key). Installed copies only install updates with that signature. The key's public half is `SUPublicEDKey` in `Info.plist`; the private half is in the maintainer's keychain and in the repository secret `SPARKLE_PRIVATE_KEY`, and the release fails without it. Don't lose it: copies already installed can only take updates signed with it. Builds you share yourself should be signed ad hoc too (`SIGN_IDENTITY=- ./build.sh`), not with your certificate: a certificate's name, usually your email address, can be read from the app.

Not affiliated with Rockstar Games, Spotify, YouTube, Twitch, Spinitron, or any of the radio stations. Station logos are loaded from each station's own website or its Spinitron page.
