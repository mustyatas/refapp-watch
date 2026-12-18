import Foundation
import Testing
@testable import RefAppWatchCore

/// docs/watch-protocol/vectors/engine.json and wire.json, the files the phone, Wear OS,
/// Garmin and Huawei tests run too.
private func vectors(_ name: String) throws -> [String: Any] {
    let dir = ProcessInfo.processInfo.environment["VECTORS_DIR"]
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../../../docs/watch-protocol/vectors").path
    let data = try Data(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent(name))
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func decoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    return decoder
}

private func decodeEvents(_ raw: Any?) throws -> [MatchEvent] {
    try decoder().decode([MatchEvent].self, from: JSONSerialization.data(withJSONObject: raw ?? []))
}

private func number(_ value: Any?) -> Double { (value as! NSNumber).doubleValue }

private func score(_ value: Any?) -> MatchScore {
    let dict = value as! [String: Any]
    return MatchScore(home: Int(number(dict["home"])), away: Int(number(dict["away"])))
}

@Test func engineMatchesTheVectors() throws {
    let cases = try #require(try vectors("engine.json")["cases"] as? [[String: Any]])
    #expect(!cases.isEmpty)
    for item in cases {
        let name = item["name"] as! String
        let events = try decodeEvents(item["events"])
        let format = try #require(MatchFormat(rawValue: item["format"] as! String))
        let expect = item["expect"] as! [String: Any]

        if let ids = expect["activeIDs"] as? [String] {
            #expect(MatchEngine.activeEvents(events).map { $0.id.uuidString } == ids.map { $0.uppercased() }, "\(name)")
        }
        #expect(MatchEngine.score(from: events) == score(expect["score"]), "\(name)")
        if let shootout = expect["shootout"] {
            #expect(MatchEngine.shootoutScore(from: events) == score(shootout), "\(name)")
        }

        let clock = expect["clock"] as! [String: Any]
        let half = (item["halfMinutes"] as? NSNumber)?.intValue ?? MatchEngine.defaultHalfMinutes
        let state = MatchEngine.clock(from: events, format: format, now: Date(timeIntervalSince1970: number(item["nowMs"]) / 1000), halfMinutes: half)
        #expect(state.period.rawValue == clock["period"] as! String, "\(name)")
        #expect(state.isRunning == clock["isRunning"] as! Bool, "\(name)")
        #expect(state.isFinished == clock["isFinished"] as! Bool, "\(name)")
        #expect(abs(state.elapsedInPeriod - number(clock["elapsedInPeriodS"])) < 1e-3, "\(name)")
        #expect(abs(state.displayTime - number(clock["displayTimeS"])) < 1e-3, "\(name)")
        #expect(abs(state.stoppage - number(clock["stoppageS"])) < 1e-3, "\(name)")
    }
}

@Test func batchesMatchTheWireVectors() throws {
    let wire = try vectors("wire.json")
    for item in try #require(wire["cases"] as? [[String: Any]]) {
        let name = item["name"] as! String
        // The watch only ever reads events it wrote (section 3), so the vectors' forward-compatible
        // payloads (an unknown key, an unknown goal type) are skipped here; the phone keeps them.
        var droppedGoal = false
        let batches = try (item["batches"] as! [[String: Any]]).map { batch in
            var known = batch
            known["events"] = try (batch["events"] as! [[String: Any]]).filter { event in
                if (try? decoder().decode(MatchEvent.self, from: JSONSerialization.data(withJSONObject: event))) != nil { return true }
                let payload = event["payload"] as! [String: Any]
                let goalType = (payload["goal"] as? [String: Any])?["goalType"] as? String
                let knownKeys = ["periodStarted", "periodEnded", "clockPaused", "clockResumed", "goal", "card", "substitution", "shootoutGoal", "note", "eventRetracted"]
                #expect(!payload.keys.contains(where: knownKeys.contains) || (goalType != nil && GoalType(rawValue: goalType!) == nil), "\(name): \(payload)")
                if goalType != nil { droppedGoal = true }
                return false
            }
            return try decoder().decode(EventBatch.self, from: JSONSerialization.data(withJSONObject: known))
        }
        #expect(batches.allSatisfy { $0.matchID.uuidString == (item["matchID"] as! String).uppercased() }, "\(name)")
        let events = batches.flatMap(\.events)
        let format = try #require(MatchFormat(rawValue: item["format"] as! String))
        let expect = item["expect"] as! [String: Any]
        if !droppedGoal { #expect(MatchEngine.score(from: events) == score(expect["score"]), "\(name)") }

        // Finished: the format's last period has an active end, as the phone reads it.
        let last: MatchPeriod = switch format {
        case .regulation: .secondHalf
        case .extraTime: .extraTimeSecond
        case .penalties: .penalties
        }
        let finished = MatchEngine.activeEvents(events).contains { event in
            if case .periodEnded(let period) = event.payload { return period == last }
            return false
        }
        #expect(finished == expect["finished"] as! Bool, "\(name)")
    }
    for json in try #require(wire["invalidBatches"] as? [String]) {
        #expect((try? decoder().decode(EventBatch.self, from: Data(json.utf8))) == nil, "\(json)")
    }
}
