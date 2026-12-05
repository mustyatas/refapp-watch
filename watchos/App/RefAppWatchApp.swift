import SwiftUI
import WatchKit
import RefAppWatchCore

@main
struct RefAppWatchApp: App {
    @State private var model = LiveMatchModel()

    var body: some Scene {
        WindowGroup {
            StartView(model: model)
                // watchOS never keeps the screen lit on a lowered wrist; this keeps RefApp in front
                // (dimmed with Always On) for 8 minutes instead of 2 when no workout session holds it.
                .onAppear { WKApplication.shared().isFrontmostTimeoutExtended = true }
        }
    }
}

/// A match being played opens straight to it; otherwise the referee picks match or training.
/// "home" is set once the referee leaves the match for the start screen, so a running match
/// does not reopen on its own.
struct StartView: View {
    let model: LiveMatchModel
    @State private var choice: String?

    var body: some View {
        if choice == "match" || (choice == nil && model.hasKickedOff && !model.clock(at: Date()).isFinished) {
            LiveMatchView(model: model) { choice = "home" }
        } else {
            NavigationStack {
                List {
                    Button("Maç yönet") { choice = "match" }
                        .listItemTint(.green)
                    NavigationLink("Antrenman") { TrainingView(model: model) }
                }
                .navigationTitle("RefApp")
            }
        }
    }
}
