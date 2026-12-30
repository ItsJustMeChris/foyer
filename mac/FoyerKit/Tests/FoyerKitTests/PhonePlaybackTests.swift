import Foundation
import Testing
@testable import FoyerKit

private func file(_ json: String) throws -> MediaVersion {
    try JSONDecoder().decode(MediaVersion.self, from: Data(json.utf8))
}

private func route(_ media: MediaVersion, _ quality: PlaybackQuality = .original,
                   external: Bool = false) throws -> PhonePlaybackPath {
    let part = try #require(media.parts.first)
    return PhonePlaybackPath.choose(media: media, part: part, quality: quality, hasExternalSubtitle: external)
}

@Test func phonePrefersDirectPlayback() throws {
    for container in ["mp4", "M4V", "mov", "hls", "m3u8"] {
        for audio in ["aac", "ac3", "eac3", "alac", "mp3"] {
            let media = try file(#"{"container":"\#(container)","videoCodec":"h264","audioCodec":"\#(audio)","Part":[{}]}"#)
            #expect(try route(media) == .native)
            #expect(try route(media, external: true) == .local)
        }
    }
    // Kino streams may only have a URL and no codec or container metadata.
    let hls = try file(#"{"Part":[{"key":"https://video.example/show.m3u8?quality=1080"}]}"#)
    #expect(try route(hls) == .native)
    let raw = try file(#"{"videoCodec":"h264","Part":[{"file":"/Movies/A film.mp4"}]}"#)
    #expect(try route(raw) == .native)
    let unknown = try file(#"{"container":"mp4","Part":[{}]}"#)
    #expect(try route(unknown) == .local)
    let mkv = try file(#"{"container":"mp4","videoCodec":"hevc","audioCodec":"aac","Part":[{"container":"mkv"}]}"#)
    #expect(try route(mkv) == .local)
    for quality in PlaybackQuality.allCases where quality != .original {
        #expect(try route(raw, quality) == .plex)
        #expect(try route(mkv, quality, external: true) == .plex)
    }
}

@Test func phoneKeepsUnsupportedTracksLocal() throws {
    for codec in ["truehd", "dca", "dca-ma", "dts", "DTS-HD MA", "opus", "vorbis"] {
        let media = try file(#"{"videoCodec":"hevc","audioCodec":"\#(codec)","Part":[{"container":"mp4"}]}"#)
        #expect(try route(media) == .local)
    }
    let alternate = try file(#"""
    {"videoCodec":"hevc","audioCodec":"aac","container":"mp4","Part":[{"Stream":[
      {"streamType":"2","codec":"aac","selected":"1"},
      {"streamType":2,"codec":"truehd","selected":false}]}]}
    """#)
    #expect(try route(alternate) == .local)
    for codec in ["pgs", "ass", "ssa", "srt", "vobsub", "hdmv_pgs_subtitle", "mov_text", "webvtt"] {
        let media = try file(#"{"videoCodec":"h264","container":"mp4","Part":[{"Stream":[{"streamType":3,"codec":"\#(codec)"}]}]}"#)
        let supported = ["mov_text", "webvtt"].contains(codec)
        #expect(try route(media) == (supported ? .native : .local))
    }
    let sidecar = try file(#"{"videoCodec":"h264","container":"mp4","Part":[{"Stream":[{"streamType":3,"codec":"vtt","key":"/sub"}]}]}"#)
    #expect(try route(sidecar) == .local)
    for video in [#""codec":"vp9""#, #""codec":"h264","bitDepth":"10""#, #""codec":"hevc","bitDepth":12"#,
                  #""codec":"hevc","chromaSubsampling":"4:4:4""#, #""codec":"h264","profile":"high 10""#] {
        let media = try file(#"{"videoCodec":"hevc","container":"mp4","Part":[{"Stream":[{"streamType":1,\#(video)}]}]}"#)
        #expect(try route(media) == .local)
    }
}

@Test func phoneDolbyVisionSourceMetadata() throws {
    let dv = try file(#"""
    {"container":"mp4","videoResolution":"4k","videoCodec":"hevc","audioCodec":"eac3","Part":[{"Stream":[
        {"streamType":1,"DOVIPresent":1,"DOVIProfile":"7","DOVIBLPresent":"true","DOVIELPresent":"1",
         "DOVIRPUPresent":true,"colorPrimaries":"bt2020","colorTrc":"smpte2084","colorSpace":"bt2020nc",
         "bitDepth":"10","chromaSubsampling":"4:2:0"}]}]}
    """#)
    let stream = try #require(dv.parts.first?.streams(.video).first)
    #expect(stream.doviProfile == 7)
    #expect(stream.doviBLPresent == true && stream.doviELPresent == true && stream.doviRPUPresent == true)
    #expect(stream.bitDepth == 10 && stream.colorPrimaries == "bt2020" && stream.colorSpace == "bt2020nc")
    #expect(stream.isHDR)
    #expect(dv.sourceVideoLabel == "4K · HEVC · 10-bit · Dolby Vision P7 + EL")
    #expect(try route(dv) == .local)
    #expect(try JSONDecoder().decode(MediaVersion.self, from: JSONEncoder().encode(dv)) == dv)
    for profile in [5,7,8] {
        let singleLayer = try file(#"""
        {"container":"mp4","videoCodec":"hevc","Part":[{"Stream":[{"streamType":"1",
        "DOVIProfile":\#(profile),"DOVIBLPresent":1,"DOVIELPresent":0,"DOVIRPUPresent":"TRUE"}]}]}
        """#)
        #expect(singleLayer.sourceVideoLabel == "HEVC · Dolby Vision P\(profile)")
        #expect(singleLayer.parts.first?.streams(.video).first?.doviELPresent == false)
        #expect(try route(singleLayer) == (profile == 7 ? .local : .native))
    }
}

@Test func phoneHDRAndOlderLibraryIndexes() throws {
    for (transfer, label) in [("smpte2084","HDR10"),("arib-std-b67","HLG"),("HLG","HLG")] {
        let media = try file(#"{"videoCodec":"hevc","container":"mov","Part":[{"Stream":[{"streamType":1,"colorTrc":"\#(transfer)","bitDepth":10}]}]}"#)
        #expect(media.sourceVideoLabel == "HEVC · 10-bit · " + label)
        #expect(try route(media) == .native)
    }
    let legacy = Data(#"""
    {"ratingKey":"80","title":"Ice","type":"movie","Media":[{"id":13,"videoCodec":"hevc","container":"mp4",
     "Part":[{"key":"/file","Stream":[{"streamType":1,"id":17,"DOVIPresent":true,"selected":false,"forced":false}]}]}]}
    """#.utf8)
    let item = try JSONDecoder().decode(MediaItem.self, from: legacy)
    let media = try #require(item.versions.first)
    let stream = try #require(media.parts.first?.streams(.video).first)
    #expect(stream.doviProfile == nil && stream.doviBLPresent == nil && stream.doviELPresent == nil && stream.doviRPUPresent == nil)
    #expect(media.sourceVideoLabel == "HEVC · Dolby Vision")
    #expect(try JSONDecoder().decode(MediaItem.self, from: JSONEncoder().encode(item)) == item)
    let unknown = try file(#"{"videoCodec":"hevc","Part":[{"Stream":[{"streamType":1,"DOVIProfile":"nan","DOVIELPresent":"unknown","bitDepth":"10"}]}]}"#)
    #expect(unknown.sourceVideoLabel == "HEVC · 10-bit")
    #expect(unknown.parts.first?.streams(.video).first?.doviELPresent == nil)
}
