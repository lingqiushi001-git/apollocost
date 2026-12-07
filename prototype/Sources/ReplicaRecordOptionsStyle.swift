import Foundation

/// Source type210: 0 is simple, 1 is standard; the missing value is standard.
enum LedgerRecordOptionsStyle: Int, CaseIterable, Sendable {
    case simple = 0
    case standard = 1

    var title: String { self == .simple ? "简洁样式" : "标准样式" }
    static func resolved(_ value: Int?) -> Self { value.flatMap(Self.init(rawValue:)) ?? .standard }
    static func acceptsStoredValue(_ value: Int?) -> Bool { value == nil || value == 0 || value == 1 }

    static func marksAreSelected(excludesIncomeExpense: Bool, excludesBudget: Bool) -> Bool {
        excludesIncomeExpense || excludesBudget
    }

    /// The compact layout is source-fixed. Standard custom visibility/order is independent.
    static func compactLayout(isTransfer: Bool) -> (left: [String], right: [String]) {
        isTransfer
            ? (["手续费", "优惠"], ["图片", "标签", "账单标记"])
            : (["账户"], ["优惠", "图片", "标签", "账单标记", "报销"])
    }
}

#if canImport(SwiftUI)
import SwiftUI

/// Visual label only; the caller retains the existing action and feature guards.
struct ReplicaCompactRecordOptionLabel: View {
    let option: String
    let title: String
    var badge: String? = nil
    var selected = false
    var usesText = false
    @Environment(\.colorScheme) private var scheme
    private var background: Color { scheme == .dark ? Color(white: 0.11) : Color.primary.opacity(0.045) }
    private var ink: Color { Color.primary.opacity(0.6) }

    var body: some View {
        Group {
            if option == "报销" {
                HStack(spacing: 2.5) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 9.5)).foregroundStyle(selected ? Color.blue : Color.primary.opacity(0.75))
                    Text("报销").font(.system(size: 12, weight: .medium))
                }.padding(.horizontal, 4).frame(height: 24).background(background, in: Capsule())
            } else if usesText {
                Text(title).font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 8).frame(height: 24).background(background, in: Capsule())
            } else {
                Group {
                    if option == "优惠" {
                        Image(systemName: "percent").font(.system(size: 7.5, weight: .medium))
                            .frame(width: 11, height: 11).overlay(Circle().strokeBorder(ink, lineWidth: 0.9))
                    } else if option == "图片" {
                        ReplicaCompactPhotoGlyph().stroke(style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
                            .frame(width: 10, height: 8)
                    } else {
                        Image(systemName: "tag").font(.system(size: 11, weight: .regular))
                    }
                }.foregroundStyle(ink).frame(width: 24, height: 24).background(background, in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if let badge {
                            Text(badge).font(.system(size: 7, weight: .semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 2).frame(minWidth: 10, minHeight: 10)
                                .background(Color(white: 0.36), in: Capsule()).offset(x: 1, y: -1)
                        }
                    }
            }
        }.fixedSize()
    }
}

/// Compact source glyph: a rectangular lens outline without the standard camera's upper bump.
private struct ReplicaCompactPhotoGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: rect.insetBy(dx: 0.45, dy: 0.45), cornerSize: CGSize(width: 0.6, height: 0.6))
        let lens = min(rect.width, rect.height) * 0.46
        path.addEllipse(in: CGRect(x: rect.midX - lens / 2, y: rect.midY - lens / 2, width: lens, height: lens))
        path.move(to: CGPoint(x: rect.minX + 1.8, y: rect.minY + 1.9))
        path.addLine(to: CGPoint(x: rect.minX + 1.9, y: rect.minY + 1.9))
        return path
    }
}
#endif
