# Live TV

Live TV is available from the Mac sidebar, the web navigation and the sign-in screen. On iPhone, choose the Live TV tab with or without a Plex or Kino.watch account. Each device or browser connects to one active source. Favourites stay local.

## Connecting a provider

1. Open **Live TV** and add a source. For Xtream Codes, use the server address including its scheme, port and any base path, such as `https://tv.example:8080`. Enter your username and password in the separate fields.
2. For M3U, enter an HTTP or HTTPS playlist address. If you have an XMLTV URL, provide it too. The playlist's `tvg-id` links stations to the XMLTV channel IDs. Use a plain XML feed across all platforms. The web server can also decompress gzip feeds.
3. Choose a group, search for a station by name or channel number, or use the star to save it. **Watch live** tunes the current broadcast. When a station has no schedule, you can still play it.
4. Use **Sources** to update a connection. Refresh after the provider changes the lineup or to update an imported XMLTV schedule. A failed replacement leaves the current source available.

### Playback

- The Mac app accepts both HTTP and HTTPS providers. Enter the exact scheme and port your provider gives you. Plain HTTP exposes account details and streams to observers on the network. Foyer uses the system libcurl library for explicitly HTTP Live TV feeds and keeps HTTPS requests on URLSession. It never retries a failed HTTPS connection over HTTP. Playback uses mpv. Choose HLS or MPEG-TS in the source settings. The live player has station switching, audio and subtitle selection. **Go live** opens a fresh connection.
- The web app uses native HLS where available, hls.js otherwise, and mpegts.js for compatible MPEG-TS sources. The browser needs to support the stream's codecs. There is no IPTV transcoder. Seeking and start-over depend on the available live buffer. On desktop, select a programme in **Guide** to preview its details or use the station name to tune in.
- The iPhone app permits user-supplied HTTP and HTTPS servers and uses AVPlayer. To accommodate arbitrary provider and CDN hostnames, its network exception applies to the iPhone application. Select HTTPS endpoints whenever available. Choose a provider that supplies Apple-compatible HLS. Rotate the iPhone to landscape during playback to watch full screen. Rotating upright restores the station header and guide without reopening the stream. The AVKit fullscreen button also works in portrait. A physical phone needs a reachable server, and localhost on the phone refers to the phone itself.

### Where the connection lives

On Apple devices the client fetches the provider directly. Stored source details use Keychain. On Mac the source is available to all Foyer profiles under the same Mac account. The web source is independent of Plex and Kino sign-in. Use **Sources → Disconnect** on a shared browser before leaving. Disconnecting ends the web session. Favourites use local station IDs and survive reconnection in that browser.

The browser sends source information to your Foyer server. It can open HTTP and HTTPS providers independently of the protocol used for the web app. HTTP between the server and the provider is unencrypted. Only connect through a server you trust. Use HTTPS for remote connections. Provider URLs can contain passwords, so keep them out of screenshots and logs. The Node server holds the source in process memory, sets an HttpOnly cookie and proxies playlists, artwork and media requests. The session lasts up to 24 hours and ends on server restart. Multi-instance deployments need session affinity and a reverse proxy must preserve the original Host header. Keep this personal server behind an access-controlled network. The default server blocks private destinations. Use `FOYER_ALLOW_LAN=1` only for a trusted local setup.

## Build the iPhone app

Requires Xcode, XcodeGen and an iOS 26 or newer destination. Run these commands from the repository root.

```sh
cd ios
xcodegen generate
xcodebuild -scheme FoyerLive -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build build
```

Open `ios/FoyerLive.xcodeproj` to select a simulator or configure your Apple development team for a physical iPhone. The project depends on the local FoyerKit package and shares its Plex, Kino, channel and IPTV implementations with Mac.

## Try the local demo

The test provider binds only to `127.0.0.1`. It generates 30,000 stations in 100 groups, with duplicate names, mixed string and numeric IDs, international text, missing logos and occasional gaps in the guide. It uses a single local test clip for all stations. The artwork illustrates the listings. An installation of FFmpeg is needed to prepare the clip.

In one terminal, from the repository root, start the provider.

```sh
cd demo
npm install
npm run prepare-media
npm run iptv
```

In another terminal, start the web client on loopback.

```sh
cd web
npm install --legacy-peer-deps
FOYER_ALLOW_LAN=1 VITE_IPTV_DEMO=1 npm run dev -- --host 127.0.0.1
```

Open [Live TV](http://127.0.0.1:5199/live) and choose **Try 30,000 stations**. This button is opt-in and development only. Alternatively, use the server URL `http://127.0.0.1:32500` with username `demo` and password `demo` on Mac, the iOS simulator or web. The native Debug builds accept the launch argument `--live-demo`. Search for **Last Horizon 30000** to play the last station. The station number is 30100 because the first station starts at 101.

## Reproduce the checks

After preparing the local media and installing dependencies, run the following from the repository root. The Node checks start their own temporary servers and require no account.

```sh
(cd web && npm test && npm run build)
(cd demo && npm test)
node demo/check-iptv.mjs
node demo/check-iptv.mjs --heavy
node demo/check-iptv.mjs --m3u
(cd mac/FoyerKit && swift test)
```

With the local provider on port 32500, run `(cd mac/FoyerKit && FOYER_TV_PORT=32500 swift test)` to exercise the real Swift networking path as well.

The heavy check generates about 86 MiB of JSON before gzip, including nested metadata and escaped strings, and delays each programme request by 180 ms. It probes the server during import, checks the last page, partial-name searches, filters, favourites, cached listings, HLS media and disconnect. The M3U check uses the same 30,000 stations with 88,989 XMLTV listings. Timings cover localhost HTTP operations. Remote latency, provider limits, codec support and device memory vary.

## Scale and limits

- Xtream live imports read the provider's catalogue once per connection or refresh. Foyer requests short schedules only for stations in view, with up to four provider requests in flight per source and a bounded cache. Tuning starts when you pick a station. Artwork and guide previews do not open additional live video streams.
- The web server processes each catalogue in a worker, caps input size at 96 MiB after decompression, and allows up to 150,000 distinct live stations and 5,000 groups. The UI uses 64-station pages and renders just the visible rows plus a small margin. The server permits up to eight active sessions and two concurrent imports. It retains up to 12 XMLTV programmes per station in the next 12 hours, with a total cap of 240,000.
- The native apps filter off the main thread and lazily build station rows. They accept up to 96 MiB of Xtream data, 64 MiB of M3U and 192 MiB of XMLTV. Native XMLTV parsing retains up to 16 entries per station in the next eight hours.

## Browsing large provider lineups

Use the category browser to search a group or narrow by region. The station search also accepts city names, channel numbers and quality labels. Foyer keeps the original stream ID when it separates a provider prefix, bracketed market or quality suffix from a station name. A decorative separator surrounded by repeated hash marks is excluded from the lineup.

On Mac, pin categories for quick access and use the **Feed** menu to choose another version of a station in the same group and market. The layout menu offers a grid and **Show each feed separately**. Selecting a different feed uses its own schedule, station number and favourite. Missing programme artwork leaves room for more stations. On web, duplicate feeds have separate numbers. On iPhone, the category browser and search work from the Live TV screen.

To test with repeated logos, mixed-quality streams, decorative labels and sparse schedules, start a second local provider after preparing the demo media.

```sh
cd demo
VARIED=1 PORT=32504 npm run iptv
```

The fixture has 52,000 entries across 932 categories, including one separator. In the web development setup above, open [the varied lineup](http://127.0.0.1:5199/live?varied) and choose **Explore 932 groups**. An existing connection stays active until you disconnect it or replace the source. The same test source is available on Mac and the iPhone simulator at `http://127.0.0.1:32504` using `demo` for both login fields. Search for `US metro` in categories and `Boston` in stations.
