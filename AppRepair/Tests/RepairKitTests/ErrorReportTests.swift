import Foundation
import Testing
@testable import RepairKit

struct ErrorReportTests {
    @Test func emptyList() {
        #expect(ErrorReport.format([]).isEmpty)
    }

    @Test func singleError() {
        let text = ErrorReport.format([.init(name: "Foo", path: "/Applications/Foo.app", message: "Échec")])
        #expect(text.contains("Erreurs : 1"))
        #expect(text.contains("Élément : Foo\nChemin : /Applications/Foo.app\nMessage : Échec"))
        #expect(!text.contains("Détail complet"))
    }

    @Test func severalErrorsWithDetail() {
        let text = ErrorReport.format([
            .init(name: "A", path: "/a", message: "m1", detail: "stderr A"),
            .init(name: "B", path: "/b", message: "m2"),
        ])
        #expect(text.contains("Erreurs : 2"))
        #expect(text.contains("Détail complet :\nstderr A"))
        #expect(text.components(separatedBy: ErrorReport.separator).count == 3)
        #expect(text.contains("Élément : B"))
    }
}
