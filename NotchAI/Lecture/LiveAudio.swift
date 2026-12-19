@preconcurrency import AVFoundation
import Speech
import Foundation

struct LiveIssue: LocalizedError {
    var text: String
    var errorDescription: String? { text }
    init(_ text: String) { self.text = text }
}

// Only the recognition copy receives gain. The recorder always sees the original samples.
final class LiveAudio: @unchecked Sendable {
    let stream: AsyncStream<AnalyzerInput>
    private let sink: AsyncStream<AnalyzerInput>.Continuation
    private let queue = DispatchQueue(label: "lecture.convert", qos: .userInitiated)
    private var converter: AVAudioConverter?
    private var pending = [Float]()
    private var currentRate = 0.0
    private var gain: Float = 1
    private let boost: Bool
    private let format: AVAudioFormat
    private let issue: @Sendable (String) -> Void
    private var warned = false
    init(format: AVAudioFormat, boost: Bool, issue: @escaping @Sendable (String) -> Void) {
        (stream, sink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(48))
        self.format = format
        self.boost = boost
        self.issue = issue
    }
    static func adjusted(_ floats: [Float], gain: inout Float) -> [Float] {
        let rms = sqrt(floats.reduce(Float.zero){ $0 + $1 * $1 } / Float(max(1,floats.count)))
        let target: Float = rms < 0.0005 ? 1 : min(8, max(1, 0.05/rms))
        gain = target < gain ? target : gain + (target - gain) * 0.35
        return floats.map { max(-1,min(1,$0 * gain)) }
    }
    func feed(_ samples: [Float], rate: Double) {
        guard !samples.isEmpty, rate > 0 else { return }
        queue.async { [self] in
            if currentRate != rate {
                flush()
                currentRate = rate
                if let src = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) {
                    converter = AVAudioConverter(from: src, to: format)
                    converter?.primeMethod = .none
                }
            }
            pending.append(contentsOf: samples)
            if Double(pending.count) >= rate * 0.04 { flush() }
        }
    }
    func finish() { queue.sync { flush(); sink.finish() } }
    private func warn() {
        if !warned { warned = true; issue("인식 입력이 밀리거나 변환에 실패했어요. 원본 녹음을 확인하세요.") }
    }
    private func flush() {
        guard !pending.isEmpty else { return }
        defer { pending.removeAll(keepingCapacity: true) }
        guard let converter, let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(pending.count)),
              let channel = input.floatChannelData?[0],
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(ceil(Double(pending.count)*format.sampleRate/currentRate))+128)
        else { warn(); return }
        input.frameLength = input.frameCapacity
        let values = boost ? Self.adjusted(pending, gain: &gain) : pending
        values.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        let source = OneBuffer(input)
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            if source.used { flag.pointee = .noDataNow; return nil }
            source.used = true
            flag.pointee = .haveData
            return source.buffer
        }
        if status == .error { warn(); return }
        if output.frameLength > 0, case .dropped = sink.yield(AnalyzerInput(buffer: output)) { warn() }
    }
    private final class OneBuffer: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        var used = false
        init(_ b: AVAudioPCMBuffer) { buffer = b }
    }
}
