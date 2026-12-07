#!/usr/bin/env python3
"""Check production installment date presentation with an isolated synthetic ledger."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / 'prototype/Sources/ReplicaInstallments.swift').read_text()
start = source.index('    private func termDateLines(')
brace = source.index('{', start)
depth, end = 1, brace + 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
method = source[start:end].replace('private func ', 'func ', 1)
swift = r'''import Foundation
struct Entry: Decodable { let id: UUID; var date: Date }
struct Store { var entries: [Entry] }
struct Document: Decodable { var entries: [Entry]; var installmentPlans: [LedgerInstallmentPlan] }
struct Display {
 var store: Store
 func longDate(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
 METHOD
}
@main struct Verify {
 static func main() throws {
  let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
  let doc = try decoder.decode(Document.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
  let term = doc.installmentPlans[0].terms[1]
  let display = Display(store: Store(entries: doc.entries))
  let actual = display.termDateLines(term)
  var failures = [String]()
  func check(_ result: Bool, _ label: String) { print("\(result ? "PASS" : "FAIL") \(label)"); if !result { failures.append(label) } }
  check(actual.count == 2 && actual[0].contains("2026-12-29") && actual[1].contains("2026-12-02"), "planned date and actual ledger date are distinct")
  var unposted = term; unposted.postedPrincipalEntryID = nil; unposted.postedInterestEntryID = nil
  check(display.termDateLines(unposted).count == 1 && display.termDateLines(unposted)[0].hasPrefix("计划入账时间"), "pending period shows planned date only")
  var closed = unposted; closed.closedWithoutPostingAt = Date()
  check(display.termDateLines(closed).count == 1, "directly closed period does not invent a bill date")
  var historical = unposted; historical.isHistoricalBeforeStart = true
  check(display.termDateLines(historical).count == 1, "historical period without bills does not invent a bill date")
  var different = doc.entries
  let interest = term.postedInterestEntryID!
  let interestIndex = different.firstIndex { $0.id == interest }!
  different[interestIndex].date = different[interestIndex].date.addingTimeInterval(86400)
  let split = Display(store: Store(entries: different)).termDateLines(term)
  check(split.count == 3 && split[1].hasPrefix("本金账单日期") && split[2].hasPrefix("利息账单日期"), "different principal and interest dates remain separate")
  different.remove(at: interestIndex)
  let missing = Display(store: Store(entries: different)).termDateLines(term)
  check(missing.count == 3 && missing[2].contains("不可用"), "missing linked bill is not replaced with planned date")
  if !failures.isEmpty { exit(1) }
 }
}
'''.replace('METHOD', method)
with tempfile.TemporaryDirectory(prefix='apollocost-term-dates-') as tmp:
    tmp = Path(tmp)
    (tmp / 'main.swift').write_text(swift)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-target', 'arm64-apple-macos13.0',
                    '-module-cache-path', str(tmp / 'cache'), str(root / 'prototype/Sources/LedgerInstallment.swift'),
                    str(tmp / 'main.swift'), '-o', str(tmp / 'verify')], check=True)
    fixture = root / 'stage3-work/archive-confirm-investigation-20261202/post-remaining/ApolloCost Preview Data/ledger.json'
    raise SystemExit(subprocess.run([str(tmp / 'verify'), str(fixture)]).returncode)
