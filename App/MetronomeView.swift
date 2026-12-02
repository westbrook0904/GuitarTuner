import SwiftUI

struct MetronomeView: View {
    @ObservedObject var model: InstrumentModel
    private var meter: Meter { model.playing ? model.soundingMeter : model.settings.meter }
    var body: some View {
        InstrumentPage(title: "节拍器", detail: "20–200 BPM") {
            VStack(spacing: 8) {
                HStack {
                    Text("\(meter.title) 拍")
                    Spacer()
                    Text(model.playing ? (meter != model.settings.meter ? "下一小节换拍号" : "播放中") : "待开始")
                }
                .font(.caption.weight(.medium)).foregroundStyle(Theme.dialMuted)
                Text("\(model.settings.bpm)").font(.system(size: 78, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(Theme.dialText)
                Text("BPM").font(.caption.weight(.semibold)).tracking(1.5).foregroundStyle(Theme.dialMuted)
                HStack(spacing: 9) {
                    ForEach(0..<meter.numberOfClicks, id: \.self) { i in
                        let strong = i == 0 || (meter == .compound && i == 3)
                        let shape = RoundedRectangle(cornerRadius: strong ? 3 : 9)
                        shape.fill(model.currentBeat == i ? Theme.mint : Color.clear)
                            .overlay(shape.strokeBorder(Theme.dialMuted, lineWidth: 1.4))
                            .frame(width: 16, height: 16)
                            .scaleEffect(model.currentBeat == i ? 1.2 : 1)
                            .padding(.leading, i == 3 && meter == .compound ? 9 : 0)
                    }
                }
                .padding(.vertical, 5).accessibilityHidden(true)
                Text(meter == .compound ? "附点四分音符 = 1 大拍" : "四分音符 = 1 拍")
                    .font(.caption).foregroundStyle(Theme.dialMuted)
            }
            .padding(20).frame(maxWidth: .infinity)
            .background(Theme.dial, in: RoundedRectangle(cornerRadius: 23))
            HStack(spacing: 12) {
                step(-1)
                Slider(value: Binding(get: { Double(model.settings.bpm) }, set: { model.settings.bpm = Int($0.rounded()) }),
                       in: 20...200, step: 1)
                    .accessibilityLabel("速度").accessibilityValue("\(model.settings.bpm) BPM")
                step(1)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("拍号").font(.headline)
                HStack(spacing: 6) {
                    ForEach(Meter.allCases, id: \.rawValue) { m in
                        ChoiceButton(selected: model.settings.meter == m, action: { model.settings.meter = m }) {
                            Text(m.title).font(.body.weight(.medium))
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("音色").font(.headline)
                HStack(spacing: 6) {
                    ForEach(ClickVoice.allCases, id: \.rawValue) { v in
                        ChoiceButton(selected: model.settings.voice == v, action: { model.settings.voice = v }) {
                            Text(v.title).font(.subheadline.weight(.medium))
                        }
                    }
                }
            }
            Transport(title: model.playing ? "停止" : "开始打拍",
                      icon: model.playing ? "stop.fill" : "play.fill", action: model.toggleBeat)
        }
    }
    private func step(_ n: Int) -> some View {
        Button {
            model.settings.bpm = min(200, max(20, model.settings.bpm+n))
        } label: {
            Image(systemName: n > 0 ? "plus" : "minus")
                .frame(width: 44, height: 44).background(Theme.tile, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(n < 0 ? model.settings.bpm == 20 : model.settings.bpm == 200)
        .accessibilityLabel(n > 0 ? "加一 BPM" : "减一 BPM")
    }
}
