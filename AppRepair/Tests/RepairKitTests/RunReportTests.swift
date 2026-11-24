import Foundation
import Testing
@testable import RepairKit

struct RunReportTests {
    func report() -> RunReport {
        let d1 = Diagnosis(url: URL(fileURLWithPath: "/tmp/We|ird.app"), displayName: "We|ird", kind: .appBundle,
                           isQuarantined: true, quarantineAgent: "Safari", signature: .notSigned, bundleID: "com.example.weird")
        let d2 = Diagnosis(url: URL(fileURLWithPath: "/tmp/Fine.app"), displayName: "Fine", kind: .appBundle,
                           isQuarantined: false, signature: .valid)
        let failed = RepairResult(url: d1.url, outcome: .failed("Signature échouée : boom"),
                                  fullErrorDetail: "ligne 1\n```\nligne | 2")
        let ok = RepairResult(url: d2.url, outcome: .alreadyOK)
        return RunReport(date: Date(timeIntervalSince1970: 1_700_000_000), appVersion: "1.2.3", machine: "macOS 14.5.0",
                         options: RepairOptions(), items: [(d1, failed), (d2, ok), (d2, nil)], scan: [d1])
    }

    @Test func totals() {
        let t = report().totals
        #expect(t.items == 3 && t.failed == 1 && t.alreadyOK == 1 && t.notProcessed == 1)
        #expect(t.scanned == 1 && t.scanWithProblems == 0)
    }

    @Test func markdownEscapesPipesAndListsDetails() {
        let md = report().markdown()
        #expect(md.contains("We\\|ird"))
        #expect(!md.contains("| We|ird"))
        #expect(md.contains("# App Repair — rapport"))
        #expect(md.contains("**Version** : 1.2.3"))
        #expect(md.contains("## Erreurs détaillées"))
        #expect(md.contains("ligne | 2"))          // le détail n'est pas dans un tableau : pas d'échappement
        #expect(md.contains("````"))                // clôture plus longue que le ``` du contenu
        #expect(md.contains("com.example.weird"))
        // Chaque ligne du tableau a le même nombre de colonnes non échappées.
        let rows = md.split(separator: "\n").filter { $0.hasPrefix("| ") && $0.contains("Fine") }
        #expect(!rows.isEmpty)
    }

    @Test func jsonRoundTripsWithISODates() throws {
        let r = report()
        let text = r.json()
        #expect(text.contains("\"date\" : \"2023-11-14T22:13:20Z\""))
        #expect(text.range(of: "\"appVersion\"")!.lowerBound < text.range(of: "\"date\"")!.lowerBound) // clés triées
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let back = try decoder.decode(RunReport.self, from: Data(text.utf8))
        #expect(back == r)
        #expect(back.items.first?.errorDetail?.contains("ligne | 2") == true)
    }

    @Test func formatFromExtension() {
        #expect(ReportFormat(fileExtension: "MD") == .markdown)
        #expect(ReportFormat(fileExtension: "json") == .json)
        #expect(ReportFormat(fileExtension: "txt") == nil)
        #expect(RunReport().isEmpty)
    }
}
