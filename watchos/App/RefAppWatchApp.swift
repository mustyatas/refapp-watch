import SwiftUI
import RefAppWatchCore

@main
struct RefAppWatchApp: App {
    @State private var model = LiveMatchModel()

    var body: some Scene {
        WindowGroup { StartView(model: model) }
    }
}

/// A quick match without a phone package: names, kits and half length.
struct QuickMatchSetupView: View {
    let model: LiveMatchModel
    var onStart: () -> Void
    @State private var home = "EV"
    @State private var away = "DEP"
    @State private var homeKit = 0
    @State private var awayKit = 1
    @State private var halfMinutes = 45

    private static let kits: [(name: String, hex: String)] = [
        ("Yeşil", "#16A34A"), ("Mavi", "#2563EB"), ("Kırmızı", "#DC2626"), ("Beyaz", "#FFFFFF"), ("Siyah", "#111827"),
        ("Sarı", "#F5C518"), ("Turuncu", "#F28C28"), ("Mor", "#7C3AED"), ("Açık mavi", "#38BDF8"), ("Bordo", "#7F1D1D"),
        ("Lacivert", "#29496B"), ("Koyu yeşil", "#14532D"), ("Turkuaz", "#14B8A6"), ("Pembe", "#EC4899"), ("Gri", "#9CA3AF"),
    ]
    private static let halves = [45, 40, 35, 30, 25, 20, 15, 10]

    var body: some View {
        List {
            Section("Ev sahibi") {
                TextField("Takım adı", text: $home)
                kitPicker(selection: $homeKit)
            }
            Section("Deplasman") {
                TextField("Takım adı", text: $away)
                kitPicker(selection: $awayKit)
            }
            Picker("Süre", selection: $halfMinutes) {
                ForEach(Self.halves, id: \.self) { Text("2 x \($0) dk").tag($0) }
            }
            Button("Maçı başlat") {
                model.startQuickMatch(
                    home: name(home, fallback: "EV"),
                    away: name(away, fallback: "DEP"),
                    homeColor: Self.kits[homeKit].hex,
                    awayColor: Self.kits[awayKit].hex,
                    halfMinutes: halfMinutes
                )
                onStart()
            }
            .listItemTint(.green)
        }
        .navigationTitle("Hızlı maç")
    }

    private func kitPicker(selection: Binding<Int>) -> some View {
        Picker("Forma", selection: selection) {
            ForEach(Self.kits.indices, id: \.self) { index in
                HStack {
                    Circle().fill(Color(hex: Self.kits[index].hex) ?? .gray).frame(width: 10, height: 10)
                    Text(Self.kits[index].name)
                }
                .tag(index)
            }
        }
    }

    private func name(_ text: String, fallback: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : String(trimmed.prefix(20))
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
                    if model.canSelectAnotherMatch {
                        NavigationLink("Hızlı maç") { QuickMatchSetupView(model: model) { choice = "match" } }
                    }
                    NavigationLink("Antrenman") { TrainingView(model: model) }
                }
                .navigationTitle("RefApp")
            }
        }
    }
}
