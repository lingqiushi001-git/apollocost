"""Deploy only the independent stage-2 runtime; never replace existing trial data."""
from pathlib import Path
import argparse, hashlib, json, plistlib, shutil, subprocess, uuid
from datetime import datetime

p = argparse.ArgumentParser()
p.add_argument('--appearance', choices=['light', 'dark'], default='dark')
p.add_argument('--width', type=float, default=1335.0)
p.add_argument('--height', type=float, default=995.0)
p.add_argument('--date', default='2026-11-12T20:00:00Z')
p.add_argument('--initialize-reference-books', action='store_true')
p.add_argument('--isolated-validation', action='store_true', help='Use the separate historical validation identity; never share preferences with the current review app')
fixtures = p.add_mutually_exclusive_group()
fixtures.add_argument('--visual-fixture', type=Path, help='Replay a previously isolated fictional sample without touching the regular ledger')
fixtures.add_argument('--interaction-fixture', type=Path, help='Use a declared disposable fictional interaction copy; preserve every regular-ledger object')
fixtures.add_argument('--reference-fixture', type=Path, help='Use a separately declared synthetic visual reference; never replace regular or interaction data')
p.add_argument('--validate-only', action='store_true', help='Validate a synthetic visual reference without deploying')
args = p.parse_args()
assert not args.isolated_validation or any([args.visual_fixture, args.interaction_fixture, args.reference_fixture]), 'Separate validation identity requires an explicitly fictional fixture'
assert datetime.fromisoformat(args.date.replace('Z', '+00:00')).tzinfo is not None, 'Preview date needs timezone'
assert 980 <= args.width <= (2560 if args.reference_fixture else 1600) and 680 <= args.height <= (1325 if args.reference_fixture else 1200), 'Preview dimensions outside verification limits'
assert not args.validate_only or args.reference_fixture, 'Validation-only mode requires a declared visual reference'
project = Path(__file__).resolve().parents[1]
root = Path('/private/tmp/apollocost-stage2')
assert root.resolve() == root and root.name == 'apollocost-stage2'
app = root / ('.build/ApolloCost-Validation.app' if args.isolated_validation else '.build/ApolloCost.app')
processes = subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True, check=True)
assert processes.stdout.strip(), 'Cannot verify runtime state'
for line in processes.stdout.splitlines():
    fields = line.strip().split(None, 1)
    assert len(fields) == 2, 'Incomplete process metadata'
    assert Path(fields[1]).resolve() != (app/'Contents/MacOS/ApolloCost').resolve(), 'Quit stage 2 before deployment'
ledger = root/'local-data/ledger.json'
ledger.parent.mkdir(parents=True, exist_ok=True)
if not ledger.exists():
    baseline = project.parent/'stage1-work/fixture-before-visual-baseline.json'
    value = json.loads(baseline.read_bytes())
    assert len(value['books']) == 1 and len(value['entries']) == 10
    assert all(b['name'].startswith('\u5b9e\u9a8c') for b in value['books'])
    ledger.write_bytes(baseline.read_bytes())
before = ledger.read_bytes()
if args.initialize_reference_books:
    baseline = project.parent/'stage1-work/fixture-before-visual-baseline.json'
    assert before == baseline.read_bytes(), 'Stage-2 data changed; initialization stopped'
    value = json.loads(before)
    active = value['books'][0]
    active.update(symbolName='lightbulb', colorHex='#FFCC46', sortOrder=4)
    for index, (name, symbol, color) in enumerate([
        ('\u5f00\u652f', 'lightbulb', '#FFCC46'), ('\u6295\u8d44', 'color_finance_5', '#773431'),
        ('\u501f\u8d37', 'emoji_financial_20', '#D9DDDF'), ('\u6c47\u5151', 'emoji_financial_16', '#E4D8EF')]):
        book = dict(active, id=str(uuid.uuid5(uuid.NAMESPACE_URL, 'apollocost-stage2-book-'+str(index))).upper(),
                    name=name, symbolName=symbol, colorHex=color, sortOrder=index)
        value['books'].append(book)
    before = json.dumps(value, ensure_ascii=False, indent=2).encode('utf-8')
    ledger.write_bytes(before)
    (project.parent/'stage2-work/fixture-initial.json').write_bytes(before)
runtime_ledger = ledger
if args.visual_fixture:
    runtime_ledger = args.visual_fixture.resolve(strict=True)
    fixture_root = (project.parent/'stage2-work/visual-fixtures').resolve()
    assert fixture_root in runtime_ledger.parents and runtime_ledger.suffix == '.json', 'Visual replay must stay inside the dedicated fictional fixture directory'
    replay_bytes = runtime_ledger.read_bytes()
    replay = json.loads(replay_bytes)
    baseline = json.loads(before)
    if replay.get('fixturePurpose') != 'apollocost-stage2-fictional-visual-replay':
        # A real restore intentionally contains only the application document.
        # Declare an unchanged fictional recovery outside that restored directory,
        # rather than editing its ledger to insert test-only metadata.
        recovered_scope = runtime_ledger.parent.parent / (runtime_ledger.parent.name + '.recovered-scope.json')
        recovered = json.loads(recovered_scope.read_bytes())
        assert runtime_ledger.name == 'ledger.json' and recovered.get('purpose') == 'apollocost-stage2-fictional-recovered-replay' and recovered.get('onlyFictional') is True, 'Missing fictional recovery declaration'
        assert recovered.get('regularLedgerSHA256') == hashlib.sha256(before).hexdigest() and recovered.get('fixtureSHA256') == hashlib.sha256(replay_bytes).hexdigest(), 'Fictional recovery changed since verification'
        for collection in ['books', 'entries', 'accounts', 'categories', 'tags']:
            assert {x['id'] for x in replay[collection]} == {x['id'] for x in baseline[collection]}, 'Recovery introduced an undeclared object'
    for collection in ['books', 'entries', 'accounts', 'categories', 'tags']:
        baseline_by_id = {x['id']: x for x in baseline[collection]}
        replay_by_id = {x['id']: x for x in replay[collection]}
        assert all(replay_by_id.get(k) == v for k, v in baseline_by_id.items()), 'Replay changed a baseline object'
    assert set(x['id'] for x in replay['books']) == set(x['id'] for x in baseline['books']), 'Replay introduced an unknown book'
    added_accounts = [x for x in replay['accounts'] if x['id'] not in {a['id'] for a in baseline['accounts']}]
    assert all(x['name'].startswith(('阶段二', '实验')) for x in added_accounts), 'Replay account lacks an isolated fictional name'
    assert {x['id'] for x in replay['entries']} - {x['id'] for x in baseline['entries']} == set(replay.get('fictionalEntryIDs', [])), 'Replay entry identity manifest does not match'
if args.interaction_fixture:
    runtime_ledger = args.interaction_fixture.resolve(strict=True)
    fixture_root = (project.parent/'stage2-work/interaction-fixtures').resolve()
    assert runtime_ledger.parent == fixture_root and runtime_ledger.suffix == '.json', 'Interaction copy must use the dedicated fictional directory'
    scope = json.loads(runtime_ledger.with_suffix('.scope.json').read_bytes())
    assert scope.get('purpose') == 'apollocost-stage2-fictional-interaction', 'Missing fictional interaction declaration'
    assert scope.get('regularLedgerSHA256') == hashlib.sha256(before).hexdigest(), 'Regular ledger changed since interaction preparation'
    replay = json.loads(runtime_ledger.read_bytes())
    baseline = json.loads(before)
    generated_ids = set(scope.get('generatedNativeAdjustmentIDs', []))
    new_accounts = set(scope.get('addedIDs', {}).get('accounts', []))
    claim_category_ids = set(scope.get('generatedClaimCategoryIDs', []))
    new_entry_ids = set(scope.get('addedIDs', {}).get('entries', []))
    group_receipt_ids = set(scope.get('generatedGroupReceiptIDs', []))
    new_category_ids = set(scope.get('addedIDs', {}).get('categories', []))
    def is_declared_group_receipt(record):
        allocations = record.get('reimbursementAllocations')
        if not isinstance(allocations, dict) or len(allocations) != 2:
            return False
        source_ids = set(allocations)
        sources = [x for x in replay['entries'] if x.get('id') in source_ids]
        batch = record.get('reimbursementBatchID')
        if (record.get('id') not in group_receipt_ids or record.get('id') not in new_entry_ids
                or len(sources) != 2 or not batch or record.get('sourceExpenseID') not in source_ids
                or record.get('kind') != 'income' or record.get('accountID') not in new_accounts
                or record.get('bookID') not in {b['id'] for b in baseline['books']}
                or record.get('currencyCode') != 'CNY'
                or not isinstance(record.get('note'), str)
                or (record['note'] != '' and not record['note'].startswith(('实验', '阶段二')))
                or record.get('categoryID') not in claim_category_ids
                or record.get('isReimbursable') is not False
                or record.get('reimbursementStatus') != 'none' or record.get('reimbursementAmountMinor') != 0):
            return False
        forbidden = ['originalAmountMinor', 'exchangeRate', 'relatedLoanAccountID', 'fromAccountID', 'toAccountID',
                     'feeMinor', 'feeAccountID', 'discountMinor', 'discountAccountID', 'tagIDs', 'splitLines',
                     'attachmentPaths', 'location', 'reimbursementAdjustmentReceiptID',
                     'excludeFromIncomeExpense', 'excludeFromBudget']
        if any(record.get(k) for k in forbidden):
            return False
        category = next((x for x in replay['categories'] if x.get('id') == record.get('categoryID')), None)
        if (category is None or category.get('id') not in new_category_ids
                or category.get('isReimbursementSystemCategory') is not True
                or category.get('name') != '报销收入' or category.get('kind') != 'income'
                or category.get('bookID') != record.get('bookID')):
            return False
        for source in sources:
            amount = source.get('amountMinor')
            if (source.get('id') not in new_entry_ids or source.get('kind') != 'expense'
                    or source.get('accountID') not in new_accounts or source.get('bookID') != record.get('bookID')
                    or source.get('currencyCode') != 'CNY' or type(amount) is not int or amount <= 0
                    or source.get('categoryID') not in new_category_ids
                    or not source.get('note', '').startswith(('实验', '阶段二'))
                    or source.get('isReimbursable') is not True or source.get('reimbursementStatus') != 'completed'
                    or source.get('reimbursementSettled') is not True or source.get('reimbursementAmountMinor') != amount
                    or source.get('reimbursementBatchID') != batch
                    or type(allocations.get(source['id'])) is not int or allocations.get(source['id']) < 0
                    or any(source.get(k) for k in forbidden + ['sourceExpenseID', 'reimbursementAllocations'])):
                return False
        total = sum(x['amountMinor'] for x in sources)
        if type(record.get('amountMinor')) is not int or not 0 < record['amountMinor'] <= 2**63 - 1 or total > 2**63 - 1:
            return False
        remaining = record['amountMinor']
        for offset, source in enumerate(sorted(sources, key=lambda x: (x.get('date', ''), x['id']))):
            expected = remaining if offset == len(sources) - 1 else min(remaining, source['amountMinor'])
            if allocations[source['id']] != expected:
                return False
            remaining -= expected
        differences = [x for x in replay['entries'] if x.get('reimbursementAdjustmentReceiptID') == record['id']]
        delta = record['amountMinor'] - total
        if delta == 0:
            if differences:
                return False
        else:
            if len(differences) != 1:
                return False
            difference = differences[0]
            try:
                receipt_date = datetime.fromisoformat(record['date'].replace('Z', '+00:00'))
                difference_date = datetime.fromisoformat(difference['date'].replace('Z', '+00:00'))
                if (difference_date - receipt_date).total_seconds() != 1:
                    return False
            except (KeyError, TypeError, ValueError, AttributeError):
                return False
            kind = 'income' if delta > 0 else 'expense'
            difference_category = next((x for x in replay['categories'] if x.get('id') == difference.get('categoryID')), None)
            if (difference.get('id') not in new_entry_ids or difference.get('kind') != kind
                    or type(difference.get('amountMinor')) is not int or difference['amountMinor'] != abs(delta)
                    or difference.get('bookID') != record['bookID'] or difference.get('accountID') != record['accountID']
                    or difference.get('currencyCode') != 'CNY' or not isinstance(difference.get('note'), str)
                    or (difference['note'] != '' and not difference['note'].startswith(('实验', '阶段二')))
                    or difference.get('isReimbursable') is not False or difference.get('reimbursementStatus') != 'none'
                    or difference.get('reimbursementAmountMinor') != 0
                    or any(difference.get(k) for k in [x for x in forbidden if x != 'reimbursementAdjustmentReceiptID'] + ['sourceExpenseID', 'reimbursementBatchID', 'reimbursementAllocations'])
                    or difference_category is None or difference_category.get('id') not in claim_category_ids
                    or difference_category['id'] not in new_category_ids
                    or difference_category.get('isReimbursementSystemCategory') is not True
                    or difference_category.get('bookID') != record['bookID'] or difference_category.get('kind') != kind
                    or difference_category.get('name') != ('报销收入' if kind == 'income' else '报销支出')
                    or (kind == 'income' and difference_category['id'] != record['categoryID'])):
                return False
        closure_ids = source_ids | {record['id']} | {x['id'] for x in differences}
        return not any(x.get('id') not in closure_ids and
                       (x.get('sourceExpenseID') in closure_ids or x.get('reimbursementAdjustmentReceiptID') in closure_ids
                        or x.get('reimbursementBatchID') == batch
                        or bool(set((x.get('reimbursementAllocations') or {}).keys()) & closure_ids))
                       for x in replay['entries'])
    def is_declared_claim_category(category):
        groups = [x for x in replay['entries'] if is_declared_group_receipt(x)]
        linked_group_rows = [x for x in replay['entries'] if x.get('categoryID') == category.get('id')]
        if (category.get('id') in claim_category_ids and category.get('id') in new_category_ids
                and category.get('isReimbursementSystemCategory') is True
                and category.get('bookID') in {b['id'] for b in baseline['books']}
                and category.get('kind') in ['income', 'expense']
                and category.get('name') == ('报销收入' if category['kind'] == 'income' else '报销支出')
                and groups and all(any(x['id'] == g['id'] or x.get('reimbursementAdjustmentReceiptID') == g['id'] for g in groups) for x in linked_group_rows)):
            return True
        expenses = {x['id'] for x in replay['entries'] if x.get('id') in new_entry_ids and x.get('kind') == 'expense' and x.get('accountID') in new_accounts and x.get('note', '').startswith(('实验', '阶段二'))}
        receipts = [x for x in replay['entries'] if x.get('id') in new_entry_ids and x.get('kind') == 'income' and x.get('sourceExpenseID') in expenses and not x.get('reimbursementAdjustmentReceiptID') and x.get('accountID') in new_accounts and ((not x.get('reimbursementAllocations') and x.get('note', '').startswith(('实验', '阶段二'))) or is_declared_group_receipt(x))]
        receipt_by_id = {x['id']: x for x in receipts}
        expense_by_id = {x['id']: x for x in replay['entries'] if x['id'] in expenses}
        def owned_overpaid_difference(record):
            receipt = receipt_by_id.get(record.get('reimbursementAdjustmentReceiptID'))
            if receipt is None:
                return False
            expense = expense_by_id[receipt['sourceExpenseID']]
            delta = receipt.get('amountMinor', 0) - expense.get('amountMinor', 0)
            return (record.get('id') in new_entry_ids and record.get('kind') == 'income'
                    and delta > 0 and record.get('amountMinor') == delta
                    and record.get('accountID') == receipt.get('accountID')
                    and record.get('bookID') == receipt.get('bookID') == category.get('bookID')
                    and record.get('categoryID') == receipt.get('categoryID') == category.get('id')
                    and record.get('currencyCode') == receipt.get('currencyCode') == expense.get('currencyCode') == 'CNY'
                    and record.get('note', '').startswith(('实验', '阶段二'))
                    and not any(record.get(k) for k in ['sourceExpenseID', 'originalAmountMinor', 'relatedLoanAccountID', 'fromAccountID', 'toAccountID', 'feeMinor', 'discountMinor', 'tagIDs', 'splitLines', 'reimbursementBatchID', 'reimbursementAllocations']))
        linked = [x for x in replay['entries'] if x.get('categoryID') == category.get('id')]
        return category.get('id') in claim_category_ids and category.get('name') == '报销收入' and category.get('kind') == 'income' and category.get('bookID') in {b['id'] for b in baseline['books']} and bool(receipts) and all(x in receipts or owned_overpaid_difference(x) for x in linked)
    def is_declared_native_adjustment(record):
        return record.get('id') in generated_ids and record.get('kind') == 'balanceAdjustment' and record.get('accountID') in new_accounts and record.get('currencyCode') in ['CNY', 'USD', 'HKD', 'GBP'] and record.get('note', '') == '' and not any(record.get(k) for k in ['fromAccountID', 'toAccountID', 'feeAccountID', 'discountAccountID', 'sourceExpenseID', 'relatedLoanAccountID', 'attachmentPaths', 'tagIDs', 'splitLines'])
    assert generated_ids <= set(scope.get('addedIDs', {}).get('entries', [])), 'Generated adjustment manifest references an original record'
    assert all(is_declared_native_adjustment(x) for x in replay['entries'] if x['id'] in generated_ids), 'Generated adjustment is not tied exclusively to a new fictional account'
    assert claim_category_ids <= set(scope.get('addedIDs', {}).get('categories', [])), 'Generated claim category manifest references an original category'
    assert group_receipt_ids <= new_entry_ids, 'Generated group receipt manifest references an original record'
    assert all(is_declared_group_receipt(x) for x in replay['entries'] if x['id'] in group_receipt_ids), 'Group receipt is not a valid settlement of two declared fictional sources'
    assert all(is_declared_claim_category(x) for x in replay['categories'] if x['id'] in claim_category_ids), 'Generated claim category is not exclusively fictional'
    for collection in ['books', 'entries', 'accounts', 'categories', 'tags']:
        original = {x['id']: x for x in baseline[collection]}
        current = {x['id']: x for x in replay[collection]}
        assert all(current.get(k) == v for k, v in original.items()), 'Interaction preparation changed a regular-ledger object'
        added = [x for x in replay[collection] if x['id'] not in original]
        assert {x['id'] for x in added} == set(scope.get('addedIDs', {}).get(collection, [])), 'Interaction identity manifest differs'
        assert all(x.get('name', x.get('note', '')).startswith(('实验', '阶段二')) or (collection == 'entries' and (is_declared_native_adjustment(x) or is_declared_group_receipt(x) or any(x.get('reimbursementAdjustmentReceiptID') == g['id'] and is_declared_group_receipt(g) for g in replay['entries'] if g['id'] in group_receipt_ids))) or (collection == 'categories' and is_declared_claim_category(x)) for x in added), 'Interaction addition lacks a fictional name'
    assert {x['id'] for x in replay['books']} == {x['id'] for x in baseline['books']}, 'Interaction introduced an unknown book'
if args.reference_fixture:
    runtime_ledger = args.reference_fixture.resolve(strict=True)
    reference_root = (project.parent/'stage2-work/reference-fixtures').resolve()
    assert runtime_ledger.parent == reference_root and runtime_ledger.suffix == '.json', 'Reference must be a dedicated synthetic fixture'
    scope = json.loads(runtime_ledger.with_suffix('.scope.json').read_bytes())
    reference_bytes = runtime_ledger.read_bytes()
    replay = json.loads(reference_bytes)
    assert scope.get('purpose') == 'apollocost-stage2-pure-visual-reference' and scope.get('onlyFictional') is True, 'Missing synthetic reference declaration'
    assert scope.get('regularLedgerSHA256') == hashlib.sha256(before).hexdigest(), 'Regular ledger changed since visual preparation'
    assert scope.get('fixtureSHA256') == hashlib.sha256(reference_bytes).hexdigest(), 'Reference changed; inspect it before reuse'
    assert replay.get('fixturePurpose') == scope['purpose'], 'Reference purpose differs'
    baseline = json.loads(before)
    assert {x['id'] for x in replay['books']} == {x['id'] for x in baseline['books']}, 'Reference introduced an undeclared book'
    assert {x['name'] for x in replay['books']} == {x['name'] for x in baseline['books']}, 'Reference book names differ from the fictional preview'
    book_id = next(x['id'] for x in replay['books'] if x['name'] == '实验iCost1024')
    expected_names = {'实验A20261024': 100000, '实验B20261024': 50000}
    assert len(replay['accounts']) == 2 and {x['name'] for x in replay['accounts']} == set(expected_names), 'Reference must use the two declared fictional cash accounts'
    assert all(x['kind'] == 'cash' and x['currencyCode'] == 'CNY' and x['bookID'] == book_id and x['openingBalanceMinor'] == expected_names[x['name']] and x.get('includesInAssets') is False for x in replay['accounts']), 'Reference cash configuration differs'
    assert {x['id']: x for x in replay['categories']} == {x['id']: x for x in baseline['categories']}, 'Reference must reuse the verified category catalog'
    assert len(replay['tags']) <= 1 and all(x['name'] == '遇见小面' and x['bookID'] == book_id for x in replay['tags']), 'Undeclared reference tags'
    allowed_notes = {'', '实验-转账优惠统计-20261101', '实验批改组合DG-20261115-支出', '实验单笔组合DK-20261115-支出', '实验组合优惠DN-20261115-支出'}
    account_ids = {x['id'] for x in replay['accounts']}
    named_account_ids = {x['name']: x['id'] for x in replay['accounts']}
    transfers = [x for x in replay['entries'] if x['kind'] == 'transfer']
    assert len(transfers) == 1, 'Reference requires the one observed synthetic transfer'
    transfer = transfers[0]
    assert transfer['fromAccountID'] == named_account_ids['实验A20261024'] and transfer['toAccountID'] == named_account_ids['实验B20261024'] and transfer['discountAccountID'] == transfer['toAccountID'] and transfer['amountMinor'] == 200 and transfer['discountMinor'] == 100, 'Reference transfer or discount recipient differs from observed A998/B503 baseline'
    assert 2 <= len(replay['entries']) <= 3, 'Unexpected reference record count'
    for entry in replay['entries']:
        assert entry['kind'] in ['expense', 'transfer'] and entry['bookID'] == book_id and entry['note'] in allowed_notes, 'Undeclared reference record'
        assert 0 <= entry['amountMinor'] <= 10000 and entry['currencyCode'] in ['CNY', 'USD'], 'Unexpected synthetic amount or currency'
        assert not any(entry.get(k) for k in ['location', 'sourceExpenseID', 'relatedLoanAccountID', 'reimbursementBatchID', 'reimbursementAllocations']), 'Reference must not contain private or linked data'
        endpoints = [entry.get(k) for k in ['accountID', 'fromAccountID', 'toAccountID', 'feeAccountID', 'discountAccountID']]
        endpoints += [x.get('accountID') for x in entry.get('splitLines', [])]
        assert all(x in account_ids for x in endpoints if x is not None), 'Reference uses an undeclared account'
        paths = entry.get('attachmentPaths', [])
        assert len(paths) <= 3 and len(paths) == len(set(paths)), 'Reference attachment count or identity differs'
        assert len(paths) <= 1 or entry['currencyCode'] == 'CNY', 'Multi-image visual sorting requires a plain CNY reference; foreign metadata guards remain unchanged'
    for collection in ['books', 'accounts', 'categories', 'entries', 'tags']:
        ids = [x['id'] for x in replay[collection]]
        assert len(ids) == len(set(ids)) and set(ids) == set(scope['ids'][collection]), 'Reference identity manifest differs'
    attachments = {path for x in replay['entries'] for path in x.get('attachmentPaths', [])}
    owned = scope.get('ownedAttachmentFiles', {})
    assert attachments == set(owned), 'Reference attachment manifest differs'
    for relative, expected_hash in owned.items():
        path = reference_root/relative
        assert path.resolve(strict=True).parent == reference_root/'attachments' and not path.is_symlink(), 'Reference image escapes its owned directory'
        assert expected_hash == 'a2b7c38512b2d3007ed0f9e96d0d484d1a6c5caadd3093ed2657147a3dc71e8c' and hashlib.sha256(path.read_bytes()).hexdigest() == expected_hash, 'Reference image is not the independent generated grid'
    if args.validate_only:
        assert ledger.read_bytes() == before
        print(json.dumps(dict(valid=True, reference=str(runtime_ledger), normal_ledger_unchanged=True), indent=2))
        raise SystemExit(0)
source = project/'.build/ApolloCost.app/Contents'
app.mkdir(parents=True, exist_ok=True)
target = app/'Contents'
if target.exists(): shutil.rmtree(target)
shutil.copytree(source, target)
info = plistlib.loads((target/'Info.plist').read_bytes())
info.update(CFBundleIdentifier='local.apollo.apollocost.stage1' if args.isolated_validation else 'local.apollo.apollocost.stage2', ApolloCostPreviewAppearance=args.appearance,
            ApolloCostPreviewWidth=args.width, ApolloCostPreviewHeight=args.height,
            ApolloCostPreviewLedger=str(runtime_ledger), ApolloCostPreviewDate=args.date)
if args.isolated_validation:
    info.update(CFBundleName='ApolloCost验证', CFBundleDisplayName='ApolloCost验证')
fixture = json.loads(before)
info['ApolloCostPreviewInitialBookID'] = next(b['id'] for b in fixture['books'] if b['name'] == '\u5b9e\u9a8ciCost1024')
(target/'Info.plist').write_bytes(plistlib.dumps(info))
subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True)
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
assert ledger.read_bytes() == before
receipt = dict(app=str(app), bundle_id=info['CFBundleIdentifier'], ledger_sha256=hashlib.sha256(before).hexdigest(),
               binary_sha256=hashlib.sha256((target/'MacOS/ApolloCost').read_bytes()).hexdigest(),
               preview_ledger=str(runtime_ledger), preview_fixture_replay=bool(args.visual_fixture), preview_interaction_fixture=bool(args.interaction_fixture), preview_appearance=args.appearance, preview_width=args.width, preview_height=args.height, preview_date=args.date,
               preview_reference_fixture=bool(args.reference_fixture),
               separate_validation_identity=bool(args.isolated_validation),
               stage1_runtime_modified=False, existing_stage2_ledger_preserved=True)
(project.parent/'stage2-work/deployment.json').write_text(json.dumps(receipt, indent=2)+'\n')
print(json.dumps(receipt, indent=2))
