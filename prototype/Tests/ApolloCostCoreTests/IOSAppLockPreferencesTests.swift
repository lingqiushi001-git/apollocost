import Foundation
import Testing
@testable import ApolloCostCore

@Suite("iOS 本机应用锁偏好")
struct IOSAppLockPreferencesTests {
    private typealias Snapshot = LedgerLocalPreferenceSnapshot

    @Test("旧快照缺少应用锁字段时保持未设置")
    func legacyPreferences() throws {
        let data = try Snapshot().encoded()
        #expect(!String(decoding: data, as: UTF8.self).contains("appLock"))
        let values = try Snapshot.decode(data).recordPreferences
        #expect(values.appLockEnabled == nil)
        #expect(values.appLockDelaySeconds == nil)
    }

    @Test("开关与四档延时均可往返", arguments: [false, true], [0, 60, 300, 900])
    func roundTrip(enabled: Bool, delay: Int) throws {
        #expect(Snapshot.appLockDelayOptions == [0, 60, 300, 900])
        var values = Snapshot.RecordValues()
        values.appLockEnabled = enabled
        values.appLockDelaySeconds = delay
        let data = try Snapshot(recordPreferences: values).encoded()
        #expect(try Snapshot.decode(data).recordPreferences == values)
    }

    @Test("拒绝非法应用锁延时", arguments: [-1, 30, 3600])
    func invalidDelay(_ delay: Int) {
        var values = Snapshot.RecordValues()
        values.appLockDelaySeconds = delay
        #expect(throws: Snapshot.SnapshotError(code: .invalidRecordPreferences, detail: "appLockDelaySeconds")) {
            try Snapshot(recordPreferences: values).validate()
        }
    }
}
