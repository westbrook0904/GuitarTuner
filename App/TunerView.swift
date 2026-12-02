import SwiftUI

struct TunerView: View {
    @ObservedObject var model: InstrumentModel
    private var string: Int? { model.locked ?? model.pitch.index }
    private var status: String {
        if model.requesting { return "等待麦克风权限" }
        guard model.listening else { return "点下方开始调音" }
        switch model.pitch.phase {
        case 1: return "↑ 偏低，调紧"
        case 2: return "音高接近，保持"
        case 3: return "✓ 已调准"
        case 4: return "↓ 偏高，调松"
        case 5: return "请再拨一次，只拨一根弦"
        default: return "拨响一根空弦"
        }
    }
    private var color: Color { [1,4].contains(model.pitch.phase) ? Theme.amber : Theme.mint }

    var body: some View {
        InstrumentPage(title: "调音器", detail: "标准调弦 · A4 = 440 Hz") {
            VStack(spacing: 8) {
                HStack {
                    Label(model.locked == nil ? "自动识弦" : "已锁定琴弦",
                          systemImage: model.locked == nil ? "waveform" : "lock.fill")
                    Spacer()
                    if let string { Text(String(format: "目标 %.2f Hz", gt_string_hz(Int32(string)))) }
                }
                .font(.caption.weight(.medium)).foregroundStyle(Theme.dialMuted)
                PitchGauge(cents: model.pitch.hasPitch ? model.pitch.cents : nil, color: color)
                    .frame(height: 130).accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(string.map { InstrumentModel.notes[$0] } ?? "—")
                        .font(.system(size: 65, weight: .semibold, design: .rounded)).monospacedDigit()
                    if let string { Text("\(6 - string) 弦").font(.body.weight(.medium)) }
                }
                .foregroundStyle(Theme.dialText)
                Text(status).font(.title3.weight(.semibold)).multilineTextAlignment(.center).foregroundStyle(color)
                if model.pitch.hasPitch {
                    Text(String(format: "%+.0f 音分 · %.2f Hz", model.pitch.cents, model.pitch.hz))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.dialMuted)
                }
            }
            .padding(20).frame(maxWidth: .infinity)
            .background(Theme.dial, in: RoundedRectangle(cornerRadius: 23))
            .accessibilityElement(children: .combine)
            VStack(spacing: 8) {
                HStack {
                    Text("琴弦").font(.headline)
                    Spacer()
                    Button("自动识弦") { model.lockString(nil) }
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        ChoiceButton(selected: string == i, action: { model.lockString(i) }) {
                            HStack(spacing: 5) {
                                Text("\(6-i) 弦").font(.caption)
                                Text(InstrumentModel.notes[i]).font(.headline)
                            }
                        }
                        .accessibilityLabel("锁定第\(6-i)弦，\(InstrumentModel.notes[i])")
                    }
                }
            }
            Transport(title: model.requesting ? "取消" : model.listening ? "暂停调音" : "开始调音",
                      icon: model.listening ? "pause.fill" : "mic.fill", action: model.toggleListening)
        }
    }
}

private struct PitchGauge: View {
    let cents: Double?
    let color: Color
    var body: some View {
        Canvas { context, size in
            let radius = min(size.width * 0.51, size.height * 1.13)
            let origin = CGPoint(x: size.width/2, y: radius + 6)
            func point(_ degrees: Double, _ r: CGFloat) -> CGPoint {
                let angle = CGFloat(degrees * .pi / 180)
                return CGPoint(x: origin.x + sin(angle)*r, y: origin.y - cos(angle)*r)
            }
            for i in -15...15 {
                let degrees = Double(i)*4.1
                var tick = Path()
                tick.move(to: point(degrees, radius))
                tick.addLine(to: point(degrees, radius - (i % 5 == 0 ? 15 : 7)))
                context.stroke(tick, with: .color(i == 0 ? Theme.mint : Theme.dialMuted.opacity(0.72)),
                               lineWidth: i == 0 ? 3 : 1.4)
            }
            if let cents {
                let angle = min(50, max(-50, cents)) * 1.23
                var needle = Path()
                needle.move(to: point(angle, radius * 0.24))
                needle.addLine(to: point(angle, radius - 17))
                context.stroke(needle, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            for (label, angle) in [("偏低", -60.0), ("0", 0.0), ("偏高", 60.0)] {
                let text = Text(label).font(.caption2).foregroundColor(Theme.dialMuted)
                context.draw(text, at: point(angle, radius-30))
            }
        }
    }
}
