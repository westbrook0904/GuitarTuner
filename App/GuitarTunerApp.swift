import SwiftUI
import UIKit

@main
@MainActor
struct GuitarTunerApp: App {
    @StateObject private var model = InstrumentModel()
    @Environment(\.scenePhase) private var scene
    var body: some Scene {
        WindowGroup {
            TabView(selection: $model.tab) {
                TunerView(model: model)
                    .tabItem { Label("调音器", systemImage: "waveform") }.tag(ToolTab.tuner)
                MetronomeView(model: model)
                    .tabItem { Label("节拍器", systemImage: "metronome") }.tag(ToolTab.metronome)
            }
            .tint(Theme.accent)
            .onChange(of: scene) { _, phase in
                if phase == .background { model.halt() }
            }
            .alert(item: $model.notice) { notice in
                if notice.offerSettings {
                    return Alert(title: Text("麦克风权限"), message: Text(notice.message),
                                 primaryButton: .default(Text("打开设置")) {
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        UIApplication.shared.open(url)
                                    }
                                 }, secondaryButton: .cancel(Text("稍后")))
                }
                return Alert(title: Text("音频暂不可用"), message: Text(notice.message),
                             dismissButton: .default(Text("好")))
            }
        }
    }
}
