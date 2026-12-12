import SwiftUI

/// Aufbereitung eines Prüfberichts: Zählung und Gruppen in fester Reihenfolge.
struct ReportSummary: Equatable {
    var passed = 0, failed = 0, warnings = 0, notChecked = 0

    init(_ report: PlanReport) {
        for r in report.results {
            switch r.status {
            case .pass: passed += 1
            case .fail: failed += 1
            case .warning: warnings += 1
            case .notChecked: notChecked += 1
            }
        }
    }

    /// Ein Satz in Alltagssprache; ein nicht bestandener Punkt wird nie verdeckt.
    var headline: String {
        if failed > 0 { return Self.failedText(failed) }
        if warnings > 0 { return "Passt, mit \(warnings) \(warnings == 1 ? "Hinweis" : "Hinweisen")" }
        return "Alles in Ordnung"
    }

    static func failedText(_ count: Int) -> String {
        count == 1 ? "1 Punkt passt nicht" : "\(count) Punkte passen nicht"
    }

    /// Räume (Programm-IDs), die in mindestens einem nicht bestandenen Ergebnis genannt werden.
    static func failedElementIDs(_ report: PlanReport) -> Set<String> {
        Set(report.results.filter { $0.status == .fail }.flatMap(\.elementIds))
    }

    /// Kurzer Hinweis über dem Plan; ein `FAIL` wird nie von einem Gesamtstatus verdeckt.
    static func bannerText(_ report: PlanReport) -> String {
        let failed = report.results.filter { $0.status == .fail }.count
        return failed > 0 ? failedText(failed) : "Geprüft: passt. (Nicht alles wird schon geprüft.)"
    }

    /// Ersetzt `'<raum-id>'` im Servertext durch „Name“, sofern die ID ein bekannter Raum ist.
    static func displayMessage(_ message: String, roomNames: [String: String]) -> String {
        guard message.contains("'"), let regex = try? NSRegularExpression(pattern: "'([^']+)'") else { return message }
        var result = message
        let ns = message as NSString
        for match in regex.matches(in: message, range: NSRange(location: 0, length: ns.length)).reversed() {
            let id = ns.substring(with: match.range(at: 1))
            guard let name = roomNames[id] else { continue }
            result = (result as NSString).replacingCharacters(in: match.range, with: "„\(name)“")
        }
        return result
    }

    /// Was auf einer gelungenen Ideen-Karte unter der Idee stehen soll: die Hinweise des Servers
    /// (etwa „Die Hausform wurde vereinfacht.“) ohne die Zählung des Rechners; `nil`, wenn nichts bleibt.
    static func successNote(_ message: String) -> String? {
        let count = /^(Nur \d+ von \d+ gewünschten Kandidaten|\d+ Kandidat(en)?) gefunden\.\s*/
        let note = message.trimmingCharacters(in: .whitespacesAndNewlines).replacing(count, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return note.isEmpty ? nil : note
    }

    /// Reihenfolge der Abschnitte: Nicht bestanden, Warnungen, Nicht geprüft, Bestanden.
    static let order: [PlanCheckStatus] = [.fail, .warning, .notChecked, .pass]

    static func title(_ status: PlanCheckStatus) -> String {
        switch status {
        case .fail: "Passt nicht"
        case .warning: "Hinweise"
        case .notChecked: "Nicht geprüft"
        case .pass: "In Ordnung"
        }
    }

    static func grouped(_ report: PlanReport) -> [(status: PlanCheckStatus, results: [PlanCheckResult])] {
        order.compactMap { status in
            let items = readable(report.results.filter { $0.status == status })
            return items.isEmpty ? nil : (status, items)
        }
    }

    /// Was die App noch nicht selbst prüft, in Alltagssprache; `nil` für unbekannte Regeln.
    static func uncheckedTopic(ruleId: String) -> String? {
        switch ruleId {
        case "access.doors": "ob jeder Raum über eine Tür erreichbar ist"
        case "openings": "Größe und Lage von Türen und Fenstern"
        case "plot.buildable_area": "die Lage des Hauses auf dem Grundstück (das prüft der Schritt „Wo steht das Haus?“)"
        case "walls": "Wandstärken und Statik"
        default: nil
        }
    }

    /// Fasst die Platzhalter des Servers („Noch nicht implementiert.“) zu einer verständlichen Zeile zusammen
    /// und lässt Hinweise weg, die niemandem etwas sagen („Nur ein Geschoss geplant.“).
    static func readable(_ results: [PlanCheckResult]) -> [PlanCheckResult] {
        var kept: [PlanCheckResult] = []
        var topics: [String] = []
        for result in results {
            guard result.status == .notChecked else { kept.append(result); continue }
            if result.message == "Noch nicht implementiert." {
                if let topic = uncheckedTopic(ruleId: result.ruleId) { topics.append(topic) }
            } else if result.ruleId != "stairs.aligned" {
                kept.append(result)
            }
        }
        if !topics.isEmpty {
            kept.append(PlanCheckResult(ruleId: "unchecked.summary", status: .notChecked, elementIds: [],
                                        message: "Das prüft die App noch nicht selbst: " + topics.joined(separator: "; ") + ". Bitte mit dem Architekten klären."))
        }
        return kept
    }
}

struct ReportView: View {
    let report: PlanReport
    let roomNames: [String: String]
    var extraNotes: [String] = []

    @State private var showPassed = false

    private func symbol(_ status: PlanCheckStatus) -> (String, Color) {
        switch status {
        case .fail: ("xmark.octagon.fill", .red)
        case .warning: ("exclamationmark.triangle.fill", .orange)
        case .notChecked: ("circle.dashed", .secondary)
        case .pass: ("checkmark.circle.fill", .green)
        }
    }

    private func names(_ ids: [String]) -> String {
        ids.map { roomNames[$0] ?? $0 }.joined(separator: ", ")
    }

    var body: some View {
        List {
            Section {
                Text(ReportSummary(report).headline).font(.headline)
            }
            ForEach(ReportSummary.grouped(report), id: \.status) { group in
                if group.status == .pass {
                    Section {
                        DisclosureGroup("\(ReportSummary.title(.pass)) (\(group.results.count))", isExpanded: $showPassed) {
                            ForEach(group.results.indices, id: \.self) { row(group.results[$0]) }
                        }
                    }
                } else {
                    Section(ReportSummary.title(group.status)) {
                        ForEach(group.results.indices, id: \.self) { row(group.results[$0]) }
                    }
                }
            }
            if !extraNotes.isEmpty {
                Section("Außerdem") {
                    ForEach(extraNotes, id: \.self) { Text($0).font(.subheadline) }
                }
            }
        }
        .navigationTitle("Prüfung")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ result: PlanCheckResult) -> some View {
        let (name, color) = symbol(result.status)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: name).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(ReportSummary.displayMessage(result.message, roomNames: roomNames)).font(.subheadline)
                if !result.elementIds.isEmpty {
                    Text(names(result.elementIds)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
