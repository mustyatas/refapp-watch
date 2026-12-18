import SwiftUI
import RefAppWatchCore

struct LiveMatchView: View {
    let model: LiveMatchModel
    /// Back to the start screen; the match clock keeps running from its timestamps.
    var onHome: () -> Void = {}
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @State private var selectedTab = 0
    @State private var selectedSection = 0
    @State private var confirmPeriod = false
    @State private var showStoppageClock = false
    @State private var stoppageStartedAt: Date?
    @State private var accumulatedStoppage: TimeInterval = 0
    @State private var kickoffSide: MatchSide?
    @State private var actionTeam: TeamActionSelection?
    @State private var pendingDeletion: WatchMatchPackage?
    @State private var showPitchMenu = false
    @State private var showCoinToss = false

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.periodic(from: .now, by: isLuminanceReduced ? 1.0 : 0.1)) { context in
                let clock = model.clock(at: context.date)
                let compact = geometry.size.width < 190

                TabView(selection: $selectedTab) {
                    TabView(selection: $selectedSection) {
                            scoreboard(clock: clock, now: context.date, compact: compact).tag(0)
                            history.tag(1)
                            performance.tag(2)
                    }
                    .tabViewStyle(.verticalPage)
                    .tag(0)

                    if model.assignedMatches.count > 1 {
                        assignedMatchesView.tag(1)
                    }
                }
                .tabViewStyle(.page)
                .sheet(isPresented: $confirmPeriod) {
                    matchMenu(clock)
                }
            }
        }
        .sheet(isPresented: Binding(get: { model.askAddedTime }, set: { model.askAddedTime = $0 })) {
            AddedTimePicker { minutes in
                model.setAddedTime(minutes: minutes, at: Date())
                model.askAddedTime = false
            }
        }
        .sheet(isPresented: $showCoinToss) {
            CoinTossView()
        }
        .sheet(item: $actionTeam) { selection in
            TeamActionMenu(side: selection.side, model: model, shootout: selection.shootout)
        }
        .sheet(
            isPresented: Binding(
                get: { model.finalSyncPresented },
                set: { if !$0 { model.dismissFinalSync() } }
            )
        ) {
            finalSyncView
        }
    }

    private var assignedMatchesView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                Label("Atanan Maçlar", systemImage: "sportscourt.fill")
                    .font(.system(size: 14, weight: .bold, design: .rounded))

                ForEach(model.assignedMatches, id: \.match.id) { package in
                    let active = package.match.id == model.matchPackage?.match.id
                    AssignedMatchRow(
                        package: package,
                        isActive: active,
                        status: model.matchStatuses[package.match.id],
                        canDelete: model.canDeleteMatch(package),
                        action: {
                            model.selectMatch(package)
                            if model.matchPackage?.match.id == package.match.id { selectedTab = 0 }
                        },
                        onDelete: { pendingDeletion = package }
                    )
                    .disabled(!active && !model.canSelectAnotherMatch)
                }

                if !model.canSelectAnotherMatch {
                    Text(model.pendingSyncCount > 0 ? "Önce biten maç telefona gönderilmeli." : "Devam eden maç bitmeden değiştirilemez.")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 6)
        }
        .containerBackground(Color.black, for: .navigation)
        .task(id: model.pendingSyncCount) { await model.refreshAssignedStatuses() }
        .alert("Maçı sil", isPresented: deletionBinding, presenting: pendingDeletion) { package in
            Button("Sil", role: .destructive) { model.deleteMatch(package) }
            Button("Vazgeç", role: .cancel) { pendingDeletion = nil }
        } message: { package in
            Text("\(package.match.homeTeamName) – \(package.match.awayTeamName) saatten silinecek. Telefondaki kayıt silinmez.")
        }
    }

    private var deletionBinding: Binding<Bool> {
        Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
    }

    private var finalSyncView: some View {
        VStack(spacing: 9) {
            Image(systemName: model.finalSyncCompleted ? "iphone.and.arrow.forward" : "arrow.triangle.2.circlepath.icloud")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(model.finalSyncCompleted ? .green : .cyan)
                .symbolEffect(.pulse, isActive: !model.finalSyncCompleted)

            Text(model.finalSyncCompleted ? "Telefona Gönderildi" : "Telefona Gönderiliyor")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)

            Text(model.finalSyncCompleted ? "Maç bilgileri telefon tarafından alındı." : "\(model.pendingSyncCount) kayıt bekliyor. Telefon yakındaysa aktarım otomatik tamamlanır.")
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if model.finalSyncCompleted {
                Button("Tamam") { model.dismissFinalSync() }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
            } else {
                Button("Telefona Tekrar Gönder") { model.resendFinalData() }
                    .buttonStyle(.borderedProminent)
                    .tint(.cyan)
            }
        }
        .padding(8)
        .containerBackground(
            LinearGradient(colors: [Color.cyan.opacity(0.16), .black], startPoint: .top, endPoint: .bottom),
            for: .navigation
        )
    }

    private func scoreboard(clock: MatchClockState, now: Date, compact: Bool) -> some View {
        let homeTint = Color(hex: model.teamColor(.home)) ?? Color.blue
        let awayTint = Color(hex: model.teamColor(.away)) ?? Color.orange
        model.checkBoundaryAlert(for: clock)

        return VStack(spacing: compact ? 5 : 8) {
            headerBar(clock: clock, now: now, compact: compact)
            mainClockCard(clock: clock, now: now, compact: compact)
            modernScoreboardCard(clock: clock, homeTint: homeTint, awayTint: awayTint, compact: compact)
            bottomControl(clock: clock, homeTint: homeTint, awayTint: awayTint, compact: compact)
        }
        .padding(.horizontal, compact ? 4 : 6)
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.45) {
            confirmPeriod = true
            WKInterfaceDevice.current().play(.click)
        }
        .containerBackground(
            LinearGradient(
                colors: isLuminanceReduced
                    ? [Color.black, Color.black]
                    : clock.isFinished
                        ? [Color.green.opacity(0.18), Color.black]
                        : [homeTint.opacity(0.12), Color.black, awayTint.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            for: .navigation
        )
    }

    private func headerBar(clock: MatchClockState, now: Date, compact: Bool) -> some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                Circle()
                    .fill(statusDotColor(clock))
                    .frame(width: 5, height: 5)
                    .shadow(color: statusDotColor(clock).opacity(0.8), radius: 3)
                Text(periodBadgeText(clock))
                    .font(.system(size: compact ? 9 : 10, weight: .bold, design: .rounded))
                    .foregroundStyle(statusDotColor(clock))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(statusDotColor(clock).opacity(0.14))
            )

            Spacer()

            if eventsStarted && !clock.isFinished && clock.period != .halfTime && clock.period != .extraTimeBreak && !isLuminanceReduced {
                Button {
                    model.toggleClock(at: now)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: clock.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 8, weight: .bold))
                        Text(clock.isRunning ? "Durdur" : "Devam")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(clock.isRunning ? Color.orange : Color.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill((clock.isRunning ? Color.orange : Color.green).opacity(0.18))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clock.isRunning ? "Saati duraklat" : "Saati devam ettir")
            }

            if model.pendingSyncCount > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 8, weight: .bold))
                    Text("\(model.pendingSyncCount)")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.orange)
                .accessibilityLabel("\(model.pendingSyncCount) bekleyen eşitleme")
            } else {
                Image(systemName: "checkmark.icloud.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.35))
                    .accessibilityLabel("Eşitlendi")
            }
        }
        .padding(.horizontal, 2)
    }

    /// "+3 · Kalan 2:31" once regular time is up and added time was set; nil otherwise.
    private func addedTimeLine(clock: MatchClockState) -> (text: String, done: Bool)? {
        guard let added = MatchAlerts.current(clock, model.addedTime),
              let end = MatchAlerts.regularEnd(clock.period, halfMinutes: model.halfMinutes), clock.displayTime >= end,
              let left = MatchAlerts.addedRemaining(clock, model.addedTime, halfMinutes: model.halfMinutes) else { return nil }
        if left <= 0 { return ("+\(added.minutes) · Süre doldu", true) }
        let seconds = Int(left.rounded(.up))
        return (String(format: "+%d · Kalan %d:%02d", added.minutes, seconds / 60, seconds % 60), false)
    }

    private func mainClockCard(clock: MatchClockState, now: Date, compact: Bool) -> some View {
        VStack(spacing: 3) {
            Button {
                handleMainClockTap(at: now)
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    clockText(clock.displayTime, isFinished: clock.isFinished, isRunning: clock.isRunning, compact: compact)

                    if !clock.isRunning && !clock.isFinished && eventsStarted && clock.period != .halfTime {
                        Text("DURDU")
                            .font(.system(size: 7, weight: .black, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.orange.opacity(0.25)))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 6)
                .background(
                    RoundedRectangle(cornerRadius: 13)
                        .fill(Color.black)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13)
                                .strokeBorder(
                                    clock.isFinished
                                        ? Color.green.opacity(0.4)
                                        : (clock.isRunning ? Color.white.opacity(0.18) : Color.orange.opacity(0.35)),
                                    lineWidth: 1
                                )
                        )
                )
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture().onEnded { _ in
                    confirmPeriod = true
                }
            )
            .accessibilityLabel("Kayıp zaman kronometresini aç, uzun basarak devreyi ilerlet")

            if let line = addedTimeLine(clock: clock) {
                Text(line.text)
                    .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
                    .foregroundStyle(line.done ? Color.red : Color.orange)
                    .monospacedDigit()
            }

            if eventsStarted && !clock.isFinished && clock.period != .halfTime && clock.period != .extraTimeBreak && !isLuminanceReduced {
                compactStoppageClock(at: now)
            }
        }
    }

    private func modernScoreboardCard(clock: MatchClockState, homeTint: Color, awayTint: Color, compact: Bool) -> some View {
        // During the shootout the boxes count shootout goals; a tap opens the team menu, where
        // the goal entry records a shootout goal and cards stay available.
        let shootout = clock.period == .penalties && !clock.isFinished
        let shown = shootout ? model.shootoutScore : model.score

        return VStack(spacing: 2) {
            if shootout {
                Text("Maç \(model.score.home)-\(model.score.away)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 5) {
                teamScoreBox(
                    side: .home,
                    score: shown.home,
                    tint: homeTint,
                    compact: compact,
                    shootout: shootout
                )

                teamScoreBox(
                    side: .away,
                    score: shown.away,
                    tint: awayTint,
                    compact: compact,
                    shootout: shootout
                )
            }
        }
        .padding(.horizontal, 1)
    }

    private func teamScoreBox(side: MatchSide, score: Int, tint: Color, compact: Bool, shootout: Bool) -> some View {
        Button {
            if eventsStarted {
                actionTeam = TeamActionSelection(side: side, shootout: shootout)
            } else {
                kickoffSide = side
            }
        } label: {
            HStack(spacing: 3) {
                if side == .home {
                    HStack(spacing: 2) {
                        Text(model.teamLabel(side))
                            .font(.system(size: compact ? 11 : 13, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        if kickoffSide == side && !eventsStarted {
                            Image(systemName: "figure.soccer")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }

                    Spacer(minLength: 2)

                    Text("\(score)")
                        .font(.system(size: compact ? 27 : 32, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                } else {
                    Text("\(score)")
                        .font(.system(size: compact ? 27 : 32, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())

                    Spacer(minLength: 2)

                    HStack(spacing: 2) {
                        if kickoffSide == side && !eventsStarted {
                            Image(systemName: "figure.soccer")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                        }

                        Text(model.teamLabel(side))
                            .font(.system(size: compact ? 11 : 13, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 4 : 5)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.95), tint.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: tint.opacity(0.45), radius: 4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.teamLabel(side)) skoru \(score), olay eklemek için dokunun")
    }

    @ViewBuilder
    private func bottomControl(clock: MatchClockState, homeTint: Color, awayTint: Color, compact: Bool) -> some View {
        if !isLuminanceReduced {
            if !eventsStarted {
                if let kickoffSide {
                    Button {
                        model.startMatch(kickoffSide: kickoffSide, at: Date())
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .black))
                            Text("\(model.teamLabel(kickoffSide)) Başla")
                                .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, compact ? 5 : 7)
                        .background(
                            Capsule().fill(kickoffSide == .home ? homeTint : awayTint)
                        )
                        .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                } else {
                    VStack(spacing: 3) {
                        HStack(spacing: 4) {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 8))
                            Text("Vuruş yapan takıma dokunun")
                                .font(.system(size: compact ? 8 : 9, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button("Saha") { showPitchMenu = true }
                                .foregroundStyle(.orange)
                            Button("Yazı tura") { showCoinToss = true }
                                .foregroundStyle(CoinTossView.coin)
                        }
                        .font(.system(size: compact ? 9 : 10, weight: .bold, design: .rounded))
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                    .confirmationDialog("Saha", isPresented: $showPitchMenu, titleVisibility: .visible) {
                        Button("Orta Noktayı İşaretle") { model.markPitch("center") }
                        Button("Köşe Bayrağını İşaretle") { model.markPitch("corner") }
                        Button(model.tracker.isEnabled ? "Konum Kaydını Kapat" : "Konum Kaydını Aç") { model.toggleTracking() }
                        Button("Ana menü") { onHome() }
                        Button("Vazgeç", role: .cancel) {}
                    } message: {
                        Text("Isı haritası için önce orta noktada, sonra bir köşe bayrağında durup işaretleyin.")
                    }
                }
            } else if clock.period == .halfTime {
                VStack(spacing: 2) {
                    Button {
                        confirmPeriod = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .black))
                            Text("2. Yarıyı Başlat")
                                .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, compact ? 5 : 7)
                        .background(Capsule().fill(Color.green))
                        .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)

                    // The referee needs the kicking-off team before restarting, not only in the flow.
                    if let kicker = secondHalfKicker {
                        Text("\(kicker) başlar")
                            .font(.system(size: compact ? 9 : 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            } else if clock.period == .extraTimeBreak {
                Button {
                    confirmPeriod = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .black))
                        Text("2. Uzatmayı Başlat")
                            .font(.system(size: compact ? 11 : 12, weight: .bold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 5 : 7)
                    .background(Capsule().fill(Color.green))
                    .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            } else if clock.isFinished {
                HStack(spacing: 4) {
                    Image(systemName: "flag.checkered")
                        .font(.system(size: 9, weight: .bold))
                    Text("MAÇ TAMAMLANDI")
                        .font(.system(size: compact ? 9 : 10, weight: .black, design: .rounded))
                }
                .foregroundStyle(Color.green)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.green.opacity(0.18)))
            }
        }
    }

    private func statusDotColor(_ clock: MatchClockState) -> Color {
        if clock.isFinished { return .green }
        if clock.period == .halfTime || clock.period == .extraTimeBreak { return .blue }
        return clock.isRunning ? .green : .orange
    }

    private func periodBadgeText(_ clock: MatchClockState) -> String {
        if clock.isFinished { return "BİTTİ" }
        return model.following ? "\(periodLabel(clock.period)) · TAKİP" : periodLabel(clock.period)
    }

    private var history: some View {
        let homeTint = Color(hex: model.teamColor(.home)) ?? Color.blue
        let awayTint = Color(hex: model.teamColor(.away)) ?? Color.orange

        return ScrollView {
            VStack(spacing: 5) {
                HStack {
                    HStack(spacing: 3) {
                        Circle().fill(homeTint).frame(width: 5, height: 5)
                        Text(model.teamLabel(.home))
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(homeTint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text("OLAYLAR")
                        .font(.system(size: 8, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 3) {
                        Text(model.teamLabel(.away))
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(awayTint)
                        Circle().fill(awayTint).frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 4)

                if hasUndoableEvent {
                    HStack {
                        Spacer()
                        Button { model.undoLast(at: Date()) } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("Geri Al")
                            }
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasUndoableEvent)
                        .accessibilityLabel("Son olayı geri al")
                    }
                }

                if matchEvents.isEmpty && !hasSecondHalfStarted {
                    Text("Henüz gol, kart veya değişiklik yok")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                } else {
                    if firstHalfEvents.isEmpty && hasSecondHalfStarted {
                        Text("1. Yarıda kart/gol yok")
                            .font(.system(size: 8, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.6))
                    } else {
                        ForEach(firstHalfEvents) { event in
                            timelineRow(event)
                        }
                    }

                    if hasSecondHalfStarted || !secondHalfEvents.isEmpty {
                        secondHalfDivider

                        if secondHalfEvents.isEmpty {
                            Text("2. Yarıda henüz olay yok")
                                .font(.system(size: 8, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary.opacity(0.6))
                        } else {
                            ForEach(secondHalfEvents) { event in
                                timelineRow(event)
                            }
                        }
                    }

                    if !extraTimeEvents.isEmpty {
                        extraTimeDivider
                        ForEach(extraTimeEvents) { event in
                            timelineRow(event)
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private var performance: some View {
        let tracker = model.workout
        return ScrollView {
            VStack(spacing: 8) {
                Text("PERFORMANS")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                HStack(spacing: 7) {
                    metric("Mesafe", tracker.distanceMeters >= 1000
                           ? String(format: "%.2f km", tracker.distanceMeters / 1000)
                           : String(format: "%.0f m", tracker.distanceMeters), "figure.run")
                    metric("Nabız", tracker.heartRate > 0 ? String(format: "%.0f bpm", tracker.heartRate) : "--", "heart.fill")
                }
                HStack(spacing: 7) {
                    metric("Hız", String(format: "%.1f km/sa", tracker.currentSpeedKPH), "speedometer")
                    metric("Maks.", String(format: "%.1f km/sa", tracker.maxSpeedKPH), "bolt.fill")
                }
                if tracker.authorizationDenied {
                    Text("Sağlık izni gerekli").font(.caption2).foregroundStyle(.orange)
                } else if let message = tracker.errorMessage {
                    Text(message).font(.caption2).foregroundStyle(.red)
                } else {
                    Label(tracker.isActive ? (tracker.isPaused ? "Devre arası" : "Kayıt aktif") : "Kayıt hazır", systemImage: tracker.isActive ? "record.circle" : "checkmark.circle")
                        .font(.caption2).foregroundStyle(tracker.isActive && !tracker.isPaused ? .green : .secondary)
                }
            }.padding(.horizontal, 7)
        }
    }

    private func metric(_ label: String, _ value: String, _ icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.caption).foregroundStyle(.orange)
            Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.07)))
    }

    private func timelineRow(_ event: MatchEvent) -> some View {
        let side = eventSide(event)
        return HStack(alignment: .center, spacing: 3) {
            if side == .home {
                homeEventChip(event)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity)
            }

            minuteBadge(event)

            if side == .away {
                awayEventChip(event)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 1)
    }

    private func homeEventChip(_ event: MatchEvent) -> some View {
        HStack(spacing: 3) {
            Image(systemName: eventIcon(event))
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(eventColor(event))

            Text(eventShortDescription(event))
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .lineLimit(1)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(eventColor(event).opacity(0.6), lineWidth: 1)
                )
        )
    }

    private func awayEventChip(_ event: MatchEvent) -> some View {
        HStack(spacing: 3) {
            Text(eventShortDescription(event))
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .lineLimit(1)
                .foregroundStyle(.white)

            Image(systemName: eventIcon(event))
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(eventColor(event))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(eventColor(event).opacity(0.6), lineWidth: 1)
                )
        )
    }

    private func minuteBadge(_ event: MatchEvent) -> some View {
        Text(eventMinute(event))
            .font(.system(size: 7.5, weight: .black, design: .rounded).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(Color.black)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.3), lineWidth: 0.8))
            )
            .fixedSize()
            .frame(width: 32)
    }

    private var secondHalfDivider: some View {
        HStack(spacing: 4) {
            Rectangle()
                .fill(LinearGradient(colors: [.clear, .white.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)

            HStack(spacing: 3) {
                Image(systemName: "flag.2.crossed.fill")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.green)
                Text(secondHalfKickoffLabel)
                    .font(.system(size: 8, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(Color.black)
                    .overlay(Capsule().strokeBorder(Color.green.opacity(0.7), lineWidth: 1))
            )

            Rectangle()
                .fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)
        }
        .padding(.vertical, 3)
    }

    private var extraTimeDivider: some View {
        HStack(spacing: 4) {
            Rectangle()
                .fill(LinearGradient(colors: [.clear, .white.opacity(0.35)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)

            Text("UZATMALAR")
                .font(.system(size: 8, weight: .black, design: .rounded))
                .foregroundStyle(.yellow)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule()
                        .fill(Color.black)
                        .overlay(Capsule().strokeBorder(Color.yellow.opacity(0.7), lineWidth: 1))
                )

            Rectangle()
                .fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)
        }
        .padding(.vertical, 3)
    }

    private func eventSide(_ event: MatchEvent) -> MatchSide? {
        switch event.payload {
        case .goal(let side, _, _), .card(_, let side, _, _), .substitution(let side, _, _), .shootoutGoal(let side):
            return side
        case .note(let value) where value.hasPrefix("kickoff:"):
            return MatchSide(rawValue: String(value.dropFirst("kickoff:".count)))
        default:
            return nil
        }
    }

    private func compactStoppageClock(at date: Date) -> some View {
        let elapsed = accumulatedStoppage
            + (stoppageStartedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)

        return HStack(spacing: 7) {
            Image(systemName: "timer")
                .font(.caption)
            Text(stopwatchText(elapsed))
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
            Button { resetStoppageClock() } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color.orange.opacity(0.72))
                .shadow(color: .orange.opacity(0.45), radius: 5)
        )
        .onTapGesture { toggleStoppageClock(at: date) }
    }

    private var eventsStarted: Bool { model.hasKickedOff }

    private var hasUndoableEvent: Bool {
        MatchEngine.activeEvents(model.events).contains { event in
            switch event.payload {
            case .goal, .shootoutGoal, .card, .substitution: true
            case .note(let value): value.hasPrefix("kickoff:")
            default: false
            }
        }
    }

    private func clockText(_ displayTime: TimeInterval, isFinished: Bool, isRunning: Bool, compact: Bool) -> some View {
        let seconds = Int(displayTime)
        let minPart = seconds / 60
        let secPart = seconds % 60

        return HStack(spacing: 1) {
            Text(String(format: "%02d", minPart))
                .font(.system(size: compact ? 34 : 42, weight: .black, design: .rounded).monospacedDigit())
            Text(":")
                .font(.system(size: compact ? 28 : 32, weight: .bold, design: .rounded))
                .opacity(isRunning && !isLuminanceReduced ? 0.9 : 0.6)
            Text(String(format: "%02d", secPart))
                .font(.system(size: compact ? 34 : 42, weight: .black, design: .rounded).monospacedDigit())
        }
        .contentTransition(.numericText())
        .foregroundStyle(
            isFinished
                ? Color.green
                : isLuminanceReduced
                    ? Color.white.opacity(0.85)
                    : Color.white
        )
    }

    private func handleMainClockTap(at date: Date) {
        if !showStoppageClock { showStoppageClock = true }
        toggleStoppageClock(at: date)
    }

    private var matchEvents: [MatchEvent] {
        MatchEngine.activeEvents(model.events).filter { event in
            switch event.payload {
            case .goal, .shootoutGoal, .card, .substitution: true
            default: false
            }
        }
    }

    private var firstHalfEvents: [MatchEvent] {
        matchEvents.filter { event in
            let p = model.eventClock(event).period
            return p == .firstHalf || p == .halfTime
        }
    }

    private var secondHalfEvents: [MatchEvent] {
        matchEvents.filter { event in
            let p = model.eventClock(event).period
            return p == .secondHalf
        }
    }

    private var extraTimeEvents: [MatchEvent] {
        matchEvents.filter { event in
            let p = model.eventClock(event).period
            return p != .firstHalf && p != .halfTime && p != .secondHalf
        }
    }

    private var hasSecondHalfStarted: Bool {
        model.events.contains { event in
            switch event.payload {
            case .periodStarted(let period):
                return period == .secondHalf || period == .extraTimeFirst || period == .extraTimeSecond || period == .penalties
            case .periodEnded(let period):
                return period == .firstHalf || period == .secondHalf || period == .extraTimeFirst || period == .extraTimeSecond || period == .penalties
            default:
                return false
            }
        }
    }

    /// "Maç Yönetimi": each choice a box with its icon; the sheet's close button cancels.
    private func matchMenu(_ clock: MatchClockState) -> some View {
        let run: (@escaping () -> Void) -> () -> Void = { action in { confirmPeriod = false; action() } }
        return ScrollView {
            VStack(spacing: 6) {
                Text("Maç Yönetimi")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .frame(maxWidth: .infinity, alignment: .leading)
                // A period ended by mistake goes on, as on the other watches.
                if model.canReopenPeriod && !clock.isRunning {
                    IconRow(title: "Devreyi Yeniden Aç", subtitle: "Yanlışlıkla bitirilen devre devam eder", icon: "arrow.uturn.backward",
                            tint: .orange, action: run { model.resumeMatch(at: Date()) })
                }
                if clock.isFinished {
                    IconRow(title: "Telefona Gönder", icon: "iphone", action: run { model.resendFinalData() })
                    IconRow(title: "Maçı Sıfırla", subtitle: "Tüm olaylar silinir", icon: "arrow.counterclockwise",
                            tint: .red, titleColor: .red, action: run { model.restartMatch() })
                } else {
                    if MatchAlerts.regularEnd(clock.period) != nil {
                        IconRow(title: "Uzatma süresi",
                                subtitle: MatchAlerts.current(clock, model.addedTime).map { "+\($0.minutes) dk" },
                                icon: "plus", tint: .orange, action: run { model.askAddedTime = true })
                    }
                    switch clock.period {
                    case .firstHalf:
                        IconRow(title: "İlk Yarıyı Bitir", icon: "flag.checkered", action: run { model.advancePeriod(at: Date()) })
                    case .halfTime:
                        IconRow(title: "İkinci Yarıyı Başlat", icon: "play.fill", action: run { model.advancePeriod(at: Date()) })
                    case .secondHalf:
                        IconRow(title: "Maçı Bitir", subtitle: "\(model.halfMinutes * 2):00", icon: "stop.fill",
                                tint: .red, action: run { model.finishMatch(at: Date()) })
                    case .extraTimeFirst:
                        IconRow(title: "1. Uzatmayı Bitir", icon: "flag.checkered", action: run { model.advancePeriod(at: Date()) })
                        IconRow(title: "Maçı Bitir", icon: "stop.fill", tint: .red, action: run { model.finishMatch(at: Date()) })
                    case .extraTimeBreak:
                        IconRow(title: "2. Uzatmayı Başlat", icon: "play.fill", action: run { model.advancePeriod(at: Date()) })
                        IconRow(title: "Maçı Bitir", icon: "stop.fill", tint: .red, action: run { model.finishMatch(at: Date()) })
                    case .extraTimeSecond:
                        IconRow(title: model.format == .penalties ? "Penaltılara Geç" : "Maçı Bitir",
                                icon: model.format == .penalties ? "soccerball" : "stop.fill",
                                tint: model.format == .penalties ? .refAccent : .red, action: run { model.finishMatch(at: Date()) })
                    default:
                        EmptyView()
                    }
                }
                IconRow(title: "Ana Menü", icon: "house.fill", action: run { onHome() })
            }
            .padding(.horizontal, 4)
        }
    }

    private func eventMinute(_ event: MatchEvent) -> String {
        let clock = model.eventClock(event)
        let minute = Int(clock.displayTime) / 60
        let boundary = MatchAlerts.regularEnd(clock.period, halfMinutes: model.halfMinutes).map { Int($0) / 60 }
        if let boundary, minute > boundary { return "\(boundary)+\(minute - boundary)'" }
        return "\(minute)'"
    }

    private func eventShortDescription(_ event: MatchEvent) -> String {
        switch event.payload {
        case .goal(_, let scorer, let goalType):
            if let scorer { return personShortLabel(scorer) }
            return GoalTypeLabel.title(goalType)
        case .card(let kind, _, let person, _):
            let prefix = kind == .yellow ? "Sarı" : kind == .red ? "Kırmızı" : "Ceza"
            return "\(prefix) \(personShortLabel(person))"
        case .substitution(_, let playerOut, let playerIn):
            return "\(substitutionLabel(playerOut))➔\(substitutionLabel(playerIn))"
        case .shootoutGoal: return "Penaltı golü"
        case .note(let value) where value.hasPrefix("kickoff:"): return "İlk vuruş"
        default: return ""
        }
    }

    /// A substitution row holds two people: the shirt number, or the first three letters of the name.
    private func substitutionLabel(_ person: PersonReference) -> String {
        if let number = person.number { return "\(number)" }
        if let name = person.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return String(name.prefix(3)) }
        return "?"
    }

    private func personShortLabel(_ person: PersonReference?) -> String {
        guard let person else { return "-" }
        if let number = person.number {
            if let name = person.name, !name.isEmpty {
                return "\(number) \(name.prefix(4))"
            }
            return "\(number)"
        }
        if let name = person.name, !name.isEmpty {
            return String(name.prefix(6))
        }
        return "Oyuncu"
    }

    private func eventDescription(_ event: MatchEvent) -> String {
        switch event.payload {
        case .goal(_, let scorer, let goalType):
            return "\(GoalTypeLabel.title(goalType)) · \(personLabel(scorer))"
        case .card(let kind, _, let person, _):
            let card = kind == .yellow ? "Sarı kart" : "Kırmızı kart"
            return "\(card) · \(personLabel(person))"
        case .substitution(_, let playerOut, let playerIn):
            return "\(personLabel(playerOut)) → \(personLabel(playerIn))"
        case .shootoutGoal(let side): return "Penaltı golü · \(model.teamLabel(side))"
        default: return ""
        }
    }

    private func personLabel(_ person: PersonReference?) -> String {
        guard let person else { return "Oyuncu belirtilmedi" }
        if let number = person.number, let name = person.name { return "\(number) \(name)" }
        if let name = person.name { return name }
        if let number = person.number { return "\(number)" }
        return "Oyuncu"
    }

    private func eventIcon(_ event: MatchEvent) -> String {
        switch event.payload {
        case .goal, .shootoutGoal: "soccerball"
        case .card: "rectangle.portrait.fill"
        case .substitution: "arrow.left.arrow.right"
        case .note(let value) where value.hasPrefix("kickoff:"): "figure.soccer"
        default: "circle"
        }
    }

    private func eventColor(_ event: MatchEvent) -> Color {
        switch event.payload {
        case .goal, .shootoutGoal: .green
        case .card(let kind, _, _, _): kind == .yellow ? .yellow : .red
        case .substitution: .blue
        case .note(let value) where value.hasPrefix("kickoff:"): .green
        default: .secondary
        }
    }

    private var secondHalfKickoffLabel: String {
        secondHalfKicker.map { "2. YARI · \($0) BAŞLAR" } ?? "2. YARI"
    }

    /// The team that did not kick off the first half; nil for a crew member, whose kick-off side means nothing.
    private var secondHalfKicker: String? {
        guard let first = model.kickoffSide, !model.following else { return nil }
        return model.teamLabel(first == .home ? .away : .home)
    }

    private func toggleStoppageClock(at date: Date) {
        if let startedAt = stoppageStartedAt {
            accumulatedStoppage += max(0, date.timeIntervalSince(startedAt))
            stoppageStartedAt = nil
        } else {
            stoppageStartedAt = date
        }
    }

    private func resetStoppageClock() {
        accumulatedStoppage = 0
        stoppageStartedAt = nil
    }

    private func stopwatchText(_ interval: TimeInterval) -> String {
        let tenths = max(0, Int(interval * 10))
        return String(format: "%02d:%02d.%01d", tenths / 600, (tenths / 10) % 60, tenths % 10)
    }

    private func destructivePeriodAction(_ period: MatchPeriod) -> Bool {
        period == .secondHalf || period == .extraTimeSecond || period == .penalties
    }

    private func periodLabel(_ period: MatchPeriod) -> String {
        switch period {
        case .firstHalf: "1. YARI"
        case .halfTime: "DEVRE ARASI"
        case .secondHalf: "2. YARI"
        case .extraTimeFirst: "UZATMA 1"
        case .extraTimeBreak: "UZATMA ARASI"
        case .extraTimeSecond: "UZATMA 2"
        case .penalties: "PENALTILAR"
        }
    }
}

private struct AssignedMatchRow: View {
    let package: WatchMatchPackage
    let isActive: Bool
    let status: AssignedMatchStatus?
    let canDelete: Bool
    let action: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(package.match.homeTeamName + " – " + package.match.awayTeamName)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .lineLimit(2)
                        Spacer(minLength: 3)
                        Image(systemName: statusSymbol)
                            .foregroundStyle(statusColor)
                    }
                    HStack(spacing: 4) {
                        Text(String(package.match.scheduledAt.prefix(16)).replacingOccurrences(of: "T", with: " "))
                        if let status, status.isFinished, !status.isSynced {
                            Text("· \(status.pendingCount) kayıt bekliyor")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(rowBackground)
            }
            .buttonStyle(.plain)

            if canDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.red)
                        .frame(width: 30, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Maçı sil")
            }
        }
    }

    /// Finished and sent is the only state that earns a tick; finished with
    /// records still queued must not look settled.
    private var statusSymbol: String {
        guard let status, status.isFinished else {
            return isActive ? "play.circle.fill" : "chevron.right"
        }
        return status.isSynced ? "checkmark.circle.fill" : "arrow.up.circle.fill"
    }

    private var statusColor: Color {
        guard let status, status.isFinished else {
            return isActive ? Color.cyan : Color.secondary
        }
        return status.isSynced ? Color.green : Color.orange
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(isActive ? Color.green.opacity(0.18) : Color(white: 0.12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isActive ? Color.green.opacity(0.55) : Color.white.opacity(0.10))
            )
    }
}

private struct TeamActionSelection: Identifiable {
    let id = UUID()
    let side: MatchSide
    /// During the shootout the goal entry records a shootout goal; cards stay available.
    var shootout = false
}

private struct TeamActionMenu: View {
    @Environment(\.dismiss) private var dismiss
    let side: MatchSide
    let model: LiveMatchModel
    var shootout = false

    private var tint: Color { Color(hex: model.teamColor(side)) ?? (side == .home ? .blue : .cyan) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                    Text(model.teamLabel(side))
                        .font(.system(size: 13, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    Capsule()
                        .fill(tint.opacity(0.80))
                        .shadow(color: tint.opacity(0.4), radius: 3)
                )

                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        entry(.yellowCard, icon: "rectangle.portrait.fill", label: "Sarı Kart", color: .yellow, solidInk: .black)
                        entry(.redCard, icon: "rectangle.portrait.fill", label: "Kırmızı Kart", color: .red, solidInk: .white)
                    }

                    HStack(spacing: 6) {
                        if shootout {
                            shootoutGoalEntry
                        } else {
                            entry(.goal, icon: "soccerball", label: "Gol", color: .green)
                        }
                        entry(.substitution, icon: "arrow.left.arrow.right", label: "Değişiklik", color: .blue)
                    }
                }
            }
            .padding(.horizontal, 6)
            .containerBackground(
                LinearGradient(
                    colors: [tint.opacity(0.20), Color.black],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                for: .navigation
            )
        }
    }

    /// One tap records the shootout goal; there is no scorer or goal type to ask for.
    private var shootoutGoalEntry: some View {
        Button {
            model.addShootoutGoal(side: side, at: Date())
            WKInterfaceDevice.current().play(.click)
            dismiss()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "soccerball")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(Color.green)
                Text("Penaltı golü")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: 15)
                    .fill(Color.green.opacity(0.18))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(Color.green.opacity(0.38), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.teamLabel(side)) penaltı golü")
    }

    private func entry(
        _ action: FieldAction,
        icon: String,
        label: String,
        color: Color,
        // Set for cards: filled in their full colour so they read like the real card.
        solidInk: Color? = nil
    ) -> some View {
        NavigationLink {
            EventEntryView(
                pending: PendingFieldAction(action: action, occurredAt: Date(), side: side),
                model: model,
                dismiss: { dismiss() }
            )
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(solidInk ?? color)
                    .shadow(color: solidInk == nil ? color.opacity(0.6) : .clear, radius: 4)
                Text(label)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(solidInk ?? .white)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(
                RoundedRectangle(cornerRadius: 15)
                    .fill(solidInk == nil ? color.opacity(0.18) : color)
                    .overlay(
                        RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(solidInk == nil ? color.opacity(0.38) : color, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(model.teamLabel(side)) \(label)")
    }
}

extension Color {
    init?(hex: String?) {
        guard var hex else { return nil }
        hex = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xff) / 255,
            green: Double((value >> 8) & 0xff) / 255,
            blue: Double(value & 0xff) / 255
        )
    }
}

/// "Uzatma kaç dakika?" as a grid of 1-10 and a skip choice.
private struct AddedTimePicker: View {
    let onPick: (Int?) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Uzatma kaç dakika?")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                    ForEach(MatchAlerts.addedMinutes, id: \.self) { minutes in
                        Button { onPick(minutes) } label: {
                            Text("+\(minutes)")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.25)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Uzatma \(minutes) dakika")
                    }
                }
                Button("Geç") { onPick(nil) }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 4)
        }
    }
}
