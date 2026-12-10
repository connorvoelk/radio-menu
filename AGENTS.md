# AGENTS.md

Radio Menu is a macOS menu-bar app (Swift, SwiftUI + AppKit, Swift Package Manager). See `docs/VISION.md` for what it's for and `GLOSSARY.md` for its words.

## Build and check

- Build: `./build.sh`, then `open "build/Radio Menu.app"`. Needs Swift 5.9+ and macOS 14+.
- There are no automated tests. Check a change by building it and by the app's own render flags (see `Sources/RadioMenu/main.swift`):
  - `RadioMenu --snapshot out.png [--tab N] [--position N] [--off] [--covers]` renders the strip over a fake desktop.
  - `RadioMenu --logo-sheet out.png` draws every built-in and suggested station's tile.
  - `RadioMenu --icon-preview out.png` shows the menu-bar and app icons.
  - The binary is at `.build/release/RadioMenu` (or inside `build/Radio Menu.app/Contents/MacOS/`).
- Look at the PNG you render before saying a UI change works.

## Pull requests

Every pull request ends with a **How to test** section for the maintainer, who tries it by hand before merging:

- how to build and open it (usually `./build.sh && open "build/Radio Menu.app"`);
- anything to set up first: a setting, a station to add, reconnecting Spotify for a new scope;
- a checklist of things to try, each with the keys or clicks and what should happen;
- what must still work as before (other sources, one thing playing at a time, the hotkey).

## Rules

- Keep the deployment target at macOS 14. Don't add dependencies beyond Sparkle without asking.
- The user's settings live in `~/Library/Application Support/Radio Menu/config.json`. New fields in `Config` must decode from older files (give them defaults).
- Only one thing plays at a time; anything that starts playback must keep that true (see `Player`).
- Never commit or print Spotify tokens, client IDs, or the Sparkle private key. Don't touch `SUPublicEDKey` in `Info.plist`.
- Don't change `.github/workflows/release.yml`, `appcast.py` or `verify-update.swift` unless the Issue is about releases: a broken release can strand installed copies.
- The README is the user manual. When a change alters what the user sees or does, update the README in the same pull request, in its plain, second-person style.
- Commit titles are short and say what changed for the user ("Drag to reorder sources"). A release commit's body becomes the "what's new" text.
- Not affiliated with Rockstar, Spotify, YouTube or Twitch: don't bundle their art or audio; logos and covers are loaded at runtime.
