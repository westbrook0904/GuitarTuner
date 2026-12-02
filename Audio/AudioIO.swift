import AVFoundation
import Foundation

enum AudioProblem: LocalizedError {
    case inputUnavailable, outputUnavailable, allocation
    var errorDescription: String? {
        switch self {
        case .inputUnavailable: return "麦克风目前不可用。请检查输入设备后重试。"
        case .outputUnavailable: return "声音输出目前不可用。请检查扬声器或耳机后重试。"
        case .allocation: return "无法初始化音频处理，请重试。"
        }
    }
}

// Owners are captured by the tap/render blocks, so a late callback never sees freed C storage.
private final class PitchStorage {
    let pointer: OpaquePointer
    init(rate: Double) throws {
        guard let value = gt_tuner_create(rate) else { throw AudioProblem.allocation }
        pointer = value
    }
    deinit { gt_tuner_destroy(pointer) }
}

final class MicrophoneInput {
    let engine = AVAudioEngine()
    private let analysis = DispatchQueue(label: "GuitarTuner.pitch", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var hasTap = false
    private var selected: Int32 = -1 // accessed only on the analysis queue

    func select(_ index: Int?) {
        analysis.async { self.selected = Int32(index ?? -1) }
    }

    func start(selection: Int?, receive: @escaping (GTReading, Int32) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0,
              format.commonFormat == .pcmFormatFloat32, !format.isInterleaved else {
            throw AudioProblem.inputUnavailable
        }
        let storage = try PitchStorage(rate: format.sampleRate)
        select(selection)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            gt_tuner_push(storage.pointer, samples, Int32(buffer.frameLength))
        }
        hasTap = true
        do {
            engine.prepare()
            try engine.start()
        } catch { stop(); throw error }
        let timer = DispatchSource.makeTimerSource(queue: analysis)
        timer.schedule(deadline: .now(), repeating: .milliseconds(30), leeway: .milliseconds(4))
        var lastInput = DispatchTime.now().uptimeNanoseconds
        var sentQuiet = false
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            var value = GTReading()
            let now = DispatchTime.now().uptimeNanoseconds
            if gt_tuner_poll(storage.pointer, self.selected, &value) {
                lastInput = now
                sentQuiet = false
                receive(value, self.selected)
            } else if !sentQuiet && now - lastInput > 250_000_000 {
                value.stringIndex = -1
                receive(value, self.selected)
                sentQuiet = true
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        engine.stop()
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            hasTap = false
        }
    }
}

private final class ClockStorage {
    let pointer: OpaquePointer
    init(rate: Double, settings: BeatSettings) throws {
        guard let value = gt_clock_create(rate, Int32(settings.bpm), Int32(settings.meter.rawValue),
                                          Int32(settings.voice.rawValue)) else { throw AudioProblem.allocation }
        pointer = value
    }
    deinit { gt_clock_destroy(pointer) }
}

final class MetronomeOutput {
    let engine = AVAudioEngine()
    private var storage: ClockStorage?
    private var source: AVAudioSourceNode?

    func start(settings: BeatSettings) throws {
        let rate = engine.outputNode.inputFormat(forBus: 0).sampleRate
        guard rate > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw AudioProblem.outputUnavailable
        }
        let clock = try ClockStorage(rate: rate, settings: settings)
        let source = AVAudioSourceNode(format: mono) { silence, _, frames, buffers in
            let channels = UnsafeMutableAudioBufferListPointer(buffers)
            guard let first = channels.first, let bytes = first.mData else {
                silence.pointee = true
                return noErr
            }
            silence.pointee = false
            gt_clock_render(clock.pointer, bytes.assumingMemoryBound(to: Float.self), Int32(frames))
            return noErr
        }
        self.storage = clock
        self.source = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: mono)
        engine.prepare()
        do { try engine.start() } catch { stop(); throw error }
    }

    func update(_ settings: BeatSettings) {
        guard let storage else { return }
        gt_clock_configure(storage.pointer, Int32(settings.bpm), Int32(settings.meter.rawValue), Int32(settings.voice.rawValue))
    }
    var beat: GTBeat? { storage.map { gt_clock_state($0.pointer) } }

    func stop() {
        engine.stop()
        if let source { engine.detach(source) }
        source = nil
        storage = nil
    }
}
