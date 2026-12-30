# Foyer

Foyer plays films, series and live TV on [iPhone](#iphone-app), Mac and the web. For films and series, sign in with Plex or [configure Kino.watch](#kinowatch). [Live TV](#live-tv) works independently. Emby and Jellyfin are placeholders.

## Live TV

Choose **Live TV** on the sign-in screen or in the main navigation. On the web, you can open `/live` directly. Choose **Add IPTV source** and enter your Xtream Codes server URL, username and password, or an M3U playlist URL with an optional XMLTV guide URL. Only connect sources you trust and are authorised to use.

**On now**, **Guide** and **Favourites** share search and group filters. Playback opens one station at a time. **Sources** manages the active connection. Live stations stay separate from the Channels built from your Plex library. The integration covers live streams. Provider VOD, recordings and catch-up archives are outside this release.

See [Live TV setup and the 30,000-station test](docs/live-tv.md) for the iPhone build, credential storage, player support, limits and reproducible checks.

## Plex libraries

- **Channels** turn lists and studios into small streaming services made of your own library, each with its own colour, lettering, opening, rows and Top 10. Sources can be MDBList, Trakt, TMDB (including a service's whole catalogue), Radarr import lists, RSS and Atom feeds (including a Letterboxd member's diary and your Plex watchlist), other JSON lists, Plex collections, studios, or a file.
- **IMDb lists** — Paste a public list link, an `ls…` ID or a public watchlist link into a channel. Foyer sends the canonical IMDb address to [Watcharr](https://watcharr.lunarwerx.com/) as a guest and reads its latest snapshot. A new list can take a couple of minutes. Follow the list on Watcharr for automatic updates. IMDb Top 250 film and TV chart links use the same MDBList feeds as the Top 250 channel. You can still import a CSV locally for private lists.
- **Browse** in each library has rows picked from your own titles, such as unwatched hidden gems, best in 4K HDR, decades, genres and studios, with Plex's rows underneath. Some change daily.
- **Each title once.** When a film is in several libraries there's one poster, and the best copy plays first. You can pick another copy on the film's page or in the player, or turn this off in Settings.
- **Quality banners** on anything you own more than one copy of, and on everything in search.

## Kino.watch

Foyer uses [Kino's OAuth device flow](https://kinoapi.com/authentication.html). Request a client ID and client secret for Foyer from the support address on that page. A viewer account and an OAuth app registration serve different purposes. Enter account credentials only on Kino's verification page.

- On Mac, choose **Sign in with Kino.watch**. The first time, enter Foyer's client ID and secret. After approval the app remembers the secret and session tokens in Keychain. **Configure Kino.watch** lets you replace the registration. Signing out clears the session and keeps the app registration.
- On the web, set `FOYER_KINO_CLIENT_ID` and `FOYER_KINO_CLIENT_SECRET` in the Foyer server environment before starting it. The same variables work for Vite development and the Mac executable. Never prefix the secret with `VITE_`. Only use the web app on localhost or over HTTPS. The Node server keeps Kino tokens in memory and sets an HttpOnly session cookie. Restarting it requires signing in again. Run one server instance or use sticky sessions.
- Open Kino.watch from the sign-in screen and enter the displayed code. Leave Foyer open while it checks approval. Use your own subscription for playback.

Kino supports paged film and series catalogues, home shelves, search, seasons, episodes, available versions, direct HTTPS video or HLS, next episode and playback progress. Media loads directly from Kino's media hosts. Browser playback depends on codec and cross-origin support. On Mac, Channels search Kino for titles from their configured lists when opened. Each channel checks up to 48 titles across its sources. A24 and Studio Ghibli use public MDBList title lists because Kino has no studio filter. Playlist editing, the Plex watchlist, server transcoding and full-library indexing remain available with Plex.

The provider interfaces live in `mac/FoyerKit/Sources/FoyerKit/MediaProvider.swift` and `web/src/providers/provider.ts`. Both apps use `shared/fixtures/kino.json` for offline tests. The web device flow and permitted API operations are in `web/server/kino.mjs`. The Mac client connects to Kino directly.

## Skip Intro

Click **Skip Intro** or press Return during an opening sequence. The ring follows playback and the button comes back if you rewind. Skipping is manual. A title’s own intro markers take priority.

On Mac and web, **Settings → Playback → Find missing intros with TheIntroDB** is on by default. When you play a film or episode without an intro marker, Foyer asks [TheIntroDB](https://theintrodb.org/docs) for timings using a TVDB, IMDb or TMDB ID, season and episode numbers when applicable, and the runtime when known. No API key is needed. Playback continues if timings are unavailable. You can disable the lookup and keep using Plex’s own markers.

In the Mac player, **P** pins the window on top and **F** toggles full screen. Double-click the picture to toggle full screen. The pin returns when you exit. Minimize keeps the video playing. Use the arrow keys and Return in the player panels, and Escape to go back or dismiss them. In the web player, **P** opens picture in picture on supported browsers.

## iPhone app

Select Home to connect Plex or Kino.watch. Choose Live TV to watch an existing IPTV source without signing into a library. The app keeps the original Live TV bundle identifier, source Keychain item and favourites. Your film account uses separate device-only Keychain entries.

- Home combines featured titles, Continue Watching, Channels and library shelves. The account button opens Settings, including profile and server selection, copy preferences, playback quality and list connections.
- Library includes section browsing, sorting and filters, collections, playlists and a Plex watchlist when available. Search finds films, series and matching stations.
- On a title, choose a version or season. Playback supports resume, chapters, audio and subtitle options, skip markers, playback speed, next episode, AirPlay and picture in picture on supported devices.
- With **Plex quality → Original**, the iPhone reads the file directly. It uses the same [MPVKit](https://github.com/mpvkit/MPVKit) dependency as Mac for MKV, complex audio, image subtitles and Dolby Vision profile 7. Compatible files use AVPlayer, with a local mpv fallback. To force mpv for every original, enable **Always use mpv for originals**. A bitrate limit, even 4K at 40 Mbps, requests Plex conversion. Playback settings identify the renderer and the source format separately.
- AirPlay video and picture in picture use the AVPlayer path. Live TV uses AVKit with a single playback session across fullscreen transitions. The local mpv path decodes audio on the device. Dolby Vision metadata describes the source and does not certify the display mode, profile 7 enhancement-layer playback or audio passthrough.
- The signed iPhone app includes the Mozilla root bundle used for mpv HTTPS verification. Update `ios/App/VideoRoots.pem` and its accompanying source, checksum and licence notice together when refreshing the bundle.

Build with XcodeGen and Xcode for iOS 26 or later. Follow the [iPhone build steps](docs/live-tv.md#build-the-iphone-app). For simulator UI tests start both local demo servers, then run the FoyerLive scheme’s tests. Debug builds support `--demo` for the local film library and `--live-demo` for the local station catalogue. No accounts are needed for those tests. Run the demo film server with `DEMO_NO_TRANSCODE=1 node demo/server.mjs` from the repository root to check playback when Plex has no conversion capacity. The direct playback test checks that neither a conversion decision nor a transcode was requested.

## Mac app

Needs macOS 26, Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

    cd mac && ./build.sh Release
    open build/dd/Build/Products/Release/Foyer.app

Plays files with [mpv](https://github.com/mpvkit/MPVKit), so nearly everything plays without the server converting it, including HDR on displays that support it. Builds are signed for this Mac only, so macOS may ask once after each build whether Foyer can use its saved sign-in.

## Web app

    cd web
    npm install --legacy-peer-deps
    npm run build && npm start        # http://localhost:8080

Or in Docker, from this folder: `docker build -f web/Dockerfile -t foyer . && docker run -p 8080:8080 foyer`

The browser talks to Plex directly. Foyer's server serves the web app, handles Kino device sessions, fetches public lists and proxies Live TV sources and playback. Both proxies refuse private network addresses unless Foyer starts with `FOYER_ALLOW_LAN=1`. Trakt, TMDB and Radarr keys stay in the browser and go straight to those services.

At **Original** quality the web player first tries native playback. For MKV or incompatible audio it can read the original file in ranges, copy the video into fragmented MP4, and convert only the selected audio track locally. **Playback details** (press **I**) shows the active path. See [browser playback](docs/browser-playback.md) for codec support, fallback behaviour and test fixtures.

| Variable | Default | |
|---|---|---|
| `PORT` | `8080` | |
| `HOST` | `0.0.0.0` | Address to listen on |
| `FOYER_ALLOW_LAN` | off | `1` lets lists and Live TV sources use private addresses |

## Channel openings

Every built-in channel has its own opening, drawn by Foyer. The streaming services' real logos and animations aren't included, because they belong to those services. To use a clip of your own, edit a channel and choose **Opening → Your own clip**.

## Layout

    mac/      Mac app (App/) and its library (FoyerKit/)
    ios/      Native iPhone app with FoyerKit, AVPlayer and MPVKit
    web/      Web app (src/) and the small server that hosts it (server/)
    shared/   Channel presets, and test cases both apps are checked against
    demo/     Local Plex and IPTV test servers with synthetic data

Tests: `cd mac/FoyerKit && swift test`, and `cd web && npm test`.

Demo: `cd demo && npm install && npm run prepare-media && npm start`, then `cd web && npm run dev` and open <http://localhost:5199/?demo>.
