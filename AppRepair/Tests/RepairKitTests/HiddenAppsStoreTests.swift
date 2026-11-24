import Foundation
import Testing
@testable import RepairKit

struct HiddenAppsStoreTests {
    private func makeDefaults() -> (UserDefaults, String) {
        let name = "apprepair-tests-\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }

    private func diag(_ path: String, bundleID: String? = nil, name: String = "Foo") -> Diagnosis {
        Diagnosis(url: URL(fileURLWithPath: path), displayName: name, kind: .appBundle,
                  isQuarantined: false, signature: .valid, bundleID: bundleID)
    }

    @Test func hideAndUnhide() {
        let (d, suite) = makeDefaults(); defer { d.removePersistentDomain(forName: suite) }
        let store = HiddenAppsStore(defaults: d)
        let a = diag("/Applications/Foo.app", bundleID: "com.x.foo")
        let b = diag("/Applications/Bar.app", name: "Bar")
        store.hide(a); store.hide(b); store.hide(a)
        #expect(store.entries.count == 2)
        #expect(store.isHidden(url: a.url, bundleID: a.bundleID))
        store.unhide("com.x.foo")
        #expect(!store.isHidden(url: a.url, bundleID: a.bundleID))
        #expect(store.isHidden(url: b.url, bundleID: nil))
        store.unhideAll()
        #expect(store.entries.isEmpty)
    }

    @Test func persistence() {
        let (d, suite) = makeDefaults(); defer { d.removePersistentDomain(forName: suite) }
        HiddenAppsStore(defaults: d).hide(diag("/Applications/Foo.app", bundleID: "com.x.foo"))
        let reloaded = HiddenAppsStore(defaults: d)
        #expect(reloaded.entries.map(\.displayName) == ["Foo"])
        #expect(reloaded.entries.first?.bundleID == "com.x.foo")
    }

    @Test func bundleIDSurvivesMove() {
        let (d, suite) = makeDefaults(); defer { d.removePersistentDomain(forName: suite) }
        let store = HiddenAppsStore(defaults: d)
        store.hide(diag("/Applications/Foo.app", bundleID: "com.x.foo"))
        #expect(store.isHidden(url: URL(fileURLWithPath: "/Users/me/Desktop/Foo.app"), bundleID: "com.x.foo"))
        #expect(!store.isHidden(url: URL(fileURLWithPath: "/Applications/Foo.app"), bundleID: "com.x.other"))
    }

    @Test func pathFallback() {
        let (d, suite) = makeDefaults(); defer { d.removePersistentDomain(forName: suite) }
        let store = HiddenAppsStore(defaults: d)
        store.hide(diag("/Applications/Foo.app"))
        #expect(store.isHidden(url: URL(fileURLWithPath: "/Applications/./Foo.app"), bundleID: nil))
        #expect(!store.isHidden(url: URL(fileURLWithPath: "/Applications/Baz.app"), bundleID: nil))
    }
}
