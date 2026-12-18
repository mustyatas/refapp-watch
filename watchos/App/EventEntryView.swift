import SwiftUI
import RefAppWatchCore

enum FieldAction: String, Identifiable {
    case goal, yellowCard, redCard, substitution
    var id: String { rawValue }
}

/// Turkish labels for goal types, shared by the entry screen and the event list.
enum GoalTypeLabel {
    static func choice(_ type: GoalType?) -> String {
        switch type {
        case .foot: return "Ayakla"
        case .header: return "Kafa"
        case .penalty: return "Penaltı"
        case .ownGoal: return "Kendi kalesine"
        case nil: return "Belirtme"
        }
    }

    /// "Gol (Kafa)", "Gol (K.K.)", or plain "Gol" when no type was chosen.
    static func title(_ type: GoalType?) -> String {
        switch type {
        case nil: return "Gol"
        case .ownGoal: return "Gol (K.K.)"
        default: return "Gol (\(choice(type)))"
        }
    }
}

struct PendingFieldAction: Identifiable {
    let id = UUID()
    let action: FieldAction
    let occurredAt: Date
    let side: MatchSide?

    init(action: FieldAction, occurredAt: Date, side: MatchSide? = nil) {
        self.action = action
        self.occurredAt = occurredAt
        self.side = side
    }
}

struct EventEntryView: View {
    let pending: PendingFieldAction
    let model: LiveMatchModel
    let dismiss: () -> Void

    @State private var side: MatchSide?
    @State private var role: PersonRole = .player
    @State private var selectedPlayerID = ""
    @State private var playerOutID = ""
    @State private var playerInID = ""
    @State private var staffName = ""
    @State private var manualPerson = false
    @State private var manualName = ""
    @State private var manualNumber = ""
    @State private var manualOut = ""
    @State private var manualIn = ""
    @State private var cardReason = ""
    @State private var confirmSecondYellow = false
    @State private var goalType: GoalType?
    @State private var goalTypeChosen = false

    private var actionColor: Color {
        switch pending.action {
        case .goal: return .green
        case .yellowCard: return .yellow
        case .redCard: return .red
        case .substitution: return .blue
        }
    }

    private var actionIcon: String {
        switch pending.action {
        case .goal: return "soccerball"
        case .yellowCard, .redCard: return "rectangle.portrait.fill"
        case .substitution: return "arrow.left.arrow.right"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                // Başlık & Takım Rozeti
                headerBar

                if side == nil {
                    teamSelection
                } else if pending.action == .goal && !goalTypeChosen {
                    goalTypeSelection
                } else if pending.action == .substitution {
                    substitutionForm
                } else {
                    personForm
                    if isCard {
                        reasonPicker
                    }
                    saveButton
                }

                Button("Vazgeç", role: .cancel, action: dismiss)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 6)
        }
        .confirmationDialog(
            "Bu kişinin ikinci sarı kartı",
            isPresented: $confirmSecondYellow,
            titleVisibility: .visible
        ) {
            Button("Sarı + Kırmızı Kaydet", role: .destructive) {
                guard let side, let person = selectedPerson else { return }
                model.addSecondYellow(side: side, person: person, reason: cardReason, at: pending.occurredAt)
                dismiss()
            }
            Button("Yalnız Sarı Kaydet") {
                commitCard()
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("İkinci ihtar oyundan ihraç (kırmızı kart) gerektirir.")
        }
        .onAppear {
            if let selected = pending.side, side == nil {
                selectSide(selected)
            }
            if isCard, cardReason.isEmpty {
                cardReason = reasons.first ?? ""
            }
        }
        .onChange(of: role) { _, _ in
            cardReason = reasons.first ?? ""
        }
    }

    private var headerBar: some View {
        HStack(spacing: 5) {
            Image(systemName: actionIcon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(actionColor)

            Text(title)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Spacer()

            if let side {
                let tint = Color(hex: model.teamColor(side)) ?? (side == .home ? .blue : .cyan)
                Text(model.teamLabel(side))
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(tint.opacity(0.80))
                    )
            }
        }
        .padding(.vertical, 2)
    }

    private var personForm: some View {
        VStack(spacing: 6) {
            if isCard {
                Picker("Kişi", selection: $role) {
                    Text("Oyuncu").tag(PersonRole.player)
                    Text("Teknik Ekip").tag(PersonRole.staff)
                }
                .pickerStyle(.navigationLink)
            }

            Toggle("Manuel Giriş", isOn: $manualPerson)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 4)

            if manualPerson {
                TextField(role == .staff ? "Ad Soyad / Görev" : "Oyuncu Adı", text: $manualName)
                if role == .player {
                    TextField("Forma No (İsteğe bağlı)", text: $manualNumber)
                }
            } else if role == .staff {
                if staffMembers.isEmpty {
                    Text("Kayıtlı teknik ekip yok. Manuel girişi açın.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Teknik Ekip", selection: $staffName) {
                        ForEach(staffMembers) { member in
                            HStack(spacing: 5) {
                                if let kind = staffMark(member) { CardMark(kind: kind) }
                                Text(member.name)
                            }
                            .tag(member.name)
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            } else {
                playerPicker(pending.action == .goal ? "Golü Atan" : "Oyuncu", selection: $selectedPlayerID, options: squadOptions)
            }
        }
    }

    private var substitutionForm: some View {
        VStack(spacing: 6) {
            // A warning only: provincial statutes differ, so the referee may still enter it.
            if let side = pending.side, let warning = SubstitutionLimits.warning(
                model.events, side: side, now: pending.occurredAt,
                maxSubstitutions: model.matchPackage?.match.maxSubstitutions,
                maxWindows: model.matchPackage?.match.maxSubstitutionWindows
            ) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Manuel Giriş", isOn: $manualPerson)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 4)

            if manualPerson {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Çıkan", systemImage: "arrow.down.right.circle.fill")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.red)
                    TextField("Çıkan Oyuncu", text: $manualOut)
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.red.opacity(0.12)))

                VStack(alignment: .leading, spacing: 3) {
                    Label("Giren", systemImage: "arrow.up.left.circle.fill")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                    TextField("Giren Oyuncu", text: $manualIn)
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 11).fill(Color.green.opacity(0.12)))
            } else {
                VStack(spacing: 5) {
                    playerPicker("Çıkan Oyuncu", selection: $playerOutID, options: activePlayers)
                    playerPicker("Giren Oyuncu", selection: $playerInID, options: benchPlayers)
                }
            }

            Button {
                saveSubstitution()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text("Değişikliği Kaydet")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.blue))
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(
                manualPerson
                    ? manualOut.trimmed.isEmpty || manualIn.trimmed.isEmpty
                    : playerOutID == playerInID || playerOutID.isEmpty || playerInID.isEmpty
            )
        }
    }

    private var reasonPicker: some View {
        NavigationLink {
            ReasonList(reasons: reasons, tint: actionColor, selection: $cardReason)
        } label: {
            IconRowLabel(title: "Neden", subtitle: cardReason.isEmpty ? "Seçin" : cardReason, icon: "chevron.right", tint: actionColor)
        }
        .buttonStyle(.plain)
    }

    private var saveButton: some View {
        Button {
            pending.action == .goal ? saveGoal() : saveCard()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                Text(pending.action == .goal ? "Golü Kaydet" : "Kartı Kaydet")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Capsule().fill(actionColor))
            .foregroundStyle(pending.action == .yellowCard ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
        .disabled(selectedPerson == nil || (isCard && cardReason.isEmpty))
    }

    /// Asked right after the team, before the scorer: an own goal lists the other team.
    private var goalTypeSelection: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                goalTypeTile(.foot)
                goalTypeTile(.header)
            }
            HStack(spacing: 6) {
                goalTypeTile(.penalty)
                goalTypeTile(.ownGoal)
            }
            goalTypeTile(nil)
        }
    }

    private func goalTypeTile(_ type: GoalType?) -> some View {
        let color: Color = type == nil ? .gray : .green
        return Button {
            chooseGoalType(type)
        } label: {
            Text(GoalTypeLabel.choice(type))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(color.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(color.opacity(0.38), lineWidth: 1))
                )
        }
        .buttonStyle(.plain)
    }

    private func chooseGoalType(_ type: GoalType?) {
        goalType = type
        goalTypeChosen = true
        selectedPlayerID = activePlayers.first?.id ?? ""
    }

    private var teamSelection: some View {
        VStack(spacing: 6) {
            Button {
                selectSide(.home)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: model.teamColor(.home)) ?? .blue).frame(width: 7, height: 7)
                    Text(model.teamLabel(.home))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)

            Button {
                selectSide(.away)
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: model.teamColor(.away)) ?? .cyan).frame(width: 7, height: 7)
                    Text(model.teamLabel(.away))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
    }

    private func playerPicker(_ label: String, selection: Binding<String>, options: [WatchRosterPlayer]? = nil) -> some View {
        let availablePlayers = options ?? activePlayers
        let selected = availablePlayers.first { $0.id == selection.wrappedValue }
        return VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.leading, 3)
            NavigationLink {
                PlayerSelectionView(title: label, players: availablePlayers, card: cardMark, selection: selection)
            } label: {
                HStack(spacing: 5) {
                    if let selected, let kind = cardMark(selected) { CardMark(kind: kind) }
                    Text(selected.map(playerLabel) ?? "Oyuncu seçin")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 11)
                        .fill(Color(red: 0.10, green: 0.11, blue: 0.13))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(Color.white.opacity(0.16)))
                )
            }
            .buttonStyle(.plain)
        }
    }

    /// The team whose players are listed: the other team for an own goal.
    private var listSide: MatchSide? {
        guard let side else { return nil }
        guard pending.action == .goal, goalType == .ownGoal else { return side }
        return side == .home ? .away : .home
    }

    private var players: [WatchRosterPlayer] {
        guard let listSide else { return [] }
        return model.rosterPlayers(for: listSide)
    }

    /// Goals and cards list the whole squad in shirt-number order; only those shown a red
    /// card are set apart, at the end.
    private var squadOptions: [WatchRosterPlayer] {
        players.filter { cardMark($0) != .red } + players.filter { cardMark($0) == .red }
    }

    private var activePlayers: [WatchRosterPlayer] {
        guard let listSide else { return [] }
        return model.activePlayers(for: listSide)
    }

    private var benchPlayers: [WatchRosterPlayer] {
        guard let side else { return [] }
        // The player going off cannot also come on (a squad without a starting eleven lists everyone).
        return model.benchPlayers(for: side).filter { $0.id != playerOutID }
    }

    /// The staff, those shown a red card last.
    private var staffMembers: [WatchStaffMember] {
        guard let side else { return [] }
        let staff = model.staffMembers(for: side)
        return staff.filter { staffMark($0) != .red } + staff.filter { staffMark($0) == .red }
    }

    private func staffMark(_ member: WatchStaffMember) -> CardKind? {
        guard let side else { return nil }
        return model.cardMark(side: side, person: PersonReference(name: member.name, role: .staff))
    }

    private var selectedPlayer: WatchRosterPlayer? {
        players.first { $0.id == selectedPlayerID }
    }

    /// The card beside a player in the lists: red once sent off, yellow when booked.
    private func cardMark(_ player: WatchRosterPlayer) -> CardKind? {
        guard let listSide else { return nil }
        return model.cardMark(side: listSide, person: personReference(player))
    }

    private var isCard: Bool {
        pending.action == .yellowCard || pending.action == .redCard
    }

    private var selectedPerson: PersonReference? {
        if manualPerson {
            guard !manualName.trimmed.isEmpty else { return nil }
            return PersonReference(number: role == .player ? Int(manualNumber) : nil, name: manualName.trimmed, role: role)
        }
        if role == .staff {
            return staffName.isEmpty ? nil : PersonReference(name: staffName, role: .staff)
        }
        return selectedPlayer.map(personReference)
    }

    private func selectSide(_ selectedSide: MatchSide) {
        side = selectedSide
        let active = model.activePlayers(for: selectedSide)
        let bench = model.benchPlayers(for: selectedSide)
        selectedPlayerID = active.first?.id ?? ""
        playerOutID = active.first?.id ?? ""
        playerInID = bench.first(where: { $0.id != playerOutID })?.id ?? ""
        staffName = model.staffMembers(for: selectedSide).first?.name ?? ""
    }

    private func saveGoal() {
        guard let side, let person = selectedPerson else { return }
        model.addGoal(side: side, scorer: person, goalType: goalType, at: pending.occurredAt)
        dismiss()
    }

    private func saveCard() {
        guard let side, let person = selectedPerson else { return }
        if cardKind == .yellow && model.yellowCardCount(side: side, person: person) >= 1 {
            confirmSecondYellow = true
        } else {
            commitCard()
        }
    }

    private func commitCard() {
        guard let side, let person = selectedPerson else { return }
        model.addCard(cardKind, side: side, person: person, reason: cardReason, at: pending.occurredAt)
        dismiss()
    }

    private func saveSubstitution() {
        guard let side else { return }
        if manualPerson {
            model.addSubstitution(
                side: side,
                playerOut: PersonReference(name: manualOut.trimmed, role: .player),
                playerIn: PersonReference(name: manualIn.trimmed, role: .player),
                at: pending.occurredAt
            )
        } else if let out = activePlayers.first(where: { $0.id == playerOutID }),
                  let incoming = benchPlayers.first(where: { $0.id == playerInID }) {
            model.addSubstitution(side: side, playerOut: out, playerIn: incoming, at: pending.occurredAt)
        }
        dismiss()
    }

    private func personReference(_ player: WatchRosterPlayer) -> PersonReference {
        PersonReference(number: player.number, name: player.name, role: .player)
    }

    private func playerLabel(_ player: WatchRosterPlayer) -> String {
        player.number.map { "\($0)  \(player.name)" } ?? player.name
    }

    private var reasons: [String] {
        if pending.action == .redCard {
            return role == .staff
                ? ["Saldırgan davranış", "Hakaret / küfür", "Sahaya müdahale", "Rakip alana agresif giriş", "İkinci sarı"]
                : ["Ciddi faullü oyun", "Şiddetli hareket", "Bariz gol şansını engelleme", "Isırma / tükürme", "Hakaret / küfür", "İkinci sarı"]
        }
        return role == .staff
            ? ["İtiraz", "Oyunu geciktirme", "Provokatif davranış", "Teknik alan ihlali", "Oyuna saygısızlık"]
            : ["Kontrolsüz müdahale", "Umut vadeden atağı kesme", "İtiraz", "Oyunu geciktirme", "Mesafeye uymama", "Tekrarlanan ihlal", "Sportmenlik dışı hareket", "İzinsiz giriş / çıkış"]
    }

    private var title: String {
        switch pending.action {
        case .goal: return goalTypeChosen ? GoalTypeLabel.title(goalType) : "Gol"
        case .yellowCard: return "Sarı Kart"
        case .redCard: return "Kırmızı Kart"
        case .substitution: return "Değişiklik"
        }
    }

    private var cardKind: CardKind {
        pending.action == .redCard ? .red : .yellow
    }
}

private struct PlayerSelectionView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let players: [WatchRosterPlayer]
    let card: (WatchRosterPlayer) -> CardKind?
    @Binding var selection: String

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                ForEach(players) { player in
                    Button {
                        selection = player.id
                        dismiss()
                    } label: {
                        HStack(spacing: 7) {
                            Text(player.number.map(String.init) ?? "–")
                                .font(.system(size: 12, weight: .black, design: .rounded))
                                .frame(width: 24)
                                .foregroundStyle(.cyan)
                            Text(player.name)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if let kind = card(player) { CardMark(kind: kind) }
                            Spacer(minLength: 2)
                            if selection == player.id {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(selection == player.id ? Color.green.opacity(0.20) : Color(red: 0.10, green: 0.11, blue: 0.13))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.12)))
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 5)
        }
        .navigationTitle(title)
    }
}

/// The small card beside a player: yellow when booked, red once sent off.
private struct CardMark: View {
    let kind: CardKind

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(kind == .red ? Color.red : Color.yellow)
            .frame(width: 7, height: 10)
            .accessibilityLabel(kind == .red ? "Kırmızı kartlı" : "Sarı kartlı")
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Card reasons as boxes with the card's colour; tapping one picks it and goes back.
private struct ReasonList: View {
    let reasons: [String]
    let tint: Color
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(reasons, id: \.self) { reason in
                    IconRow(title: reason, icon: selection == reason ? "checkmark" : "rectangle.portrait.fill", tint: tint) {
                        selection = reason
                        dismiss()
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Neden")
    }
}
