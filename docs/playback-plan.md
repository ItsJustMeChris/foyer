# Playback and platform plan

Written 2026-12-30. Goal, from the user: support every format on every device without needless
transcoding or sync problems; prefer true passthrough wherever the device has it. Main targets are
Apple TV and Nvidia Shield (and other powerful boxes), as well as the Mac and web apps.
They listen on Mac speakers, headphones, a receiver and a soundbar.

## Rules for every app

1. **Audio:** pass the original bitstream through when the device *and* the connected output accept it.
   Otherwise decode locally to multichannel PCM. Ask Plex to convert audio only when neither works.
2. **Video:** play the original file. Transcode only if the device can't decode it, the connection
   can't carry it, or the user chose a lower quality.
3. If only the audio is unplayable, convert only the audio and copy the video.
4. Decide from the output connected now, and decide again when it changes (headphones to receiver).
5. Never claim a format in the interface that isn't really being output. The stats overlay shows source,
   what is being output, and why (passthrough / decoded / converted by Plex).
6. If a path fails, fall to the next one at the same position. No silent stalls.

Keep the decision a pure function, `(media streams, device + output capabilities, settings) -> plan`,
with shared JSON fixtures in `shared/fixtures/playback.json` run by Swift, TypeScript and later Kotlin tests,
the same way matching works today.

## What was checked

| Finding | Evidence |
|---|---|
| mpv 0.42 reconstructs Dolby Vision profile 7 FEL in `gpu-next`, on by default | [PR 17932](https://github.com/mpv-player/mpv/pull/17932), [0.42 release](https://github.com/mpv-player/mpv/releases/tag/v0.42.0), `vf=format=enhancement-layer` in its manual |
| MPVKit 1.1.1, which Foyer pins, ships mpv 0.42, FFmpeg 9.1 and libplacebo 7.387 | [MPVKit releases](https://github.com/mpvkit/MPVKit/releases) |
| The FEL code is in our binary | `dovi_split`, `enhancement-layer`, `enhancement_pair` found in the Dev build's `Foyer.debug.dylib` |
| Not proven: that FEL plays correctly or in real time in Foyer | No FEL file has been tried |
| Known mpv FEL bugs: Android `mediacodec` stalls; audio track switches are delayed; `fps` filter misbehaves | mpv issues [18937](https://github.com/mpv-player/mpv/issues/18937), [18869](https://github.com/mpv-player/mpv/issues/18869), [18995](https://github.com/mpv-player/mpv/issues/18995) |
| No public "send this bitstream" API turned up in the installed macOS or tvOS SDK headers | `AVAudioContentSource_Passthrough`, the basis of the tvOS 26 passthrough reports, is a tag in the audio *encoder* settings. Header search only, Swift-only interfaces not searched |
| **No passthrough is possible with the MPVKit build we use, on Mac or Apple TV.** Its FFmpeg is built with `--disable-muxers` and leaves out `spdif`, which mpv needs to wrap Dolby and DTS for a receiver | Tested 2026-12-30: with `audio-spdif=ac3`, mpv opens its passthrough decoder, puts out nothing and never falls back, so the track is silent. `nm` shows no `ff_spdif_muxer` in `Libavformat` |
| macOS reports Dolby and DTS outputs with one format ID (`cac3`), so an app can't tell that a soundbar takes one but not the other | mpv 0.42 `ao_coreaudio_utils.c`, which treats all compressed formats alike |
| AetherEngine (Swift, LGPL-3.0 with App Store exception) claims MKV to AVPlayer with Dolby Vision and DD+ Atmos on tvOS | [README](https://github.com/superuser404notfound/AetherEngine); its own claims, untested. It says TrueHD bitstreaming needs an undocumented tvOS property and isn't for App Store builds |
| Media3 1.12 beta falls back to the HEVC base layer for profile 7 | [Release notes](https://developer.android.com/jetpack/androidx/releases/media3) |

## Expected result per device

These are targets to test, not confirmed results.

| | Mac | Apple TV 4K | Shield Pro | Web |
|---|---|---|---|---|
| Main engine | mpv | AVPlayer for DV 5/8 and DD+ Atmos, mpv for the rest | Media3 with hardware decoders, mpv fallback | Browser, hls.js |
| DV 5 / 8 | mpv colour mapping | True DV output | True DV output | Browser dependent |
| DV 7 FEL | mpv reconstruction, HDR10-style output | Same, if fast enough; else base layer | DV or HDR10 base layer; FEL doubtful | Base layer or Plex |
| TrueHD, DTS-HD MA | Lossless PCM | Lossless PCM | Passthrough, else PCM | Plex converts audio only |
| TrueHD Atmos, DTS:X | PCM, no height objects | PCM, no height objects | Passthrough with objects | Plex converts audio only |
| DD+ Atmos | AVPlayer route | AVPlayer route | Passthrough | Browser dependent |

## Order of work

### 0. Finish what is already promised
Player resize, HDR brightness, duplicates and quality banner, sidebar, search shimmer, then the web app.
Nothing below goes ahead of these. HDR output must be right before any Dolby Vision or FEL work is judged.

### 1. Mac: prove the formats with real files
- Fix HDR first, then test one file each of HDR10, HDR10+, DV 5, DV 8.1, DV 7 MEL, DV 7 FEL, AV1,
  DTS-HD MA, DTS:X, TrueHD Atmos, DD+ Atmos and PGS. The user's library is the source; ask them to pick
  or approve files, and only read them.
- **FEL:** on one FEL film, compare the same frame with `vf=format=enhancement-layer=yes` and `=no`.
  They should differ. Log dropped frames, decoder and GPU time for a few minutes at 4K. Check against
  `vs-nlq` output for the same frame if the visual result is in doubt.
- Test audio track switching on dual-layer files because of issue 18869.
- The stats overlay now has a "Sound out" row with what really leaves the Mac. Add the reason once there is more than one route.
- **Passthrough setting: removed on 2026-12-30**, because it silenced Dolby tracks (see above). Bringing it back needs our own
  MPVKit build with `--enable-muxer=spdif`. Then offer Off / Dolby / Dolby and DTS instead of Automatic, list only what the output
  has room for (48 kHz × 2 channels for DD and DTS, 192 kHz × 2 for DD+, 192 kHz × 8 for TrueHD and DTS-HD), and follow the output
  when it changes: mpv applies `audio-spdif` during playback. Until then the Mac sends decoded PCM, which is lossless over HDMI
  apart from Atmos and DTS:X height, but only stereo over optical.
- Label versions "Dolby Vision FEL" in the version menu when the streams say so (`DOVIELPresent`,
  `DOVIProfile` 7). Plex may not tell MEL from FEL, so don't guess.

**Done when:** each format has a tested row in this file, with source, output and dropped frames.

### 2. Second engine on the Mac
Put `PlayerModel` behind a small `PlaybackEngine` protocol (load, play, seek, tracks, position, stats).
Add an AVPlayer engine for DV 5/8 and DD+ Atmos, fed by a local repackage to fMP4 with no re-encoding.
Spend a day trying AetherEngine before writing our own: check its quality, licence and size.
Keep mpv as the default for everything else and as the fallback.

**Done when:** a DD+ Atmos film plays with spatial audio on AirPods, and a DV 8.1 file plays, seeks and
switches tracks through AVPlayer without Plex transcoding.

### 3. Apple TV app
- Add tvOS to `FoyerKit` and share the channels, matching and both engines. New focus-based interface,
  not the Mac views scaled up.
- Match the TV's dynamic range and frame rate to the content (`AVDisplayManager`).
- Send DD+ Atmos through AVPlayer; TrueHD and DTS-HD as multichannel PCM.
- Measure FEL on the real box. If it can't hold frame rate, turn the enhancement layer off for that device.
- Don't use undocumented Apple properties for TrueHD passthrough.

**Needs from the user:** an Apple TV to test on, and an Apple Developer account for lasting installs.

### 4. Shield app
- Kotlin, Compose for TV and Media3. Reuse `shared/` (channels and fixtures).
- Read the connected output's audio capabilities; pass through TrueHD, DTS-HD, DTS:X, DD+ when offered.
- Hardware Dolby Vision, with refresh-rate matching. Handle profile 7 through the HEVC base layer first,
  then try conversion to 8.1 with `libdovi`.
- Check on hardware whether the reported red push happens with our player. No HDR10+ or AV1 on Shield.
- Don't rely on mpv FEL here: issue 18937 is a stall on exactly this path.

**Needs from the user:** the Shield and its receiver or TV for testing.

### 5. Web
Detect what the browser can play (`MediaCapabilities`), copy the video and convert only the audio when
that is all that's wrong. No FEL or passthrough.

## Limits to state plainly
- TrueHD Atmos and DTS:X height objects only survive where the bitstream can be passed through.
- FEL output is the reconstructed picture shown as HDR, not a Dolby Vision signal.
- Lossless formats need eARC or direct HDMI; optical and basic ARC can't carry them.
- Code licences don't settle Dolby or DTS patents and trademarks. Get advice before distributing.
