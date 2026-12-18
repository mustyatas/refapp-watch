import Foundation
import Observation
import WatchKit
import RefAppWatchCore

/// What the assigned-match list needs to know about one match without making it
/// the active one: whether it has been played out, and whether anything is
/// still waiting to reach the phone.
struct AssignedMatchStatus: Equatable, Sendable {
    var isFinished: Bool
    var pendingCount: Int

    var isSynced: Bool { pendingCount == 0 }
}

@MainActor @Observable
final class LiveMatchModel {
    private(set) var events: [MatchEvent] = []
    private(set) var errorMessage: String?
    private(set) var pendingSyncCount = 0
    private(set) var matchPackage: WatchMatchPackage?
    /// A crew member's watch: it times their own run; the referee enters the events.
    var following: Bool { matchPackage?.following == true }
    private(set) var assignedMatches: [WatchMatchPackage] = []
    private(set) var matchStatuses: [String: AssignedMatchStatus] = [:]
    private(set) var finalSyncPresented = false
    private(set) var finalSyncCompleted = false
    private(set) var matchID: UUID
    let deviceID = LiveMatchModel.persistentDeviceID()
    private(set) var format: MatchFormat = .regulation
    let workout = WorkoutTrackingManager()
    let tracker = MatchTrackRecorder()
    let training = TrainingStore()

    private var store: EventStore
    private let syncCoordinator: WatchSyncCoordinator

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let initialMatchID = Self.persistentUUID(forKey: "refapp.watch.active-match-id")
        matchID = initialMatchID
        store = EventStore(fileURL: Self.eventStoreURL(base: base, matchID: initialMatchID))
        syncCoordinator = WatchSyncCoordinator()
        syncCoordinator.configure(
            eventProvider: { [weak self] in self?.events ?? [] },
            incomingEventsHandler: { [weak self] incoming in self?.mergeIncoming(incoming) },
            matchPackageHandler: { [weak self] package in self?.acceptMatchPackage(package) },
            statusHandler: { [weak self] count in
                self?.pendingSyncCount = count
                if self?.finalSyncPresented == true, count == 0 {
                    self?.finalSyncCompleted = true
                }
            }
        )
        syncCoordinator.quickMatchProvider = { [weak self] in
            guard let package = self?.matchPackage, package.quick else { return nil }
            return package.match
        }
        syncCoordinator.start()
        tracker.heartRate = { [weak self] in self?.workout.heartRate ?? 0 }
        tracker.send = { [weak self] data in self?.syncCoordinator.sendRawBatch(data) }
        training.send = { [weak self] data in self?.syncCoordinator.sendFitnessSession(data) }
        syncCoordinator.batchAcknowledged = { [weak self] batchID in
            self?.tracker.acknowledge(batchID: batchID)
            self?.training.acknowledge(id: batchID)
        }
        // The session activates asynchronously; resending here would be dropped.
        syncCoordinator.sessionActivated = { [weak self] in
            guard let self else { return }
            for data in self.tracker.pendingBatches() { self.syncCoordinator.sendRawBatch(data) }
            for data in self.training.pendingSessions() { self.syncCoordinator.sendFitnessSession(data) }
        }
        restoreMatchPackage()
        Task { await restore() }
    }

    /// Alerts already given, as "period/alert", so each fires once per period.
    private var alertedBoundaries: Set<String> = []
    /// Added time per match ID, kept on the watch only.
    private var addedTimes: [String: AddedTime] = LiveMatchModel.loadAddedTimes()
    /// Set when regular time is up, so the live screen asks for the added time.
    var askAddedTime = false

    var addedTime: AddedTime? { addedTimes[matchID.uuidString] }

    func clock(at date: Date) -> MatchClockState { MatchEngine.clock(from: events, format: format, now: date, halfMinutes: halfMinutes) }

    var halfMinutes: Int { matchPackage?.match.playedHalfMinutes ?? MatchEngine.defaultHalfMinutes }
    var score: MatchScore { MatchEngine.score(from: events) }
    var shootoutScore: MatchScore { MatchEngine.shootoutScore(from: events) }
    var canSelectAnotherMatch: Bool {
        !hasKickedOff || (clock(at: Date()).isFinished && pendingSyncCount == 0)
    }

    /// Pitch marks are notes written before kick-off, so "has events" no longer means
    /// "has started".
    var hasKickedOff: Bool {
        events.contains { event in
            if case .periodStarted = event.payload { return true }
            return false
        }
    }

    func markPitch(_ which: String) {
        tracker.mark(which) { [weak self] lat, lon in
            self?.append(.note("pitch:" + which + ":" + String(format: "%.7f,%.7f", lat, lon)), at: Date())
        }
    }

    func toggleTracking() {
        tracker.isEnabled.toggle()
        if !tracker.isEnabled { tracker.stop() }
    }

    /// Each alert has its own haptic so the referee can tell them apart without looking.
    func checkBoundaryAlert(for clock: MatchClockState) {
        guard let alert = MatchAlerts.due(clock, addedTime, halfMinutes: halfMinutes) else { return }
        let key = "\(clock.period.rawValue)/\(alert)"
        guard !alertedBoundaries.contains(key) else { return }
        alertedBoundaries.insert(key)
        switch alert {
        case .warning: WKInterfaceDevice.current().play(.directionUp)
        case .regularEnd: WKInterfaceDevice.current().play(.notification)
        case .addedTimeUp: WKInterfaceDevice.current().play(.stop)
        }
        // Called while the view renders; ask on the next turn of the run loop.
        if alert == .regularEnd, MatchAlerts.current(clock, addedTime) == nil {
            Task { @MainActor [weak self] in self?.askAddedTime = true }
        }
    }

    /// Sets the added time for the period being played; nil clears it.
    func setAddedTime(minutes: Int?, at date: Date) {
        let key = matchID.uuidString
        addedTimes[key] = minutes.map { AddedTime(period: clock(at: date).period, minutes: $0) }
        Self.saveAddedTimes(addedTimes)
    }

    private static let addedTimesKey = "refapp.watch.added-times"

    private static func loadAddedTimes() -> [String: AddedTime] {
        guard let data = UserDefaults.standard.data(forKey: addedTimesKey),
              let decoded = try? JSONDecoder().decode([String: AddedTime].self, from: data) else { return [:] }
        return decoded
    }

    private static func saveAddedTimes(_ value: [String: AddedTime]) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: addedTimesKey) }
    }

    func teamLabel(_ side: MatchSide) -> String {
        let name = side == .home
            ? matchPackage?.match.homeTeamName
            : matchPackage?.match.awayTeamName
        return name?.isEmpty == false ? String(name!.prefix(8)).uppercased() : side == .home ? "EV" : "DEP"
    }

    func teamColor(_ side: MatchSide) -> String? {
        side == .home ? matchPackage?.match.homeColor : matchPackage?.match.awayColor
    }

    func playerNumbers(for side: MatchSide) -> [Int] {
        let numbers = matchPackage?.roster
            .filter { $0.side == side }
            .compactMap(\.number) ?? []
        return numbers.isEmpty ? Array(1...99) : Array(Set(numbers)).sorted()
    }

    func rosterPlayers(for side: MatchSide) -> [WatchRosterPlayer] {
        let assigned = matchPackage?.roster
            .filter { $0.side == side }
            .sorted { ($0.number ?? 999, $0.name) < ($1.number ?? 999, $1.name) } ?? []
        return assigned.isEmpty ? demoPlayers(for: side) : assigned
    }

    func activePlayers(for side: MatchSide) -> [WatchRosterPlayer] {
        // Without a starting eleven the whole squad may be on the pitch.
        let squad = rosterPlayers(for: side)
        var active = squad.contains(where: \.isStarter) ? squad.filter(\.isStarter) : squad
        var yellowCounts: [String: Int] = [:]
        for event in MatchEngine.activeEvents(events) {
            switch event.payload {
            case .substitution(let eventSide, let playerOut, let playerIn) where eventSide == side:
                active.removeAll { matches($0, playerOut) }
                if let incoming = rosterPlayers(for: side).first(where: { matches($0, playerIn) }),
                   !active.contains(where: { $0.id == incoming.id }) {
                    active.append(incoming)
                }
            case .card(let kind, let eventSide, let person, _) where eventSide == side && person.role == .player:
                let key = personKey(person)
                if kind == .yellow {
                    yellowCounts[key, default: 0] += 1
                    if yellowCounts[key, default: 0] >= 2 { active.removeAll { matches($0, person) } }
                } else if kind == .red {
                    active.removeAll { matches($0, person) }
                }
            default: break
            }
        }
        return active.sorted { ($0.number ?? 999, $0.name) < ($1.number ?? 999, $1.name) }
    }

    func benchPlayers(for side: MatchSide) -> [WatchRosterPlayer] {
        let roster = rosterPlayers(for: side)
        let activeIDs = Set(activePlayers(for: side).map(\.id))
        let usedIncomingIDs = Set(MatchEngine.activeEvents(events).compactMap { event -> String? in
            guard case .substitution(let eventSide, _, let playerIn) = event.payload, eventSide == side else { return nil }
            return roster.first(where: { matches($0, playerIn) })?.id
        })
        // Without a starting eleven anyone still on the list may come on, once.
        guard roster.contains(where: \.isStarter) else {
            return activePlayers(for: side).filter { !usedIncomingIDs.contains($0.id) }
        }
        return roster.filter { !$0.isStarter && !activeIDs.contains($0.id) && !usedIncomingIDs.contains($0.id) }
    }

    private func matches(_ player: WatchRosterPlayer, _ person: PersonReference) -> Bool {
        if let number = person.number, let playerNumber = player.number { return number == playerNumber }
        return person.name?.localizedCaseInsensitiveCompare(player.name) == .orderedSame
    }

    private func personKey(_ person: PersonReference) -> String {
        if let number = person.number { return "n:\(number)" }
        return "s:\(person.name?.lowercased() ?? "")"
    }

    func staffMembers(for side: MatchSide) -> [WatchStaffMember] {
        matchPackage?.staff.filter { $0.side == side } ?? []
    }

    func toggleClock(at date: Date) {
        let clock = clock(at: date)
        guard !clock.isFinished, clock.period != .halfTime, clock.period != .extraTimeBreak else { return }
        let payload: MatchEventPayload
        if !hasKickedOff {
            payload = .periodStarted(.firstHalf)
            Task { await workout.start(at: date) }
            tracker.start(matchID: matchID, deviceID: deviceID)
        }
        else { payload = clock.isRunning ? .clockPaused(reason: nil) : .clockResumed }
        append(payload, at: date)
    }

    func startMatch(kickoffSide: MatchSide, at date: Date) {
        guard !hasKickedOff else { return }
        let start = MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .periodStarted(.firstHalf))
        let kickoff = MatchEvent(matchID: matchID, occurredAt: date.addingTimeInterval(0.001), deviceID: deviceID, payload: .note("kickoff:\(kickoffSide.rawValue)"))
        Task {
            do {
                events = try await store.merge([start, kickoff])
                syncCoordinator.eventsDidChange()
                await workout.start(at: date)
                tracker.start(matchID: matchID, deviceID: deviceID)
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = "Maç başlatılamadı"
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    var kickoffSide: MatchSide? {
        MatchEngine.activeEvents(events).compactMap { event -> MatchSide? in
            guard case .note(let value) = event.payload, value.hasPrefix("kickoff:") else { return nil }
            return MatchSide(rawValue: String(value.dropFirst("kickoff:".count)))
        }.first
    }

    func addGoal(side: MatchSide, scorer: PersonReference?, goalType: GoalType?, at date: Date) {
        append(.goal(side: side, scorer: scorer, goalType: goalType), at: date)
    }

    func addShootoutGoal(side: MatchSide, at date: Date) {
        append(.shootoutGoal(side: side), at: date)
    }

    func yellowCardCount(side: MatchSide, person: PersonReference) -> Int {
        cardCount(.yellow, side: side, person: person)
    }

    /// The card shown beside a player in the pick lists: red once sent off (a red, or two
    /// yellows), yellow when booked. Same rule on every watch and the phone.
    func cardMark(side: MatchSide, person: PersonReference) -> CardKind? {
        let yellows = cardCount(.yellow, side: side, person: person)
        if yellows >= 2 || cardCount(.red, side: side, person: person) > 0 { return .red }
        return yellows == 1 ? .yellow : nil
    }

    private func cardCount(_ kind: CardKind, side: MatchSide, person: PersonReference) -> Int {
        MatchEngine.activeEvents(events).filter { event in
            guard case .card(let eventKind, let eventSide, let eventPerson, _) = event.payload, eventKind == kind else { return false }
            guard eventSide == side, eventPerson.role == person.role else { return false }
            if let number = person.number { return eventPerson.number == number }
            return eventPerson.name == person.name
        }.count
    }

    func eventClock(_ event: MatchEvent) -> MatchClockState {
        MatchEngine.clock(
            from: events.filter { $0.occurredAt <= event.occurredAt },
            format: format,
            now: event.occurredAt,
            halfMinutes: halfMinutes
        )
    }

    func addCard(_ card: CardKind, side: MatchSide, person: PersonReference, reason: String? = nil, at date: Date) {
        append(.card(card, side: side, person: person, reason: reason), at: date)
    }

    func addSecondYellow(side: MatchSide, person: PersonReference, reason: String?, at date: Date) {
        let yellow = MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .card(.yellow, side: side, person: person, reason: reason))
        let red = MatchEvent(matchID: matchID, occurredAt: date.addingTimeInterval(0.001), deviceID: deviceID, payload: .card(.red, side: side, person: person, reason: "İkinci sarı kart"))
        Task {
            do {
                events = try await store.merge([yellow, red])
                syncCoordinator.eventsDidChange()
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = "Kart kaydedilemedi"
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    func addSubstitution(side: MatchSide, playerOut: Int, playerIn: Int, at date: Date) {
        append(
            .substitution(
                side: side,
                playerOut: PersonReference(number: playerOut, role: .player),
                playerIn: PersonReference(number: playerIn, role: .player)
            ),
            at: date
        )
    }

    func addSubstitution(
        side: MatchSide,
        playerOut: WatchRosterPlayer,
        playerIn: WatchRosterPlayer,
        at date: Date
    ) {
        append(
            .substitution(
                side: side,
                playerOut: PersonReference(number: playerOut.number, name: playerOut.name, role: .player),
                playerIn: PersonReference(number: playerIn.number, name: playerIn.name, role: .player)
            ),
            at: date
        )
    }

    func addSubstitution(
        side: MatchSide,
        playerOut: PersonReference,
        playerIn: PersonReference,
        at date: Date
    ) {
        append(.substitution(side: side, playerOut: playerOut, playerIn: playerIn), at: date)
    }

    func advancePeriod(at date: Date) {
        let state = clock(at: date)
        let payload: MatchEventPayload
        switch state.period {
        case .firstHalf: payload = .periodEnded(.firstHalf); workout.pause()
        case .halfTime: payload = .periodStarted(.secondHalf); workout.resume()
        case .secondHalf:
            payload = .periodEnded(.secondHalf)
            if format == .regulation { Task { await workout.finish(at: date) } } else { workout.pause() }
        case .extraTimeFirst: payload = .periodEnded(.extraTimeFirst); workout.pause()
        case .extraTimeBreak: payload = .periodStarted(.extraTimeSecond); workout.resume()
        case .extraTimeSecond:
            payload = .periodEnded(.extraTimeSecond)
            if format == .penalties { workout.pause() } else { Task { await workout.finish(at: date) } }
        case .penalties: payload = .periodEnded(.penalties); Task { await workout.finish(at: date) }
        }
        append(payload, at: date)
        // Each period's track goes to the phone as soon as the period ends.
        if case .periodEnded = payload { tracker.closeChunk() }
    }

    func periodActionLabel(at date: Date) -> String {
        let state = clock(at: date)
        return switch state.period {
        case .firstHalf: "İlk yarıyı bitir"
        case .halfTime: "İkinci yarıyı başlat"
        case .secondHalf: format == .regulation ? "Maçı bitir" : "Normal süreyi bitir"
        case .extraTimeFirst: "Uzatma ilk devreyi bitir"
        case .extraTimeBreak: "Uzatma ikinci devreyi başlat"
        case .extraTimeSecond: format == .penalties ? "Penaltılara geç" : "Maçı bitir"
        case .penalties: "Maçı bitir"
        }
    }

    func undoLast(at date: Date) {
        guard let target = MatchEngine.activeEvents(events).last(where: { event in
            switch event.payload { case .goal, .shootoutGoal, .card, .substitution: true; default: false }
        }) else { return }
        append(.eventRetracted(targetID: target.id), at: date)
    }

    var canReopenPeriod: Bool {
        MatchEngine.activeEvents(events).contains { event in
            if case .periodEnded = event.payload { return true }
            return false
        }
    }

    func resumeMatch(at date: Date = Date()) {
        guard let lastEnd = MatchEngine.activeEvents(events).last(where: { event in
            if case .periodEnded = event.payload { return true }
            return false
        }) else { return }
        append(.eventRetracted(targetID: lastEnd.id), at: date)
        // Both resume a paused recording; after the final whistle they start a new one.
        Task { await workout.start(at: date) }
        tracker.start(matchID: matchID, deviceID: deviceID)
    }

    func finishMatch(at date: Date = Date()) {
        let state = clock(at: date)
        guard !state.isFinished else { return }

        var newEvents = events
        if state.period == .firstHalf {
            newEvents.append(MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .periodEnded(.firstHalf)))
            newEvents.append(MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .periodStarted(.secondHalf)))
        } else if state.period == .halfTime {
            newEvents.append(MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .periodStarted(.secondHalf)))
        }

        let finalPeriod: MatchPeriod = switch format {
        case .regulation: .secondHalf
        case .extraTime: .extraTimeSecond
        case .penalties: .penalties
        }
        newEvents.append(MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: .periodEnded(finalPeriod)))

        Task {
            do {
                events = try await store.replace(with: newEvents)
                finalSyncPresented = false
                finalSyncCompleted = false
                syncCoordinator.eventsDidChange(force: true)
                tracker.stop()
                await workout.finish(at: date)
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = "Maç sonlandırılamadı"
            }
        }
    }

    func resendFinalData() {
        for data in tracker.pendingBatches() { syncCoordinator.sendRawBatch(data) }
        finalSyncPresented = true
        finalSyncCompleted = false
        syncCoordinator.eventsDidChange(force: true)
    }

    func dismissFinalSync() {
        finalSyncPresented = false
    }

    func selectMatch(_ package: WatchMatchPackage) {
        guard package.match.id != matchPackage?.match.id, canSelectAnotherMatch,
              let incomingMatchID = UUID(uuidString: package.match.id) else { return }
        matchPackage = package
        matchID = incomingMatchID
        format = package.match.format
        store = EventStore(fileURL: Self.eventStoreURL(base: Self.applicationSupportURL, matchID: incomingMatchID))
        alertedBoundaries.removeAll()
        finalSyncPresented = false
        finalSyncCompleted = false
        persistActiveMatch(package)
        Task { await restore() }
    }

    /// A match without a phone package. It is kept as a local package so its names, kits
    /// and half length survive a restart.
    func startQuickMatch(home: String, away: String, homeColor: String, awayColor: String, halfMinutes: Int) {
        guard canSelectAnotherMatch else { return }
        let package = WatchMatchPackage(
            match: WatchMatch(
                id: UUID().uuidString,
                homeTeamName: home,
                awayTeamName: away,
                format: .regulation,
                scheduledAt: ISO8601DateFormatter().string(from: Date()),
                homeColor: homeColor,
                awayColor: awayColor,
                halfMinutes: halfMinutes,
                maxSubstitutionWindows: 3
            ),
            roster: [],
            staff: [],
            origin: "watch"
        )
        assignedMatches.append(package)
        sortAssignedMatches()
        persistAssignedMatches()
        selectMatch(package)
    }

    func restartMatch() {
        tracker.stop()
        alertedBoundaries.removeAll()
        addedTimes[matchID.uuidString] = nil
        Self.saveAddedTimes(addedTimes)
        finalSyncPresented = false
        finalSyncCompleted = false
        Task {
            do {
                events = try await store.replace(with: [])
                syncCoordinator.eventsDidChange()
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = "Maç sıfırlanamadı"
            }
        }
    }

    private func append(_ payload: MatchEventPayload, at date: Date) {
        let event = MatchEvent(matchID: matchID, occurredAt: date, deviceID: deviceID, payload: payload)
        Task {
            do {
                events = try await store.append(event)
                syncCoordinator.eventsDidChange()
                WKInterfaceDevice.current().play(.success)
            } catch {
                errorMessage = "Kayıt yapılamadı"
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    private func restore() async {
        do {
            events = try await store.load()
            syncCoordinator.eventsDidChange()
            // Reopened mid-match: keep recording where it stopped.
            if hasKickedOff && !clock(at: Date()).isFinished { tracker.start(matchID: matchID, deviceID: deviceID) }
        }
        catch { errorMessage = "Maç kaydı açılamadı" }
    }

    private func mergeIncoming(_ incoming: [MatchEvent]) {
        Task {
            do {
                events = try await store.merge(incoming)
                syncCoordinator.eventsDidChange()
            } catch {
                errorMessage = "Eşitleme kaydı açılamadı"
            }
        }
    }

    private func acceptMatchPackage(_ package: WatchMatchPackage) {
        if let index = assignedMatches.firstIndex(where: { $0.match.id == package.match.id }) {
            assignedMatches[index] = package
        } else {
            assignedMatches.append(package)
        }
        sortAssignedMatches()
        persistAssignedMatches()

        if matchPackage?.match.id == package.match.id {
            matchPackage = package
            format = package.match.format
            persistActiveMatch(package)
        } else if matchPackage == nil || (!hasKickedOff && assignedMatches.count == 1) {
            selectMatch(package)
        }
        WKInterfaceDevice.current().play(.success)
    }

    private func restoreMatchPackage() {
        if let data = UserDefaults.standard.data(forKey: "refapp.watch.assigned-match-packages"),
           let packages = try? JSONDecoder().decode([WatchMatchPackage].self, from: data) {
            assignedMatches = packages
        }
        guard let data = UserDefaults.standard.data(forKey: "refapp.watch.active-match-package"),
              let package = try? JSONDecoder().decode(WatchMatchPackage.self, from: data) else { return }
        matchPackage = package
        format = package.match.format
        if !assignedMatches.contains(where: { $0.match.id == package.match.id }) {
            assignedMatches.append(package)
        }
    }

    /// Matches still to play come first, nearest kick-off at the top; played
    /// matches fall to the bottom in the same order.
    private func sortAssignedMatches() {
        assignedMatches.sort { lhs, rhs in
            let lhsFinished = matchStatuses[lhs.match.id]?.isFinished ?? false
            let rhsFinished = matchStatuses[rhs.match.id]?.isFinished ?? false
            if lhsFinished != rhsFinished { return !lhsFinished }
            return lhs.match.scheduledAt < rhs.match.scheduledAt
        }
    }

    /// Reads each assigned match's own event file so the list can show its state.
    func refreshAssignedStatuses() async {
        let acknowledged = syncCoordinator.acknowledgedEventIDsSnapshot()
        let now = Date()
        var next: [String: AssignedMatchStatus] = [:]

        for package in assignedMatches {
            guard let id = UUID(uuidString: package.match.id) else { continue }
            let matchEvents: [MatchEvent]
            if id == matchID {
                matchEvents = events
            } else {
                let otherStore = EventStore(fileURL: Self.eventStoreURL(base: Self.applicationSupportURL, matchID: id))
                matchEvents = (try? await otherStore.load()) ?? []
            }
            let finished = MatchEngine.clock(from: matchEvents, format: package.match.format, now: now, halfMinutes: package.match.playedHalfMinutes).isFinished
            let pending = SyncEngine.pendingEvents(
                from: matchEvents.filter { $0.deviceID == deviceID },
                acknowledgedEventIDs: acknowledged
            ).count
            next[package.match.id] = AssignedMatchStatus(isFinished: finished, pendingCount: pending)
        }

        matchStatuses = next
        sortAssignedMatches()
    }

    /// Deleting a match with unsent events would strand them: the phone never
    /// receives what the watch recorded. Only settled matches may be removed.
    func canDeleteMatch(_ package: WatchMatchPackage) -> Bool {
        guard let status = matchStatuses[package.match.id] else { return false }
        guard status.isSynced else { return false }
        if package.match.id == matchPackage?.match.id {
            return !hasKickedOff || status.isFinished
        }
        return true
    }

    func deleteMatch(_ package: WatchMatchPackage) {
        guard canDeleteMatch(package), let id = UUID(uuidString: package.match.id) else { return }

        assignedMatches.removeAll { $0.match.id == package.match.id }
        matchStatuses.removeValue(forKey: package.match.id)
        persistAssignedMatches()
        try? FileManager.default.removeItem(at: Self.eventStoreURL(base: Self.applicationSupportURL, matchID: id))

        if matchPackage?.match.id == package.match.id {
            matchPackage = nil
            events = []
            alertedBoundaries.removeAll()
            finalSyncPresented = false
            finalSyncCompleted = false
            UserDefaults.standard.removeObject(forKey: "refapp.watch.active-match-package")
        }

        WKInterfaceDevice.current().play(.click)
    }

    private func persistActiveMatch(_ package: WatchMatchPackage) {
        UserDefaults.standard.set(matchID.uuidString, forKey: "refapp.watch.active-match-id")
        if let data = try? JSONEncoder().encode(package) {
            UserDefaults.standard.set(data, forKey: "refapp.watch.active-match-package")
        }
    }

    private func persistAssignedMatches() {
        if let data = try? JSONEncoder().encode(assignedMatches) {
            UserDefaults.standard.set(data, forKey: "refapp.watch.assigned-match-packages")
        }
    }

    private static var applicationSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    }

    private static func eventStoreURL(base: URL, matchID: UUID) -> URL {
        base.appendingPathComponent("match-\(matchID.uuidString.lowercased())-events.json")
    }

    private func demoPlayers(for side: MatchSide) -> [WatchRosterPlayer] {
        let names = side == .home
            ? ["Kaleci", "Sağ Bek", "Stoper", "Stoper", "Sol Bek", "Orta Saha", "Orta Saha", "Sağ Kanat", "Forvet", "Oyun Kurucu", "Sol Kanat"]
            : ["Kaleci", "Sağ Bek", "Stoper", "Stoper", "Sol Bek", "Orta Saha", "Orta Saha", "Sağ Kanat", "Forvet", "Oyun Kurucu", "Sol Kanat"]
        return names.enumerated().map { index, name in
            WatchRosterPlayer(
                id: "demo-\(side.rawValue)-\(index + 1)",
                side: side,
                name: "\(name) \(index + 1)",
                number: index + 1,
                isStarter: true
            )
        }
    }

    private static func persistentDeviceID() -> String {
        persistentUUID(forKey: "refapp.watch.device-id").uuidString
    }

    private static func persistentUUID(forKey key: String) -> UUID {
        if let raw = UserDefaults.standard.string(forKey: key), let existing = UUID(uuidString: raw) {
            return existing
        }
        let value = UUID()
        UserDefaults.standard.set(value.uuidString, forKey: key)
        return value
    }
}
