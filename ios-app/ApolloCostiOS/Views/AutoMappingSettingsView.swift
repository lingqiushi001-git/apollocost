import ApolloCostCore
import SwiftUI

private typealias MappingRule = LedgerLocalPreferenceSnapshot.MerchantMappingRule

struct AutoMappingButton: View {
    @State private var presented = false

    var body: some View {
        Button("自动归类", systemImage: "wand.and.stars") { presented = true }
            .sheet(isPresented: $presented) {
                NavigationStack {
                    AutoMappingSettingsView()
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { presented = false } } }
                }
            }
    }
}

struct AutoMappingSettingsView: View {
    @EnvironmentObject private var controller: AppLedgerController
    @EnvironmentObject private var monetization: MonetizationCoordinator
    @Environment(\.ledgerTheme) private var theme
    @State private var editing: MappingRule?
    @State private var deleting: MappingRule?
    @State private var error: String?

    private var rules: [MappingRule] { controller.store.recordPreferencesSnapshot.merchantMappingRules ?? [] }

    var body: some View {
        let freeLimit = monetization.freeLimit(for: .autoMappingRules)
        LedgerForm {
            Section {
                Text("规则仅用于语音、截图 OCR 与账单导入时的预填建议，入账前均需核对确认。")
                    .font(.subheadline).foregroundStyle(theme.muted)
                if !monetization.isPro, let freeLimit {
                    HStack {
                        Text("免费额度 \(rules.count) / \(freeLimit) 条")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(theme.muted)
                        Spacer()
                        Button {
                            monetization.presentPaywall(for: .autoMappingRules)
                        } label: {
                            HStack(spacing: 4) {
                                Text("升级无限")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.accentText)
                                ProBadgeView(style: .pro)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button("新增规则", systemImage: "plus") {
                    guard monetization.requireAccess(for: .autoMappingRules, currentCount: rules.count) else { return }
                    editing = MappingRule(keyword: "")
                }
                .foregroundStyle(theme.accentText)
                .disabled(rules.count >= LedgerLocalPreferenceSnapshot.maximumMerchantMappingRules)
            }
            Section("关键词规则 · \(rules.count)/\(LedgerLocalPreferenceSnapshot.maximumMerchantMappingRules)") {
                ForEach(rules) { rule in
                    Button { editing = rule } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(rule.keyword).font(.headline)
                                Text([rule.kind == "income" ? "收入" : "支出", rule.categoryName, rule.accountName]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.subheadline).foregroundStyle(theme.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.muted)
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("删除", systemImage: "trash", role: .destructive) { deleting = rule }
                    }
                }
            }
        }
        .navigationTitle("自动归类").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { rule in
            MappingRuleEditor(rule: rule) { revised in
                var updated = rules
                if updated.contains(where: {
                    $0.id != revised.id && $0.kind == revised.kind &&
                        $0.keyword.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(revised.keyword) == .orderedSame
                }) {
                    return "同一方向已有该关键词，请编辑已有规则。"
                }
                if let index = updated.firstIndex(where: { $0.id == revised.id }) {
                    updated[index] = revised
                } else {
                    updated.append(revised)
                }
                return controller.store.updateRecordPreferences { $0.merchantMappingRules = updated }
            }
        }
        .confirmationDialog("删除这条自动归类规则？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { rule in
            Button("删除「\(rule.keyword)」", role: .destructive) {
                error = controller.store.updateRecordPreferences { $0.merchantMappingRules?.removeAll { $0.id == rule.id } }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("保存失败", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }
}

private struct MappingRuleEditor: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.dismiss) private var dismiss
    @State var rule: MappingRule
    let save: (MappingRule) -> String?
    @State private var error: String?

    var body: some View {
        let store = controller.store
        let categories = store.ordinaryEntryCategories.filter { !$0.isArchived && $0.kind.rawValue == rule.kind }
        let accounts = store.selectableAccounts()
        NavigationStack {
            LedgerForm {
                Section {
                    TextField("商户或关键词（最多 40 字）", text: $rule.keyword)
                    Picker("方向", selection: $rule.kind) {
                        Text("支出").tag("expense")
                        Text("收入").tag("income")
                    }.onChange(of: rule.kind) { rule.categoryName = nil }
                    Picker("分类", selection: $rule.categoryName) {
                        Text("不指定").tag(nil as String?)
                        if let name = rule.categoryName, !categories.contains(where: { $0.name == name }) {
                            Text("\(name)（当前不可用）").tag(Optional(name))
                        }
                        ForEach(categories) { item in
                            let parent = categories.first { $0.id == item.parentID }
                            Text([parent?.name, item.name].compactMap { $0 }.joined(separator: " · "))
                                .tag(Optional(item.name))
                        }
                    }
                    Picker("账户", selection: $rule.accountName) {
                        Text("不指定").tag(nil as String?)
                        if let name = rule.accountName, !accounts.contains(where: { $0.name == name }) {
                            Text("\(name)（当前不可用）").tag(Optional(name))
                        }
                        ForEach(accounts) { Text("\($0.name) · \($0.currencyCode)").tag(Optional($0.name)) }
                    }
                } footer: {
                    Text("分类和账户至少选择一项。按名称在当前账本匹配，账户币种须与账单一致。")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("关键词规则").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        guard rule.isValid else {
                            error = "请输入关键词并选择分类或账户。各项限 40 字，不能包含换行或控制字符。"
                            return
                        }
                        rule.keyword = rule.keyword.trimmingCharacters(in: .whitespaces)
                        error = save(rule)
                        if error == nil { dismiss() }
                    }
                }
            }
        }
    }
}
