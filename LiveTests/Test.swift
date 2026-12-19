import Foundation
import AVFoundation
import Speech

@main struct Test {
    static func main() async throws {
        var text = LectureText()
        text.accept("hello", final:false)
        text.accept("hello world", final:true)
        text.accept("a second sentence", final:false)
        precondition(text.full == "hello world\na second sentence")
        let bridge = LectureBridge()
        precondition(bridge.selected.isEmpty)
        bridge.pinned = bridge.snippet(text)
        text.accept("I have a new thought", final:true)
        precondition(!bridge.snippet(text).contains("new thought"))
        bridge.reset()
        text.accept(String(repeating:"word ",count:1000), final:false)
        for cap in [600,1600,3200] { bridge.cap = cap; precondition(bridge.snippet(text).count == cap) }
        print("PASS partial / final / pin / cap / default off")
        for cli in ["codex","claude"] {
            let dir = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("student's study").appendingPathComponent(cli)
            let command = try LectureBridge.prepare(cli,directory:dir)
            precondition(FileManager.default.isExecutableFile(atPath:command.path))
        }
        print("PASS both CLI configurations created by Swift")
        var gain: Float = 1
        let quiet = [Float](repeating:0.005,count:480)
        for _ in 0..<20 { _ = LiveAudio.adjusted(quiet, gain: &gain) }
        precondition(gain > 7.9 && gain <= 8 && quiet[0] == 0.005)
        let loud = LiveAudio.adjusted([0.97,-0.99], gain:&gain)
        precondition(loud == [0.97,-0.99] && gain == 1)
        print("PASS gain / clipping / original untouched")
        let fmt = AVAudioFormat(commonFormat:.pcmFormatInt16, sampleRate:16000,channels:1,interleaved:false)!
        let pipe = LiveAudio(format:fmt,boost:true) { message in fatalError(message) }
        let target = URL(fileURLWithPath:CommandLine.arguments[1])
        let relay = CaptionRelay()
        let tap = SystemAudioCapture(muted:false,clockUID:"mock",url:target) { floats,rate in relay.forward(floats,rate:rate) }
        var canWrite = true
        do { try tap.beginExample(rate:48000) } catch {
            print("AAC unavailable",error)
            canWrite = false
        }
        let count = Task {
            var frames = 0
            for await input in pipe.stream { frames += Int(input.buffer.frameLength) }
            return frames
        }
        let wave = (0..<480).map{ Float(sin(Double($0)*2*Double.pi*400/48000)*0.01) }
        for k in 0..<120 {
            if k == 20 || k == 80 { relay.set { data,rate in pipe.feed(data,rate:rate) } }
            if k == 60 || k == 100 { relay.set(nil) }
            if canWrite { tap.exampleChunk(wave) } else { pipe.feed(wave, rate:48000) }; try await Task.sleep(for:.milliseconds(10)) }
        let err: Error? = !canWrite ? nil : await withCheckedContinuation { continuation in tap.stop { continuation.resume(returning:$0) } }
        pipe.finish()
        let frames = await count.value
        print("input duration 1.2 · saved",tap.recordedSeconds,"· recognition frames",frames)
        precondition((9320...9730).contains(frames))
        print("PASS captions OFF/ON/OFF/ON/OFF with 0.6s of PCM in 1.2s of recorded audio")
        precondition(canWrite)
        if let err { throw err }
        guard tap.recordedSeconds > 1.1 else { throw LiveIssue("writer lost frames") }
        let asset = AVURLAsset(url:target)
        let duration = try await asset.load(.duration).seconds
        let tracks = try await asset.loadTracks(withMediaType:.audio)
        print("file duration",duration,"tracks",tracks.count,"raw",tap.rawAudio)
        precondition((1.09...1.31).contains(duration) && tracks.count == 1)
        print("PASS file + PCM streaming")
    }
}
