#!/usr/bin/env python3
"""Exercise real private presentation calculations against captured synthetic plans.
Catches closed-without-posting periods being counted or labelled as booked.
Only the money formatter is replaced by minor-unit text to isolate classification.
"""
from pathlib import Path
import re, subprocess, tempfile
root = Path(__file__).resolve().parents[2]
view = (root/'prototype/Sources/ReplicaInstallments.swift').read_text()
def method(name):
    start = view.index('    private func '+name+'(')
    brace = view.index('{', start)
    depth = 1
    end = brace+1
    while depth:
        depth += (view[end]=='{')-(view[end]=='}')
        end += 1
    return view[start:end].replace('private func ', 'func ', 1)
methods='\n'.join(method(n) for n in ['usesExactMilles','exactMoney','detailAmountTexts','isTermPosted','checkedTotal','total'])
status=re.search(r'if isTermPosted\(term\)\s*\{\s*Text\((.*?)\)\s*\.font',view,re.S).group(1)
fixtures=root/'stage3-work/installment-finish-native-20261130/evidence'
swift='''import Foundation
struct MinorText {
 func amount(_ value: Int64) -> String { String(value) }
 func amountText(in value: String) -> String { value }
}
struct Presentation {
 let moneyDisplay = MinorText()
 METHODS
 func status(_ term: LedgerInstallmentTerm) -> String {
  guard isTermPosted(term) else { return "pending" }
  return STATUS
 }
}
struct Document: Decodable { var installmentPlans: [LedgerInstallmentPlan] }
@main struct Verify {
 static func main() throws {
  let decoder=JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
  let base=URL(fileURLWithPath: CommandLine.arguments[1])
  let closed=try decoder.decode(Document.self, from: Data(contentsOf:base.appendingPathComponent("after-direct-finish.ledger.json"))).installmentPlans[0]
  let partial=try decoder.decode(Document.self, from: Data(contentsOf:base.appendingPathComponent("baseline.ledger.json"))).installmentPlans[0]
  let p=Presentation()
  var failures=[String]()
  func check(_ ok: Bool, _ label: String) { print("\\(ok ? "PASS" : "FAIL") \\(label)"); if !ok { failures.append(label) } }
  check(p.detailAmountTexts(closed)==["3000","2","0","0"], "closed periods excluded from booked totals (actual: \\(p.detailAmountTexts(closed)))")
  check(p.status(closed.terms[1]) == "直接完结（未入账）", "closed period labelled as not booked (actual: \\(p.status(closed.terms[1])))")
  check(p.isTermPosted(closed.terms[1]), "closed period remains terminal for scheduling")
  check(p.status(closed.terms[0]) == "已入账", "actual owner period remains booked")
  check(p.detailAmountTexts(partial)==["3000","2","6000","4"], "partial plan retains actual and pending totals")
  var historical=partial
  historical.terms[1].isHistoricalBeforeStart=true
  check(p.detailAmountTexts(historical)==["6000","4","3000","2"], "source-confirmed historical progress retains existing meaning")
  var booked=partial
  for i in 1...2 { booked.terms[i].postedPrincipalEntryID=UUID(); booked.terms[i].postedInterestEntryID=UUID() }
  check(p.detailAmountTexts(booked)==["9000","6","0","0"], "all owner periods still counted")
  if !failures.isEmpty { exit(1) }
 }
}
'''.replace('METHODS', methods).replace('STATUS', status)
with tempfile.TemporaryDirectory(prefix='apollocost-finish-display-') as td:
    t=Path(td); (t/'main.swift').write_text(swift)
    subprocess.run(['xcrun','swiftc','-parse-as-library','-target','arm64-apple-macos13.0','-module-cache-path',str(t/'module-cache'),str(root/'prototype/Sources/LedgerInstallment.swift'),str(t/'main.swift'),'-o',str(t/'verify')],check=True)
    result=subprocess.run([str(t/'verify'),str(fixtures)])
    raise SystemExit(result.returncode)
