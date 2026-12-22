import ApolloCostCore
import SwiftUI
import UIKit

/// Older catalogs carry Mac asset names. Preserve their stored identity and map to native symbols for display.
func ledgerCategorySymbol(_ category: LedgerCategory?) -> String {
    guard let category else { return "tag.fill" }
    if UIImage(systemName: category.symbolName) != nil { return category.symbolName }
    let mappings = [
        ("餐饮食品早午晚饭", "fork.knife"), ("交通出行地铁打车", "tram.fill"),
        ("购物服饰穿搭", "bag.fill"), ("工资薪酬奖金", "banknote.fill"),
        ("旅游旅行差旅", "airplane"), ("医疗健康", "cross.case.fill"),
        ("日用家居住房", "house.fill"), ("娱乐休闲", "gamecontroller.fill"),
        ("零食饮品咖啡", "cup.and.saucer.fill"), ("通讯电话", "phone.fill"),
        ("运动健身", "figure.run"), ("教育学习", "book.fill")
    ]
    return mappings.first { $0.0.contains(category.name) }?.1 ?? (category.kind == .income ? "tray.and.arrow.down.fill" : "tag.fill")
}

struct LedgerCategoryGlyph: View {
    let category: LedgerCategory?
    var fallback = "tag.fill"
    var body: some View {
        if let category,
           !category.symbolName.contains("/"),
           let image = UIImage(named: "ReferenceIcons/" + category.symbolName) {
            Image(uiImage: image).renderingMode(.template).resizable().scaledToFit().frame(width: 22, height: 22)
        } else {
            Image(systemName: category.map { ledgerCategorySymbol($0) } ?? fallback)
        }
    }
}

private func ledgerSwatchRGB(_ hex: String) -> UInt32 {
    UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x648D87
}

func ledgerSwatch(_ hex: String) -> Color {
    let raw = ledgerSwatchRGB(hex)
    return Color(red: Double(raw >> 16 & 255) / 255, green: Double(raw >> 8 & 255) / 255, blue: Double(raw & 255) / 255)
}

func ledgerCategoryTint(_ hex: String, dark: Bool) -> Color {
    guard dark else { return ledgerSwatch(hex) }
    let raw = ledgerSwatchRGB(hex)
    func lifted(_ value: UInt32) -> Double {
        let channel = Double(value & 255) / 255
        return channel + (1 - channel) * 0.35
    }
    return Color(red: lifted(raw >> 16), green: lifted(raw >> 8), blue: lifted(raw))
}

struct CategoryManagerSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerTheme) private var theme
    @State private var kind: EntryKind
    @State private var parentID: UUID?
    @State private var name = ""
    @State private var symbol = "tag.fill"
    @State private var colorHex = "#158073"
    @State private var message: String?
    private let onSave: ((LedgerCategory) -> Void)?
    private let symbols = ["tag.fill", "fork.knife", "cart.fill", "car.fill", "cup.and.saucer.fill", "heart.fill", "book.fill", "gift.fill", "banknote.fill", "house.fill", "briefcase.fill", "airplane"]
    private let colors = ["#158073", "#3976C6", "#A46338", "#CB5865", "#936AC1", "#538244", "#967012", "#52627B"]

    init(kind: EntryKind = .expense, parentID: UUID? = nil, onSave: ((LedgerCategory) -> Void)? = nil) {
        _kind = State(initialValue: kind)
        _parentID = State(initialValue: parentID)
        self.onSave = onSave
    }

    private var parents: [LedgerCategory] {
        controller.store.ordinaryEntryCategories.filter { $0.kind == kind && !$0.isArchived && $0.parentID == nil }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $kind) {
                        Text("支出").tag(EntryKind.expense)
                        Text("收入").tag(EntryKind.income)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kind) { _, _ in parentID = nil }
                    Picker("分类归属", selection: $parentID) {
                        Text("一级分类").tag(nil as UUID?)
                        ForEach(parents) { Text("二级 · " + $0.name).tag(Optional($0.id)) }
                    }
                    TextField("分类名称", text: $name)
                        .accessibilityIdentifier("category.name")
                }
                Section("图标") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                        ForEach(symbols, id: \.self) { item in
                            Button { symbol = item } label: {
                                Image(systemName: item).frame(maxWidth: .infinity, minHeight: 42)
                                    .background(symbol == item ? theme.soft : .clear, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain).accessibilityLabel(item)
                            .accessibilityAddTraits(symbol == item ? .isSelected : [])
                        }
                    }
                }
                Section("颜色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8)) {
                        ForEach(colors, id: \.self) { value in
                            Button { colorHex = value } label: {
                                Circle().fill(ledgerSwatch(value)).frame(width: 26, height: 26)
                                    .overlay { if value == colorHex { Image(systemName: "checkmark").foregroundStyle(.white).font(.caption.bold()) } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }.buttonStyle(.plain).accessibilityLabel(value)
                        }
                    }
                }
                if let message { Section { Text(message).foregroundStyle(theme.expense) } }
            }
            .scrollContentBackground(.hidden).background(theme.background)
            .navigationTitle("自定义分类").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
        }.tint(theme.accentText)
    }

    private func save() {
        let store = controller.store
        let prior = Set(store.categories.map(\.id))
        store.saveCategory(id: nil, name: name, kind: kind, parentID: parentID, symbolName: symbol, colorHex: colorHex)
        guard let newCategory = store.categories.first(where: { !prior.contains($0.id) && $0.kind == kind && $0.parentID == parentID }) else {
            message = store.taxonomyMessage ?? "分类未能保存。"
            return
        }
        onSave?(newCategory)
        dismiss()
    }
}
