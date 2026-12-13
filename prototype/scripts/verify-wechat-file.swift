import Foundation

@main struct VerifyWechatFile {
    static func main() throws {
        let selectedID = UUID()
        let selectedSources = [2: selectedID]
        precondition(LedgerWechatFile.boundRefundSources(selectedSources, selectedSourceHash: "old-file", actualSourceHash: "new-file").isEmpty, "changed file must invalidate manual refund source choices")
        precondition(LedgerWechatFile.boundRefundSources(selectedSources, selectedSourceHash: "same-file", actualSourceHash: "same-file") == selectedSources)
        precondition(LedgerWechatFile.boundRefundSources(selectedSources, selectedSourceHash: nil, actualSourceHash: "same-file").isEmpty)
        let base = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let id = LedgerWechatFile.candidateEntryID(" FICTIONAL-1 ")
        precondition(id?.uuidString.lowercased() == "251de03c-869c-8747-b35a-8e5180af9a6c")
        precondition(id == LedgerWechatFile.candidateEntryID("FICTIONAL-1") && id != LedgerWechatFile.candidateEntryID("FICTIONAL-2"))
        precondition(LedgerWechatFile.candidateEntryID("   ") == nil)
        precondition(LedgerWechatFile.candidateEntryID("\u{00e9}") == LedgerWechatFile.candidateEntryID("e\u{0301}"), "canonically equivalent identifiers must share a candidate identity")
        precondition(LedgerWechatFile.observedAmountText("¥1,234.50") == "1234.50")
        precondition(LedgerWechatFile.observedAmountText("￥-1.20") == "1.20")
        precondition(LedgerWechatFile.observedAmountText("bad") == "bad")
        precondition(LedgerWechatFile.observedAccountDigits("虚构银行 12-34") == "1234")
        precondition(LedgerWechatFile.observedAccountDigits("无编号账户") == "")
        precondition(LedgerWechatFile.observedAccountDigits("虚构银行（００４２）") == "００４２")
        let names = ["utf8-comma.csv", "gb18030-comma.csv", "utf16-comma.csv", "utf8-tab.csv", "utf8-semicolon.csv"]
        for name in names {
            let data = try Data(contentsOf: base.appendingPathComponent(name))
            let delimiter: Character = name.contains("tab") ? "\t" : name.contains("semicolon") ? ";" : ","
            let inspected = try LedgerWechatFile.inspect(data)
            precondition(inspected.delimiter == delimiter && inspected.candidates.count == 2)
            let result = try LedgerWechatFile.read(data, delimiter: delimiter)
            precondition(result.rows.count == 4 && result.rows[1][0] == "交易时间" && result.rows[2][5] == "¥12.34", name)
            precondition(result.rows[2][2] == "虚构店铺", name)
        }
        let automaticComma = try LedgerWechatFile.readAuto(Data(contentsOf: base.appendingPathComponent("utf8-comma.csv")))
        precondition(automaticComma.delimiter == "," && automaticComma.result.rows[1][0] == "交易时间")
        let autoTabText = "交易时间\t类型\t收支\r\n2020\t测试\t支出\r\n"
        let automaticTab = try LedgerWechatFile.readAuto(Data(autoTabText.utf8))
        precondition(automaticTab.delimiter == "\t" && automaticTab.result.rows[0].count == 3)
        let automaticSemicolon = try LedgerWechatFile.readAuto(Data("a;b\r\nc;d\r\n".utf8))
        precondition(automaticSemicolon.delimiter == "," && automaticSemicolon.result.rows[0] == ["a;b"])
        let misleading = try LedgerWechatFile.inspect(Data("交易时间,错误,错误,错误,错误,错误,错误,错误,错误\r\n2020,消费,店,物,支出,1,零钱,失败,ID1\r\n".utf8))
        precondition(!misleading.warnings.isEmpty && misleading.candidates[0].rawStatus == "失败" && !misleading.candidates[0].issues.isEmpty)
        let swapped = try LedgerWechatFile.inspect(Data("交易时间,交易对方,交易类型,商品,收支,金额,支付方式,状态,交易号\r\n2020,虚构店,消费,物,支出,1,零钱,成功,ID\r\n".utf8))
        precondition(!swapped.warnings.isEmpty, "swapped transaction type and counterparty must be detected")
        let firstData = try Data(contentsOf: base.appendingPathComponent("utf8-comma.csv"))
        let inspection = try LedgerWechatFile.inspect(firstData)
        precondition(inspection.sourceHash == "cfe7a50be707eebab767dc809fb703da4ad01b340ab727daabb37204dae39079")
        precondition(inspection.headerLine == 2 && inspection.delimiter == "," && inspection.candidates.map(\.sourceLine) == [3, 4])
        precondition(inspection.candidates.map(\.categoryQuery) == ["餐饮消费", "收入"])
        precondition(inspection.header == ["交易时间", "交易类型", "交易对方", "商品", "收/支", "金额(元)", "支付方式", "当前状态", "交易单号"])
        let extended = try LedgerWechatFile.inspect(Data("交易时间,交易类型,交易对方,商品,收/支,金额,支付方式,状态,交易号,商户单号,备注\r\n2020,消费,店,物,支出,1,零钱,成功,ID,MERCHANT,测试备注\r\n".utf8))
        precondition(extended.header.count == 11 && extended.candidates[0].fields[9...10] == ["MERCHANT", "测试备注"])
        let candidateInput = try LedgerWechatFile.read(Data(contentsOf: base.appendingPathComponent("utf8-comma.csv")), delimiter: ",")
        let candidates = try LedgerWechatFile.candidates(candidateInput)
        precondition(candidates.count == 2 && candidates[0].sourceLine == 3 && candidates[0].direction == .expense && candidates[0].rawAmount == "¥12.34")
        precondition(candidates[1].direction == .income && candidates[1].rawID == "TEST-0002")
        let short = try LedgerWechatFile.read(Data("交易时间,类型\r\n2020,未知\r\n".utf8), delimiter: ",")
        let shortRows = try LedgerWechatFile.candidates(short)
        precondition(shortRows.count == 1 && shortRows[0].direction == .unknown && !shortRows[0].issues.isEmpty)
        do { _ = try LedgerWechatFile.candidates(try LedgerWechatFile.read(Data("a,b".utf8), delimiter: ",")); fatalError("missing header accepted") } catch {}
        let riskText = "交易时间,类型,对方,商品,收支,金额,账户,状态,编号\r\n2020,消费,店,物,支出,abc,零钱,成功,SAME\r\n2020,消费,店,物,收入,¥1.00,零钱,成功,SAME\r\n"
        let riskRows = try LedgerWechatFile.candidates(LedgerWechatFile.read(Data(riskText.utf8), delimiter: ","))
        precondition(riskRows[0].issues.contains(where: { $0.contains("金额") }))
        let signs = "交易时间,类型,对方,商品,收支,金额,支付,状态,交易号\r\n2020,消费,店,物,支出,\"¥1,234.50\",零钱,成功,A\r\n2020,消费,店,物,支出,￥-1.20,零钱,成功,B\r\n"
        let signRows = try LedgerWechatFile.candidates(LedgerWechatFile.read(Data(signs.utf8), delimiter: ","))
        precondition(signRows.allSatisfy { $0.issues.contains(where: { $0.contains("符号或分隔符") }) })
        precondition(riskRows.allSatisfy { $0.issues.contains(where: { $0.contains("重复") }) })
        precondition(riskRows[0].issues.contains(where: { $0.contains("第 3 行") }) && riskRows[1].issues.contains(where: { $0.contains("第 2 行") }), "duplicate identifiers should point to original file lines")
        let multilineIDs = "交易时间,类型,对方,商品,收支,金额,支付,状态,交易号\r\n2020,消费,\"虚构\n店\",物,支出,1,零钱,成功,SAME\r\n2021,消费,店,物,支出,1,零钱,成功,SAME\r\n"
        let multilineIDRows = try LedgerWechatFile.candidates(LedgerWechatFile.read(Data(multilineIDs.utf8), delimiter: ","))
        precondition(multilineIDRows.map(\.sourceLine) == [2, 4] && multilineIDRows[0].issues.contains(where: { $0.contains("第 4 行") }) && multilineIDRows[1].issues.contains(where: { $0.contains("第 2 行") }))
        precondition(LedgerWechatFile.observedCategoryQuery("商户扫码二维码收款") == "二维码收款")
        precondition(LedgerWechatFile.observedCategoryQuery("退款-店铺") == "")
        precondition(LedgerWechatFile.observedCategoryQuery("店铺-退款") == "")
        precondition(LedgerWechatFile.observedCategoryQuery("零钱充值-退款") == "")
        precondition(LedgerWechatFile.observedCategoryQuery("微信红包-退款") == "微信红包")
        precondition(LedgerWechatFile.observedCategoryQuery("普通消费") == "普通消费")
        let incoming = LedgerWechatFile.observedTransferAccounts("转入零钱-银行卡", fallback: "微信支付")
        precondition(incoming?.from == "银行卡" && incoming?.to == "零钱")
        let topup = LedgerWechatFile.observedTransferAccounts("零钱充值", fallback: "/")
        precondition(topup?.from == "/" && topup?.to == "零钱")
        let withdrawal = LedgerWechatFile.observedTransferAccounts("零钱提现", fallback: "银行卡")
        precondition(withdrawal?.from == "零钱" && withdrawal?.to == "银行卡")
        precondition(LedgerWechatFile.observedTransferAccounts("普通消费", fallback: "零钱") == nil)
        precondition(LedgerWechatFile.observedTransferCandidate("转出现金-银行卡", directionText: "/", fallback: "零钱")?.from == "现金")
        precondition(LedgerWechatFile.observedTransferCandidate("转出现金-银行卡", directionText: "支出收入", fallback: "零钱") == nil)
        precondition(LedgerWechatFile.observedTransferCandidate("转出现金-银行卡", directionText: "支出", fallback: "零钱") == nil)
        precondition(LedgerWechatFile.observedTransferCandidate("转出现金-银行卡", directionText: "/", fallback: "零钱", enabled: false) == nil)
        let withHeaders = try LedgerWechatFile.read(Data("说明\r\n交易时间,类型\r\n旧行,旧值\r\n交易时间,类型\r\n新行,新值\r\n".utf8), delimiter: ",")
        let located = LedgerWechatFile.locateRecords(withHeaders)
        precondition(located.headerLine == 4 && located.rows == [["新行", "新值"]] && located.sourceLines == [5])
        let noHeader = LedgerWechatFile.locateRecords(try LedgerWechatFile.read(Data("a,b\r\nc,d\r\n".utf8), delimiter: ","))
        precondition(noHeader.headerLine == nil && noHeader.sourceLines == [1, 2] && noHeader.rows.count == 2)
        do { _ = try LedgerWechatFile.read(Data([0x61, 0x00, 0x62]), delimiter: ","); fatalError("NUL accepted") } catch {}
        do { _ = try LedgerWechatFile.read(Data("a,b".utf8), delimiter: "\""); fatalError("quote delimiter accepted") } catch {}
        let largeField = Data((String(repeating: "a", count: 16 * 1024 + 1) + ",b").utf8)
        do { _ = try LedgerWechatFile.read(largeField, delimiter: ","); fatalError("oversized field accepted") } catch {}
        let manyRows = Data(("交易时间,类型,对方,商品,收支,金额,支付,状态,交易号\r\n" + String(repeating: "2020,消费,店,物,支出,1,零钱,成功,ID\r\n", count: 8000)).utf8)
        let manyParsed = try LedgerWechatFile.read(manyRows, delimiter: ",")
        precondition(manyParsed.rows.count == 8001 && LedgerWechatFile.locateRecords(manyParsed).rows.count == 8000)
        let manyInspection = try LedgerWechatFile.inspect(manyRows)
        precondition(manyInspection.candidates.count == 8000 && manyInspection.candidates.first?.sourceLine == 2 && manyInspection.candidates.last?.sourceLine == 8001)
        precondition(manyInspection.candidates.allSatisfy { $0.issues.contains(where: { $0.contains("重复") }) })
        let uniqueText = "交易时间,类型,对方,商品,收支,金额,支付,状态,交易号\r\n" + (0..<8000).map { "2020,消费,店,物,支出,1,零钱,成功,ID\($0)\r\n" }.joined()
        let uniqueInspection = try LedgerWechatFile.inspect(Data(uniqueText.utf8))
        precondition(uniqueInspection.candidates.count == 8000 && uniqueInspection.candidates.allSatisfy { !$0.issues.contains(where: { $0.contains("重复") }) })
        let excessive = Data(String(repeating: "a\r\n", count: 10_001).utf8)
        do { _ = try LedgerWechatFile.read(excessive, delimiter: ","); fatalError("excessive rows accepted") } catch {}
        let multiline = try LedgerWechatFile.read(Data("a,b\r\n\"x\nnext\",y\r\nz,q\r\n".utf8), delimiter: ",")
        precondition(multiline.sourceLines == [1, 2, 4] && multiline.rows[1][0] == "x\nnext")
        do { _ = try LedgerWechatFile.read(Data("a,\"x\"z".utf8), delimiter: ","); fatalError("invalid quote suffix accepted") } catch {}
        let sample = Data("a,b\r\n\"x,y\",\"a\"\"b\"\r\n".utf8)
        let quoted = try LedgerWechatFile.read(sample, delimiter: ",")
        precondition(quoted.rows[1] == ["x,y", "a\"b"])
        do { _ = try LedgerWechatFile.read(Data("a,\"unterminated".utf8), delimiter: ","); fatalError("unclosed quote accepted") } catch {}
        do { _ = try LedgerWechatFile.read(Data(repeating: 65, count: 5 * 1024 * 1024 + 1), delimiter: ","); fatalError("oversized file accepted") } catch {}
        print("5 encoded fixtures, quoting and rejection checks passed")
    }
}
