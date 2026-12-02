import AVFoundation
import SwiftUI

enum ToolTab: Hashable { case tuner, metronome }
enum Meter: Int, CaseIterable {
    case two, three, four, compound
    var title: String { ["2/4", "3/4", "4/4", "6/8"][rawValue] }
    var numberOfClicks: Int { [2, 3, 4, 6][rawValue] }
}
enum ClickVoice: Int, CaseIterable {
    case wood, sticks, electronic
    var title: String { ["木块", "鼓棒", "电子滴答"][rawValue] }
}
struct BeatSettings: Equatable {
    var bpm: Int
    var meter: Meter
    var voice: ClickVoice
    init(defaults: UserDefaults) {
        let saved = defaults.object(forKey: "beat.bpm") as? Int ?? 90
        bpm = min(200, max(20, saved))
        meter = Meter(rawValue: defaults.object(forKey: "beat.meter") as? Int ?? 2) ?? .four
        voice = ClickVoice(rawValue: defaults.integer(forKey: "beat.voice")) ?? .wood
    }
    func save(to defaults: UserDefaults) {
        defaults.set(bpm, forKey: "beat.bpm")
        defaults.set(meter.rawValue, forKey: "beat.meter")
        defaults.set(voice.rawValue, forKey: "beat.voice")
    }
}
struct PitchDisplay: Equatable {
    var phase: Int = 0
    var index: Int?
    var hz = 0.0
    var cents = 0.0
    init() {}
    init(_ value: GTReading) {
        phase = Int(value.state)
        index = value.stringIndex >= 0 ? Int(value.stringIndex) : nil
        hz = value.frequency
        cents = value.cents
    }
    var hasPitch: Bool { (1...4).contains(phase) }
}
struct AudioNotice: Identifiable {
    let id = UUID()
    let message: String
    var offerSettings = false
}

@MainActor
final class InstrumentModel: ObservableObject {
    static let notes = ["E2", "A2", "D3", "G3", "B3", "E4"]
    @Published var tab: ToolTab = .tuner { didSet { if oldValue != tab { halt() } } }
    @Published private(set) var listening = false
    @Published private(set) var requesting = false
    @Published private(set) var playing = false
    @Published private(set) var locked: Int?
    @Published private(set) var pitch = PitchDisplay()
    @Published private(set) var currentBeat: Int?
    @Published private(set) var soundingMeter: Meter = .four
    @Published var notice: AudioNotice?
    @Published var settings: BeatSettings {
        didSet {
            guard oldValue != settings else { return }
            settings.save(to: defaults)
            output?.update(settings)
        }
    }

    private let defaults: UserDefaults
    private let session = AVAudioSession.sharedInstance()
    private var sessionActive = false
    private var microphone: MicrophoneInput?
    private var output: MetronomeOutput?
    private var beatTimer: Timer?
    private var generation: UInt64 = 0
    private var observers: [NSObjectProtocol] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = BeatSettings(defaults: defaults)
        observeAudioChanges()
    }
    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func lockString(_ index: Int?) {
        locked = index
        pitch = PitchDisplay()
        microphone?.select(index)
    }

    func toggleListening() {
        guard tab == .tuner else { return }
        if listening || requesting { halt(); return }
        halt()
        requesting = true
        let token = generation
        AVAudioApplication.requestRecordPermission { [weak self] granted in
            Task { @MainActor in
                guard let self, self.generation == token, self.tab == .tuner else { return }
                self.requesting = false
                guard granted else {
                    self.notice = AudioNotice(message: "允许使用麦克风后，即可检测吉他的音高。", offerSettings: true)
                    return
                }
                do {
                    try self.activate(.record, mode: .measurement)
                    let mic = MicrophoneInput()
                    self.microphone = mic
                    try mic.start(selection: self.locked) { [weak self] value, selected in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.generation == token,
                                  Int(selected) == (self.locked ?? -1) else { return }
                            let display = PitchDisplay(value)
                            if self.pitch != display { self.pitch = display }
                        }
                    }
                    self.listening = true
                } catch { self.fail(error) }
            }
        }
    }

    func toggleBeat() {
        guard tab == .metronome else { return }
        if playing { halt(); return }
        halt()
        do {
            try activate(.playback, mode: .default)
            let player = MetronomeOutput()
            output = player
            try player.start(settings: settings)
            playing = true
            soundingMeter = settings.meter
            let timer = Timer(timeInterval: 1.0/60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshBeat() }
            }
            beatTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            refreshBeat()
        } catch { fail(error) }
    }

    private func refreshBeat() {
        guard let beat = output?.beat, beat.serial != 0 else { return }
        let i = Int(beat.beat)
        let meter = Meter(rawValue: Int(beat.meter)) ?? .four
        if soundingMeter != meter { soundingMeter = meter }
        if currentBeat != i { currentBeat = i }
    }

    private func activate(_ category: AVAudioSession.Category, mode: AVAudioSession.Mode) throws {
        try session.setCategory(category, mode: mode)
        try session.setActive(true)
        sessionActive = true
    }

    func halt() {
        generation &+= 1
        beatTimer?.invalidate()
        beatTimer = nil
        microphone?.stop()
        microphone = nil
        output?.stop()
        output = nil
        if sessionActive {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
        requesting = false
        listening = false
        playing = false
        pitch = PitchDisplay()
        currentBeat = nil
    }

    private func fail(_ error: Error) {
        halt()
        notice = AudioNotice(message: error.localizedDescription)
    }

    private func observeAudioChanges() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [AVAudioSession.interruptionNotification,
                                         AVAudioSession.routeChangeNotification,
                                         AVAudioSession.mediaServicesWereResetNotification,
                                         .AVAudioEngineConfigurationChange]
        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.playing || self.listening else { return }
                    if name == AVAudioSession.routeChangeNotification {
                        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                        guard let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                              [.oldDeviceUnavailable, .newDeviceAvailable, .noSuitableRouteForCategory].contains(reason) else { return }
                    } else if name == AVAudioSession.interruptionNotification {
                        let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                        guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                    } else if name == .AVAudioEngineConfigurationChange {
                        guard let engine = note.object as? AVAudioEngine,
                              (engine === self.output?.engine || engine === self.microphone?.engine),
                              !engine.isRunning else { return }
                    }
                    self.halt()
                }
            }
            observers.append(observer)
        }
    }
}
