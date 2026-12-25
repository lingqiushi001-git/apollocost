import Foundation
import Testing
@testable import ApolloCostCore

@Suite("iOS 个人资料本地偏好")
struct IOSProfilePreferencesTests {
    private static let minimalPNG = Data([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
        0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
        0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
        0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82
    ])

    private func makeSnapshot(_ configure: (inout LedgerLocalPreferenceSnapshot.RecordValues) -> Void) -> LedgerLocalPreferenceSnapshot {
        var values = LedgerLocalPreferenceSnapshot.RecordValues()
        configure(&values)
        return LedgerLocalPreferenceSnapshot(recordPreferences: values)
    }

    @Test("合法昵称、预设图标与 PNG 头像可编解码并通过校验")
    func validProfileRoundTrip() throws {
        let snapshot = makeSnapshot {
            $0.profileDisplayName = "清瓷账友"
            $0.profileAvatarSymbol = "leaf.fill"
            $0.profileAvatarImageData = Self.minimalPNG
        }
        let data = try snapshot.encoded()
        let decoded = try LedgerLocalPreferenceSnapshot.decode(data)
        #expect(decoded.recordPreferences.profileDisplayName == "清瓷账友")
        #expect(decoded.recordPreferences.profileAvatarSymbol == "leaf.fill")
        #expect(decoded.recordPreferences.profileAvatarImageData == Self.minimalPNG)
    }

    @Test("超长昵称与含换行或控制字符的昵称被拒绝")
    func rejectsInvalidDisplayNames() {
        let tooLong = makeSnapshot {
            $0.profileDisplayName = String(repeating: "记", count: LedgerLocalPreferenceSnapshot.maximumProfileDisplayNameLength + 1)
        }
        #expect(throws: Error.self) {
            try tooLong.validate()
        }

        let withNewline = makeSnapshot {
            $0.profileDisplayName = "测试\n昵称"
        }
        #expect(throws: Error.self) {
            try withNewline.validate()
        }

        let withControl = makeSnapshot {
            $0.profileDisplayName = "测试\u{0007}昵称"
        }
        #expect(throws: Error.self) {
            try withControl.validate()
        }
    }

    @Test("非法预设图标名被拒绝")
    func rejectsInvalidAvatarSymbol() {
        let snapshot = makeSnapshot {
            $0.profileAvatarSymbol = "not.a.valid.symbol"
        }
        #expect(throws: Error.self) {
            try snapshot.validate()
        }
    }

    @Test("非 PNG 与超限头像数据被拒绝")
    func rejectsInvalidAvatarImageData() {
        let notPNG = makeSnapshot {
            $0.profileAvatarImageData = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        }
        #expect(throws: Error.self) {
            try notPNG.validate()
        }

        let empty = makeSnapshot {
            $0.profileAvatarImageData = Data()
        }
        #expect(throws: Error.self) {
            try empty.validate()
        }

        let oversized = makeSnapshot {
            $0.profileAvatarImageData = Self.minimalPNG + Data(repeating: 0, count: LedgerLocalPreferenceSnapshot.maximumProfileAvatarBytes)
        }
        #expect(throws: Error.self) {
            try oversized.validate()
        }
    }
}
