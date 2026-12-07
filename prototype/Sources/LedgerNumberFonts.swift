import Foundation
import SwiftUI

/// Literal source font-menu metadata. Sizes and offsets are UIKit values; they
/// are not direct measurements of the native app's rendered pixels.
public struct LedgerNumberFontSpec: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let size: CGFloat
    public let offset: CGFloat
    public let currencySize: CGFloat
    public let currencyOffset: CGFloat

    public static let all: [LedgerNumberFontSpec] = [
        .init(id: "ICDIN-Bold", name: "DIN", size: 38, offset: 0, currencySize: 38, currencyOffset: 0),
        .init(id: "Menlo-Bold", name: "Menlo", size: 27, offset: -1, currencySize: 27, currencyOffset: -3),
        .init(id: "Verdana-Bold", name: "Verdana", size: 27, offset: -6, currencySize: 27, currencyOffset: -2),
        .init(id: "TrebuchetMS-Bold", name: "TrebuchetMS", size: 30, offset: -6, currencySize: 30, currencyOffset: -1.5),
        .init(id: "ArialRoundedMTBold", name: "ArialRoundedMT", size: 30, offset: -6, currencySize: 30, currencyOffset: -1),
        .init(id: "AppleSDGothicNeo-Bold", name: "AppleSDGothicNeo", size: 32, offset: -5, currencySize: 30, currencyOffset: 0.5),
        .init(id: "Chalkduster", name: "Chalkduster", size: 30, offset: -10, currencySize: 30, currencyOffset: -0.5),
        .init(id: "ChalkboardSE-Bold", name: "ChalkboardSE", size: 30, offset: -10, currencySize: 30, currencyOffset: 1)
    ]

    public static func resolved(_ id: String?) -> LedgerNumberFontSpec {
        all.first { $0.id == id } ?? all[0]
    }
}

/// Pure display policy. The host persists a strict eight-ID whitelist; defensive
/// fallback here must not be mistaken for permission to save an invalid ID.
public struct LedgerNumberFontOptions: Equatable, Sendable {
    public let selectedID: String
    public var spec: LedgerNumberFontSpec { LedgerNumberFontSpec.resolved(selectedID) }

    public init(selectedID: String? = nil) {
        self.selectedID = LedgerNumberFontSpec.resolved(selectedID).id
    }

    /// Preserve each existing native DIN calibration. Scaling other faces by the
    /// source table is a local layout adaptation, not proof of source pixel parity.
    public func titleFont(dinSize: CGFloat) -> Font {
        .custom(selectedID, size: spec.size / 38 * dinSize)
    }

    public func titleOffset(dinSize: CGFloat) -> CGFloat {
        spec.offset * dinSize / 38
    }

    public func currencyFont(dinSize: CGFloat) -> Font {
        .custom(selectedID, size: spec.currencySize / 38 * dinSize)
    }

    public func currencyOffset(dinSize: CGFloat) -> CGFloat {
        spec.currencyOffset * dinSize / 38
    }

    /// The separate numberTitleFontWithSize: Mac branch. It deliberately does not
    /// consume the selected menu face and must not replace every title/cell role.
    public static func macTitleFont(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .rounded).monospacedDigit()
    }
}

private struct LedgerNumberFontsEnvironmentKey: EnvironmentKey {
    static let defaultValue = LedgerNumberFontOptions()
}

extension EnvironmentValues {
    public var ledgerNumberFonts: LedgerNumberFontOptions {
        get { self[LedgerNumberFontsEnvironmentKey.self] }
        set { self[LedgerNumberFontsEnvironmentKey.self] = newValue }
    }
}
