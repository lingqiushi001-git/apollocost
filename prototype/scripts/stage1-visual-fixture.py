"""Switch only the fixed fictional preview between accounting and visual samples."""
from pathlib import Path
import argparse
import copy
from datetime import datetime
import hashlib
import json
import subprocess
import uuid

parser = argparse.ArgumentParser()
parser.add_argument('mode', choices=['start', 'restore'])
parser.add_argument('--receipt-stress', action='store_true', help='Add separate fictional category rows to test receipt scrolling')
parser.add_argument('--empty-month', action='store_true', help='Use zero opening balances and the safe zero expense for empty-month chart comparison')
args = parser.parse_args()
assert not (args.receipt_stress and args.empty_month), 'Choose one isolated visual variant'
project = Path(__file__).resolve().parents[1]
work = project.parent / 'stage1-work'
preview = Path('/private/tmp/apollocost-stage1')
ledger = preview / 'local-data/ledger.json'
binary = (preview / '.build/ApolloCost.app/Contents/MacOS/ApolloCost').resolve()
processes = subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True, check=True)
assert processes.stdout.strip(), 'Cannot establish preview process state'
for line in processes.stdout.splitlines():
    fields = line.strip().split(None, 1)
    assert len(fields) == 2, 'Incomplete process metadata'
    assert Path(fields[1]).resolve() != binary, 'Close the preview with Computer Use before switching fictional samples'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2))

def replace_ledger(data):
    temporary = ledger.with_suffix('.visual-pending')
    temporary.write_bytes(data)
    temporary.replace(ledger)

manifest = work / 'active-stage1-fixture.json'
backup = work / 'fixture-before-visual-baseline.json'
if args.mode == 'restore':
    state = json.loads(manifest.read_text())
    original = backup.read_bytes()
    assert sha(original) == state['original_sha256'], 'Backup identity changed'
    current = ledger.read_bytes()
    if sha(current) not in [state['original_sha256'], state['visual_sha256']]:
        fixture_path = work / ('visual-stress-receipt-fixture.json' if state['variant'] == 'receipt-stress' else 'visual-empty-month-fixture.json' if state['variant'] == 'empty-month' else 'visual-reference-fixture.json')
        expected = fixture_path.read_bytes()
        assert sha(expected) == state['visual_sha256'], 'Expected visual fixture identity changed'
        assert json.loads(current) == json.loads(expected), 'Visual fixture content was edited; inspect it before restoring'
        state['serialization_only_change_verified'] = True
    replace_ledger(original)
    state['mode'] = 'accounting'
    state['restored_at'] = datetime.now().astimezone().isoformat()
    write_json(manifest, state)
    print('Restored the original 10-entry fictional accounting fixture byte-for-byte')
else:
    if manifest.exists():
        assert json.loads(manifest.read_text())['mode'] == 'accounting', 'A visual run is already active; restore it first'
    original = ledger.read_bytes()
    document = json.loads(original)
    assert len(document['books']) == 1 and document['books'][0]['name'] == '实验iCost1024'
    baseline = json.loads((work / 'fixture-before-ui.json').read_text())
    authorized = json.loads((work / 'authorized-ui-records.json').read_text())
    expected = {e['id']: e for e in baseline['entries'] + authorized}
    assert len(document['entries']) == 10 and {e['id']: e for e in document['entries']} == expected, 'Accounting fixture is not the authorized 7+3 set'
    if backup.exists():
        assert backup.read_bytes() == original, 'Keep the previous visual backup; accounting data have changed'
    else:
        backup.write_bytes(original)
    visual = copy.deepcopy(document)
    visual['books'][0]['symbolName'] = 'lightbulb'
    a = next(account for account in visual['accounts'] if account['name'] == '实验A20261024')
    b = next(account for account in visual['accounts'] if account['name'] == '实验B20261024')
    b['kind'] = 'cash'
    a['openingBalanceMinor'] = 0
    b['openingBalanceMinor'] = -100
    transfer = copy.deepcopy(next(e for e in authorized if e['kind'] == 'transfer'))
    transfer.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL, 'apollocost-stage1-visual-transfer')).upper(),
                    date='2026-11-01T20:00:00Z', amountMinor=100, feeMinor=0, discountMinor=100,
                    fromAccountID=a['id'], toAccountID=b['id'], discountAccountID=a['id'], note='虚构视觉基准')
    transfer.pop('feeAccountID', None)
    expense = copy.deepcopy(next(e for e in authorized if e['kind'] == 'expense'))
    category = next(c for c in visual['categories'] if c['name'] == '烟酒' and c['kind'] == 'expense')
    expense.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL, 'apollocost-stage1-visual-expense')).upper(),
                   date='2026-11-11T14:00:00Z', amountMinor=0, feeMinor=0, discountMinor=0,
                   category='烟酒', categoryID=category['id'], accountID=a['id'], note='', tagIDs=[],
                   isReimbursable=False, reimbursementStatus='none', reimbursementAmountMinor=0)
    for entry in [expense, transfer]:
        entry['attachmentPaths'] = []
        entry.pop('location', None)
        entry.pop('sourceExpenseID', None)
    visual['entries'] = [transfer, expense]
    expected_visual = {'entry_count': 2, 'a_balanceMinor': 0, 'b_balanceMinor': 0, 'netMinor': 0, 'incomeMinor': 100, 'expenseMinor': 0}
    if args.empty_month:
        b['openingBalanceMinor'] = 0
        visual['entries'] = [expense]
        expected_visual.update(entry_count=1, incomeMinor=0)
    if args.receipt_stress:
        choices = [c for c in visual['categories'] if c['kind'] == 'expense' and not c['isArchived']][:32]
        for index, category in enumerate(choices):
            sample = copy.deepcopy(expense)
            sample.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL, 'apollocost-receipt-stress-' + str(index))).upper(), category=category['name'], categoryID=category['id'], amountMinor=(index + 1) * 100)
            visual['entries'].append(sample)
        total = sum(e['amountMinor'] for e in visual['entries'] if e['kind'] == 'expense')
        expected_visual.update(entry_count=len(visual['entries']), a_balanceMinor=-total, netMinor=-total, expenseMinor=total)
    data = json.dumps(visual, ensure_ascii=False, indent=2).encode()
    (work / ('visual-stress-receipt-fixture.json' if args.receipt_stress else 'visual-empty-month-fixture.json' if args.empty_month else 'visual-reference-fixture.json')).write_bytes(data)
    state = {'mode': 'preparing', 'created_at': datetime.now().astimezone().isoformat(),
             'original_sha256': sha(original), 'visual_sha256': sha(data), 'backup': str(backup),
             'expected': expected_visual, 'variant': 'receipt-stress' if args.receipt_stress else 'empty-month' if args.empty_month else 'matched-reference',
             'scope': 'Independently constructed fictional values observed in the safe reference UI; no reference storage read. Seeded zero expense is a visual sample, not proof of zero-value save support.'}
    write_json(manifest, state)
    replace_ledger(data)
    state['mode'] = 'visual'
    write_json(manifest, state)
    print('Activated fictional visual fixture:', state['variant'], expected_visual['entry_count'], 'entries; restore after comparison')
