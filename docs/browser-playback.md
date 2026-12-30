# Local playback in the browser

Foyer keeps its own player, timeline, chapters, version picker and track controls. For on-demand media the browser can now remux an original file as it plays. This path uses [Mediabunny](https://mediabunny.dev/guide/introduction) with Media Source Extensions. The Mac and iPhone builds use native MPVKit separately.

## Choosing the playback path

- Keep quality on **Original** to try the file directly. A compatible MP4 with the first audio track can go straight to the video element.
- For eligible Matroska, WebM, MOV or MP4 files, Foyer requests byte ranges, selects one video and one audio track, then packages the original video packets as fragmented MP4 for the browser. It seeks from a preceding keyframe and keeps a bounded buffer.
- Supported audio goes through unchanged. For incompatible AC-3, E-AC-3, DTS or TrueHD audio, Foyer loads the appropriate bundled WebAssembly decoder on demand. It uses a locally available AAC or Opus encoder, retaining the input channel count when possible. Conversion can be lossy. The channel count in playback details describes the stream supplied to the browser. It does not establish speaker layout or Atmos passthrough.
- Press **I** or choose **Playback details** to inspect the method, source metadata, audio conversion and presented video dimensions. If the local remux fails, use **Use Plex playback** or select another version. Explicit bitrate limits, unsupported containers, Dolby Vision profile 5 and subtitle burn-in can still request Plex processing. A server at capacity can refuse these requests.
- Live TV still uses the existing live stream path. This feature does not change channel tuning.

## Browser requirements

Use a secure origin or localhost for WebCodecs. The media host must permit cross-origin reads, byte ranges and access to response headers. The browser must decode the original video codec. HEVC, HDR and display behaviour vary by platform. The browser path does not implement mpv's Dolby Vision enhancement processing. Profile 5 is excluded from ordinary HEVC remuxing to avoid incorrect colours.

The decoder modules are part of the web build. No codec CDN is required. If supplying your own Content Security Policy, allow `'wasm-unsafe-eval'` for scripts and `blob:` for workers and media, as in `web/server/index.mjs`. The [AC-3](https://www.npmjs.com/package/@mediabunny/ac3), [DTS](https://www.npmjs.com/package/@mediabunny/dts) and [TrueHD](https://www.npmjs.com/package/@mediabunny/truehd) packages include their respective FFmpeg-based WebAssembly builds. Refer to the pinned packages for source, build steps and licence notices.

## Reproduce without a Plex account

Install the demo and web dependencies first and prepare the normal demo clips. From the repository root, generate the test files with FFmpeg and run the mock server with conversion disabled.

```sh
node demo/make-browser-fixtures.mjs
CLIPS="$PWD/demo/.cache/browser" DEMO_NO_TRANSCODE=1 node demo/server.mjs
```

In a second terminal, switch to the desired test file and start Foyer.

```sh
curl -H 'X-Plex-Token: demo' 'http://127.0.0.1:32499/demo/clip?truehd.mkv,960,540'
cd web && npm run dev
```

Open [the demo player](http://127.0.0.1:5199/play/161?demo&start=0). Check playback details, seek forward and back, then repeat with `aac.mkv`, `eac3.mkv` and `dts.mkv`. The synthetic file replaces the bytes of a catalogue entry, so the catalogue's description can differ from the test signal. The player reads the actual file's track headers.

```sh
curl -H 'X-Plex-Token: demo' 'http://127.0.0.1:32499/demo/playback-stats'
```

Part reads should increase while the number of conversion decisions and transcodes stays unchanged.
