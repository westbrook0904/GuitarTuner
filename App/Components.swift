import SwiftUI
import UIKit

enum Theme {
    static let accent = adaptive(0x17543E, 0xA2E8BD)
    static let onAccent = adaptive(0xFFFFFF, 0x11281E)
    static let page = adaptive(0xF7F6F0, 0x171B1B)
    static let tile = adaptive(0xE8EBE2, 0x293332)
    static let ink = adaptive(0x172B29, 0xF4F5ED)
    static let muted = adaptive(0x51625E, 0xB1C1B8)
    static let dial = Color(red: 0.078, green: 0.165, blue: 0.161)
    static let mint = Color(red: 0.69, green: 0.96, blue: 0.79)
    static let amber = Color(red: 0.96, green: 0.80, blue: 0.53)
    static let dialText = Color(red: 0.93, green: 0.97, blue: 0.91)
    static let dialMuted = Color(red: 0.77, green: 0.84, blue: 0.79)
    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let n = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((n >> 16) & 255)/255, green: CGFloat((n >> 8) & 255)/255,
                           blue: CGFloat(n & 255)/255, alpha: 1)
        })
    }
}

struct InstrumentPage<Content: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) { heading; Spacer(minLength: 8); subtitle }
                    VStack(alignment: .leading, spacing: 4) { heading; subtitle }
                }
                content()
            }
            .frame(maxWidth: 520).padding(.horizontal, 20).padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.page.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .toolbarBackground(Theme.page, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
    private var heading: some View { Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader) }
    private var subtitle: some View { Text(detail).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted) }
}

struct Transport: View {
    let title: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(Theme.onAccent)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
    }
}

struct ChoiceButton<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        Button(action: action) {
            content().padding(.horizontal, 3).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Theme.accent : Theme.ink)
                .background(selected ? Theme.page : Theme.tile, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
