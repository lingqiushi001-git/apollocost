import ApolloCostCore
import AVFoundation
import Speech
import SwiftUI

struct VoiceQuickRecordParser {
    struct Preview {
        let kind: EntryKind
        let amountMinor: Int64?
        let currencyCode: String
        let account: LedgerAccount?
        let matchedKeyword: String?
        let category: LedgerCategory?
        let date: Date
        let note: String
    }

    private static let aliases = [
        (["早餐", "早饭", "午餐", "午饭", "晚餐", "晚饭", "吃饭", "外卖"], ["三餐", "餐饮"]),
        (["咖啡", "奶茶", "饮料"], ["饮品", "餐饮"]),
        (["出租车", "滴滴"], ["打车", "交通"]),
        (["公交", "地铁", "打车", "高铁"], ["交通"]),
        (["薪水", "发薪"], ["工资"])
    ]

    static func parse(_ text: String, categories: [LedgerCategory], accounts: [LedgerAccount] = [],
                      rules: [LedgerLocalPreferenceSnapshot.MerchantMappingRule] = [],
                      historyEntries: [LedgerEntry] = [], now: Date = Date(), calendar: Calendar = .current) -> Preview {
        let mentioned = accounts.filter {
            !$0.isArchived && $0.selectableForRecords != false && !$0.name.isEmpty &&
                text.range(of: $0.name, options: .caseInsensitive) != nil
        }.max { $0.name.count < $1.name.count }
        // Strip the account before looking for units and amounts (e.g. 美元钱包 or 卡1234).
        var note = text
        if let name = mentioned?.name {
            note = note.replacingOccurrences(of: "用" + name, with: "", options: .caseInsensitive)
                .replacingOccurrences(of: name, with: "", options: .caseInsensitive)
        }
        var explicitCode: String?
        let amount = extractAmount(from: &note, currency: &explicitCode)
        let code = explicitCode ?? mentioned?.currencyCode ?? "CNY"
        var account = mentioned?.currencyCode == code ? mentioned : nil
        let income = ["收入", "收到", "到账", "入账", "赚了", "工资", "奖金", "薪水", "发薪"]
        let expense = ["支出", "花了", "支付", "付款", "买了", "付了", "消费"]
        let kind: EntryKind = !expense.contains(where: note.contains) && income.contains(where: note.contains) ? .income : .expense
        let offset = text.contains("前天") ? -2 : text.contains("昨天") ? -1 : 0
        let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
        let choices = categories.filter { $0.kind == kind && !$0.isArchived && $0.isOrdinaryEntryCategory }
        var category = choices.filter { !$0.name.isEmpty && note.contains($0.name) }.max { $0.name.count < $1.name.count }
        var keyword: String?
        if category == nil || mentioned == nil {
            let suggestion = LedgerAutoMapper.suggest(text: text, kind: kind, currencyCode: code, rules: rules,
                historyEntries: historyEntries, categories: categories, accounts: accounts)
            if category == nil { category = suggestion.category }
            if mentioned == nil { account = suggestion.account }
            keyword = suggestion.matchedKeyword
        }
        if category == nil, let alias = aliases.first(where: { $0.0.contains(where: note.contains) }) {
            category = alias.1.lazy.compactMap { name in choices.first { $0.name == name } }.first
        }

        for word in ["今天", "昨天", "前天", "收入", "收到了", "收到", "到账", "入账", "赚了", "人民币"] + expense {
            note = note.replacingOccurrences(of: word, with: "")
        }
        return Preview(kind: kind, amountMinor: amount, currencyCode: code, account: account,
                       matchedKeyword: keyword, category: category, date: date,
                       note: note.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)))
    }

    // Prefer an explicit currency unit over counts such as “两杯咖啡”. Never round a spoken amount.
    private static let amountPattern = try! NSRegularExpression(
        pattern: #"(?:(HK\$|USD|HKD|GBP|CNY|美金|美元|港币|港元|英镑|人民币|[$£¥￥])\s*)?([0-9零〇一二两三四五六七八九十百千万亿]+(?:[.点][0-9零〇一二两三四五六七八九]+)?)\s*(?:(美元|美金|港币|港元|英镑|人民币|USD|HKD|GBP|CNY|HK\$|[$£¥￥]|元|块|角|毛|分)(?:钱|([0-9零〇一二两三四五六七八九])(角|毛|分)?(?:([0-9零〇一二两三四五六七八九])分)?)?)?"#,
        options: .caseInsensitive
    )

    private static func currencyCode(_ unit: String) -> String? {
        switch unit.uppercased() {
        case "美元", "美金", "USD", "$": "USD"
        case "港币", "港元", "HKD", "HK$": "HKD"
        case "英镑", "GBP", "£": "GBP"
        case "人民币", "元", "块", "角", "毛", "分", "CNY", "¥", "￥": "CNY"
        default: nil
        }
    }

    private static func extractAmount(from text: inout String, currency: inout String?) -> Int64? {
        text = text.replacingOccurrences(of: #"(?<=[0-9])[,，](?=[0-9]{3}(?![0-9]))"#,
                                         with: "", options: .regularExpression)
        let matches = amountPattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let marked = matches.filter { $0.range(at: 1).location != NSNotFound || $0.range(at: 3).location != NSNotFound }
        let candidates = marked.isEmpty ? matches.filter { match in
            guard let range = Range(match.range, in: text), let next = text[range.upperBound...].first else { return true }
            return !"杯个件次份张本瓶斤人天月年号小时".contains(next)
        } : marked
        guard candidates.count == 1, let match = candidates.first,
              let range = Range(match.range, in: text) else { return nil }
        func part(_ i: Int) -> String {
            Range(match.range(at: i), in: text).map { String(text[$0]) } ?? ""
        }
        let prefix = currencyCode(part(1)), suffix = currencyCode(part(3))
        if let prefix, let suffix, prefix != suffix { return nil }
        currency = suffix ?? prefix
        let components = part(2).split(whereSeparator: { $0 == "." || $0 == "点" })
        var whole = String(components[0])
        var fraction = (part(5) == "分" ? "0" : "") + part(4) + part(6)
        if ["毛", "角", "分"].contains(part(3)) {
            guard whole.count == 1, part(6).isEmpty else { return nil }
            if part(3) == "分" {
                guard fraction.isEmpty else { return nil }
                fraction = "0" + whole
            } else {
                guard part(5).isEmpty || part(5) == "分" else { return nil }
                fraction = whole + part(4)
            }
            whole = "0"
        }
        if components.count == 2 {
            guard fraction.isEmpty else { return nil }
            fraction = String(components[1])
        }
        guard fraction.count <= 2 else { return nil }
        let integer: String
        if whole.allSatisfy({ $0.isASCII }) {
            integer = whole
        } else {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.numberStyle = .spellOut
            guard !whole.contains(where: { $0.isASCII }), whole.count <= 24,
                  let value = formatter.number(from: whole) else { return nil }
            integer = value.stringValue
        }
        let digits = fraction.replacingOccurrences(of: "两", with: "二").compactMap(\.wholeNumberValue)
        guard digits.count == fraction.count else { return nil }
        let decimal = digits.isEmpty ? "" : "." + digits.map(String.init).joined()
        guard let minor = Money.parseMinorUnits(integer + decimal) else { return nil }
        text.removeSubrange(range)
        return minor
    }
}

@MainActor
private final class VoiceTranscriber: ObservableObject {
    @Published var text = ""
    @Published var message: String?
    @Published private(set) var listening = false
    @Published private(set) var requesting = false
    private var sessionID: UUID?
    private var engine: AVAudioEngine?
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var sessionActive = false

    func start() {
        guard !requesting, !listening else { return }
        message = nil
        #if targetEnvironment(simulator)
        message = "模拟器请使用示例或直接输入文字。"
        #else
        let id = UUID()
        sessionID = id
        requesting = true
        Task {
            guard sessionID == id else { return }
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) else {
                stop("设备暂不支持本机中文识别，请直接输入文字。")
                return
            }
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard sessionID == id else { return }
            guard status == .authorized else {
                stop("未获语音识别权限。可在系统设置中开启，或直接输入文字。")
                return
            }
            let granted = await AVAudioApplication.requestRecordPermission()
            guard sessionID == id else { return }
            guard granted else {
                stop("未获麦克风权限。可在系统设置中开启，或直接输入文字。")
                return
            }
            guard recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
                stop("本机语音识别暂不可用，请直接输入文字。")
                return
            }
            do { try capture(using: recognizer, id: id) }
            catch { stop("无法启动麦克风，请检查输入设备或直接输入文字。") }
        }
        #endif
    }

    private func capture(using recognizer: SFSpeechRecognizer, id: UUID) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement)
        try audio.setActive(true)
        sessionActive = true
        guard audio.isInputAvailable, audio.inputNumberOfChannels > 0, audio.sampleRate > 0 else {
            stop("没有可用的麦克风，请直接输入文字。")
            return
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stop("当前音频输入不可用，请直接输入文字。")
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.request = request
        self.engine = engine
        Self.installTap(on: input, format: format, request: request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true
            Task { @MainActor in
                guard let self, self.sessionID == id else { return }
                if let transcript { self.text = transcript }
                if finished { self.stop() }
                else if error != nil { self.stop("转写已中断，请核对文字或重新录音。") }
            }
        }
        engine.prepare()
        try engine.start()
        requesting = false
        listening = true
    }

    // The audio render callback must not inherit MainActor isolation or touch UI state.
    nonisolated private static func installTap(on input: AVAudioInputNode, format: AVAudioFormat,
                                               request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private func endInput() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
        request?.endAudio()
        request = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
        listening = false
    }

    func finish() {
        guard listening, let id = sessionID else { return }
        endInput()
        requesting = true
        message = "正在完成转写…"
        // Allow the last syllables to arrive, without blocking manual correction indefinitely.
        Task {
            try? await Task.sleep(for: .seconds(2))
            if sessionID == id { stop("请核对转写文字，尤其是金额。") }
        }
    }

    func stop(_ reason: String? = nil) {
        sessionID = nil
        endInput()
        recognition?.cancel()
        recognition = nil
        requesting = false
        message = reason
    }
}

struct VoiceQuickRecordSheet: View {
    @EnvironmentObject private var controller: AppLedgerController
    @Environment(\.ledgerTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var voice = VoiceTranscriber()
    @State private var confirmation: LedgerRecordPresentation?
    @State private var saved = false
    @State private var history: [LedgerEntry] = []
    private let examples = ["今天用现金钱包午饭 38.5 元", "昨天用美元钱包买书 9.9 美元", "前天日常储蓄收到工资 8000 元"]

    var body: some View {
        let store = controller.store
        let preview = VoiceQuickRecordParser.parse(voice.text, categories: store.ordinaryEntryCategories,
            accounts: store.selectableAccounts(), rules: store.recordPreferencesSnapshot.merchantMappingRules ?? [],
            historyEntries: history)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("说一笔收支，或直接输入文字", text: $voice.text, axis: .vertical)
                            .lineLimit(3...6)
                            .disabled(voice.listening || voice.requesting)
                            .accessibilityIdentifier("voice.transcript")
                        Button {
                            if voice.listening { voice.finish() } else { voice.start() }
                        } label: {
                            Label(voice.listening ? "停止录音" : "开始录音", systemImage: voice.listening ? "stop.fill" : "mic.fill")
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered).disabled(voice.requesting)
                        Text(voice.message ?? "仅在本机转写。停止录音后可修改文字。")
                            .font(.footnote).foregroundStyle(theme.muted)
                    }.ledgerCard()
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(examples, id: \.self) { example in
                                Button(example) { voice.stop(); voice.text = example }
                                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                            }
                        }.font(.subheadline)
                    }
                    VStack(spacing: 12) {
                        LabeledContent("金额", value: preview.amountMinor.map { LedgerCurrency.display($0, code: preview.currencyCode) } ?? "请输入一笔金额")
                            .font(.headline).monospacedDigit()
                        LabeledContent("类型", value: preview.kind.title)
                        LabeledContent("分类", value: preview.category?.name ?? "请在记账页核对")
                        LabeledContent("账户", value: preview.account?.name ?? "请在记账页核对")
                        if let keyword = preview.matchedKeyword {
                            Text("匹配规则：\(keyword)").font(.caption).foregroundStyle(theme.accentText)
                                .padding(.horizontal, 10).padding(.vertical, 5).background(theme.soft, in: Capsule())
                        }
                        LabeledContent("日期", value: preview.date.formatted(date: .abbreviated, time: .omitted))
                        LabeledContent("备注", value: preview.note.isEmpty ? "无" : preview.note)
                    }.ledgerCard()
                    Button { review(preview) } label: {
                        Text("填入记账页确认")
                            .bold()
                            .foregroundStyle(preview.amountMinor == nil || voice.requesting || voice.listening ? theme.muted : theme.accentForeground)
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .disabled(preview.amountMinor == nil || voice.requesting || voice.listening)
                    .accessibilityIdentifier("voice.confirm")
                }.padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(theme.background)
            .navigationTitle("语音记账").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
        .tint(theme.accentText)
        .fullScreenCover(item: $confirmation, onDismiss: { if saved { dismiss() } }) {
            QuickRecordSheet(presentation: $0)
        }
        // Avoid sorting the whole ledger on every partial transcript.
        .onChange(of: store.activeBookID, initial: true) {
            history = Array(store.overviewEntries.prefix(200))
        }
        .onChange(of: phase) { if phase == .background { voice.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            if voice.listening { voice.stop("录音已中断，请核对文字。") }
        }
        .onDisappear { voice.stop() }
    }

    private func review(_ preview: VoiceQuickRecordParser.Preview) {
        let store = controller.store
        guard let amount = preview.amountMinor, controller.canWrite(bookID: store.activeBookID) else {
            voice.message = "请核对金额和当前账本的写入权限。"
            return
        }
        let draft = EntryDraft(kind: preview.kind, accounts: [])
        draft.accountID = preview.account?.id
        draft.currencyCode = preview.currencyCode
        draft.exchangeRate = preview.currencyCode == "CNY" ? nil : store.cachedCurrencyRate(preview.currencyCode)
        draft.amountText = Money.inputString(amount)
        draft.date = preview.date
        draft.note = preview.note
        if let category = preview.category { draft.selectCategory(category) }
        confirmation = LedgerRecordPresentation(draft: draft,
            assetSession: .init(assetsEnabledAtOpening: store.recordPreferencesSnapshot.assetsEnabled ?? true, isOrdinaryNew: true),
            onStandardSave: { saved = true }, usesOrdinaryPreferences: false)
    }
}
