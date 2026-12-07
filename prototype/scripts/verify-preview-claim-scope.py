"""Run the production claim-category deployment guard without deploying or launching apps."""
import ast
import copy
from datetime import datetime
from pathlib import Path

source = Path(__file__).with_name('prepare-stage2-preview.py')
tree = ast.parse(source.read_text())
functions = [n for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name in ['is_declared_claim_category', 'is_declared_group_receipt']]
assert len(functions) == 2
code = compile(ast.fix_missing_locations(ast.Module(body=copy.deepcopy(functions), type_ignores=[])), str(source), 'exec')
category = {'id': 'new-system-category', 'bookID': 'source-book', 'kind': 'income', 'name': '报销收入', 'isReimbursementSystemCategory': True}
parent = {'id': 'new-parent', 'bookID': 'source-book', 'kind': 'expense', 'amountMinor': 1000, 'accountID': 'new-a', 'currencyCode': 'CNY', 'note': '实验原支出'}
receipt = {'id': 'new-receipt', 'bookID': 'source-book', 'kind': 'income', 'amountMinor': 1200, 'accountID': 'new-b', 'sourceExpenseID': parent['id'], 'categoryID': category['id'], 'currencyCode': 'CNY', 'note': '实验报销到账'}
difference = {'id': 'new-difference', 'bookID': 'source-book', 'kind': 'income', 'amountMinor': 200, 'accountID': 'new-b', 'reimbursementAdjustmentReceiptID': receipt['id'], 'categoryID': category['id'], 'currencyCode': 'CNY', 'note': '实验差额收入'}
env = {'baseline': {'books': [{'id': 'source-book'}, {'id': 'target-book'}]},
       'new_entry_ids': {parent['id'], receipt['id'], difference['id']},
       'new_accounts': {'new-a', 'new-b'}, 'claim_category_ids': {category['id']},
       'group_receipt_ids': set(), 'new_category_ids': {category['id'], 'new-ordinary-category'}, 'datetime':datetime}
exec(code, env)
checks = 0

def evaluate(rows=None, item=None):
    env['replay'] = {'entries': copy.deepcopy(rows if rows is not None else [parent, receipt, difference])}
    return env['is_declared_claim_category'](copy.deepcopy(item if item is not None else category))

def check(value, label):
    global checks
    assert value, label
    checks += 1

check(evaluate(), 'fully owned overpaid closure accepted')
full_receipt = dict(receipt, amountMinor=1000)
check(evaluate([parent, full_receipt]), 'existing full receipt-only category accepted')
check(evaluate([parent, dict(receipt, amountMinor=800)]), 'existing underpaid receipt category accepted')
legacy_category = dict(category); legacy_category.pop('isReimbursementSystemCategory')
check(evaluate(item=legacy_category), 'explicit old fixture identity manifest remains compatible')
unused_target = dict(category, bookID='target-book')
check(evaluate([parent, receipt], unused_target), 'declared unused target category remains valid after reverse')

for key, value in [('amountMinor', 201), ('accountID', 'new-a'), ('accountID', 'old-account'),
                   ('bookID', 'other-book'), ('kind', 'expense'), ('currencyCode', 'USD'),
                   ('reimbursementAdjustmentReceiptID', 'unknown-receipt'), ('id', 'old-entry'),
                   ('note', 'not-declared-fictional'), ('sourceExpenseID', parent['id']),
                   ('originalAmountMinor', 20), ('relatedLoanAccountID', 'loan'),
                   ('splitLines', [{'amountMinor': 200}]), ('tagIDs', ['old-tag']),
                   ('reimbursementBatchID', 'group'), ('reimbursementAllocations', {'other': 200})]:
    check(not evaluate([parent, receipt, dict(difference, **{key: value})]), 'reject linked difference ' + key + ':' + str(value))
check(not evaluate([dict(parent, id='old-parent'), dict(receipt, sourceExpenseID='old-parent'), difference]), 'reject original parent outside new manifest')
check(not evaluate([dict(parent, accountID='old-account'), receipt, difference]), 'reject original source account outside new scope')
check(not evaluate([parent, dict(receipt, accountID='old-account'), difference]), 'reject original receipt endpoint outside new scope')
check(not evaluate([parent, receipt, dict(difference, reimbursementAdjustmentReceiptID=None)]), 'ordinary income cannot use generated-category exemption')
for key, value in [('id', 'old-category'), ('name', '真实分类'), ('kind', 'expense'), ('bookID', 'unknown-book')]:
    check(not evaluate(item=dict(category, **{key: value})), 'reject category outside declared scope: ' + key)

# New empty-note group receipts are accepted only as an explicitly declared,
# fully settled two-source closure. No app, process or regular ledger is touched.
first = dict(parent, id='group-first', categoryID='new-ordinary-category', isReimbursable=True,
             reimbursementStatus='completed', reimbursementSettled=True,
             reimbursementAmountMinor=1000, reimbursementBatchID='new-group')
second = dict(first, id='group-second', amountMinor=500, reimbursementAmountMinor=500, note='实验第二笔')
group = dict(receipt, id='group-receipt', sourceExpenseID=first['id'], amountMinor=1500, note='',
             isReimbursable=False, reimbursementStatus='none', reimbursementAmountMinor=0,
             reimbursementBatchID='new-group', reimbursementAllocations={first['id']:1000, second['id']:500})
env['new_entry_ids'] = {first['id'], second['id'], group['id']}
env['group_receipt_ids'] = {group['id']}

def evaluate_group(rows=None, item=None, system_category=None):
    env['replay'] = {'entries': copy.deepcopy(rows if rows is not None else [first, second, group]),
                     'categories': [copy.deepcopy(system_category if system_category is not None else category)]}
    return env['is_declared_group_receipt'](copy.deepcopy(item if item is not None else group))

check(evaluate_group(), 'declared empty-note full15 receipt for two new10/5 sources accepted')
check(env['is_declared_claim_category'](category), 'owned empty-note group supports only its declared system category')
for key, value in [('id','old-receipt'), ('amountMinor',1501), ('accountID','old-account'),
                   ('bookID','outside-book'), ('kind','expense'), ('currencyCode','USD'),
                   ('note','unowned remark'), ('sourceExpenseID','unknown-source'),
                   ('reimbursementBatchID',None), ('categoryID','old-category'),
                   ('isReimbursable',True), ('reimbursementStatus','completed'),
                   ('originalAmountMinor',100), ('feeMinor',1), ('discountMinor',1),
                   ('tagIDs',['old-tag']), ('splitLines',[{'amountMinor':1500}]),
                   ('attachmentPaths',['private-image']), ('location',{'latitude':1}),
                   ('reimbursementAdjustmentReceiptID','other-receipt'),
                   ('reimbursementAllocations',{first['id']:1500}),
                   ('reimbursementAllocations',{first['id']:999,second['id']:501})]:
    candidate = dict(group, **{key:value})
    check(not evaluate_group([first,second,candidate], candidate), 'reject group receipt ' + key)
for key, value in [('id','old-source'), ('accountID','old-account'), ('bookID','target-book'),
                   ('currencyCode','USD'), ('note','non-fictional'), ('amountMinor',1001),
                   ('categoryID','old-category'), ('isReimbursable',False),
                   ('reimbursementStatus','pending'), ('reimbursementSettled',False),
                   ('reimbursementAmountMinor',999), ('reimbursementBatchID','other-group'),
                   ('sourceExpenseID','old-parent'), ('tagIDs',['old-tag'])]:
    check(not evaluate_group([dict(first, **{key:value}),second,group]), 'reject group source ' + key)
for bad_category in [dict(category,isReimbursementSystemCategory=False),dict(category,bookID='target-book'),dict(category,name='ordinary')]:
    check(not evaluate_group(system_category=bad_category), 'reject undeclared system category role')
check(not evaluate_group([first,second,group,dict(difference,reimbursementAdjustmentReceiptID=group['id'])]), 'full group cannot carry an undeclared difference')
check(not evaluate_group([first,second,group,dict(receipt,sourceExpenseID=first['id'])]), 'group source cannot have an extra receipt')
env['group_receipt_ids'] = set()
check(not evaluate_group(), 'group receipt exemption requires explicit identity manifest')

# Execute the complete production validation block, stopping before deployment.
# This catches interactions between category exemptions and fictional row naming.
scope_block = next(n for n in tree.body if isinstance(n, ast.If)
                   and isinstance(n.test, ast.Attribute) and n.test.attr == 'interaction_fixture')
scope_start = next(i for i, n in enumerate(scope_block.body)
                   if isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)
                   and n.targets[0].id == 'generated_ids')
scope_code = compile(ast.fix_missing_locations(ast.Module(body=copy.deepcopy(scope_block.body[scope_start:]), type_ignores=[])), str(source), 'exec')
expense_category = dict(category, id='group-expense-category', kind='expense', name='报销支出')
ordinary_category = {'id':'new-ordinary-category', 'bookID':'source-book', 'kind':'expense', 'name':'实验餐饮'}
new_accounts = [{'id':'new-a', 'name':'实验账户A'}, {'id':'new-b', 'name':'实验账户B'}]
scope_baseline = {'books': [{'id':'source-book', 'name':'实验源账本'}, {'id':'target-book', 'name':'实验目标账本'}],
                  'entries':[], 'accounts':[], 'categories':[], 'tags':[]}

def edited_group(amount=1700, note='', book='source-book', account='new-b'):
    item = dict(group, amountMinor=amount, note=note, bookID=book, accountID=account,
                date='2026-11-13T09:00:00Z', reimbursementAllocations={first['id']:min(1000,amount), second['id']:max(0,amount-1000)})
    rows = [dict(first, bookID=book), dict(second, bookID=book), item]
    cats = [dict(ordinary_category, bookID=book), dict(category, bookID=book)]
    if amount != 1500:
        kind = 'income' if amount > 1500 else 'expense'
        cat = cats[-1] if kind == 'income' else dict(expense_category, bookID=book)
        if kind == 'expense': cats.append(cat)
        rows.append(dict(difference, id='group-difference', amountMinor=abs(amount-1500),
                         reimbursementAdjustmentReceiptID=group['id'], kind=kind, categoryID=cat['id'],
                         accountID=account, bookID=book, note=note, date='2026-11-13T09:00:01Z',
                         isReimbursable=False, reimbursementStatus='none', reimbursementAmountMinor=0))
    return dict(scope_baseline, entries=rows, accounts=copy.deepcopy(new_accounts), categories=cats)

def valid_scope(sample, declare=None):
    added = {key:[row['id'] for row in sample[key] if row['id'] not in {x['id'] for x in scope_baseline[key]}]
             for key in ['books','entries','accounts','categories','tags']}
    local = {'baseline':copy.deepcopy(scope_baseline), 'replay':copy.deepcopy(sample), 'datetime':datetime,
             'scope': {'addedIDs':added, 'generatedGroupReceiptIDs':[group['id']],
                       'generatedClaimCategoryIDs':[x['id'] for x in sample['categories'] if x.get('isReimbursementSystemCategory')]}}
    if declare: declare(local['scope'])
    try:
        exec(scope_code, local)
        return True
    except AssertionError:
        return False

for amount in [1500,1700,1300,500,1000]:
    for note in ['', '实验合并编辑BM-备注']:
        check(valid_scope(edited_group(amount,note)), f'full production accepts owned group {amount} with note={bool(note)}')
check(valid_scope(edited_group(1700,'实验跨账本',book='target-book',account='new-a')), 'full production accepts exact owned target closure')
reverse = edited_group(1700)
reverse['categories'].append(dict(expense_category, bookID='target-book'))
check(valid_scope(reverse), 'declared unused difference category after reverse remains permitted')
under_target = edited_group(1300, '实验BP收据备注', book='target-book')
under_target['entries'][-1]['note'] = '实验BP差额独立备注'
check(valid_scope(under_target), 'BP full production accepts migrated underpaid closure with independent notes')
under_reverse = edited_group(1300, '实验BP收据备注')
under_reverse['entries'][-1]['note'] = '实验BP差额独立备注'
for index, original in enumerate(list(under_reverse['categories'])):
    under_reverse['categories'].append(dict(original, id='target-copy-' + str(index), bookID='target-book'))
check(valid_scope(under_reverse), 'BP full production accepts underpaid reverse with unused owned copied categories')
for amount in [1300,1700]:
    for own_note in ['', '实验差额原备注']:
        sample = edited_group(amount,'实验收据新备注'); sample['entries'][-1]['note'] = own_note
        check(valid_scope(sample), f'BN production accepts independent declared difference note {amount} empty={not bool(own_note)}')
for key, value in [('id','original-difference'),('amountMinor',201),('kind','expense'),
                   ('accountID','new-a'),('bookID','target-book'),('currencyCode','USD'),
                   ('note','private text'),('date','2026-11-14T09:00:00Z'),
                   ('categoryID','new-ordinary-category'),('isReimbursable',True),
                   ('reimbursementStatus','completed'),('excludeFromIncomeExpense',True),
                   ('excludeFromBudget',True),('tagIDs',['outside-tag'])]:
    sample = edited_group(1700, '实验备注')
    sample['entries'][-1][key] = value
    declaration = (lambda s:s['addedIDs']['entries'].remove('original-difference')) if key == 'id' else None
    check(not valid_scope(sample,declaration), 'full production rejects edited difference '+key)
for amount in [0,-1,2**63]:
    check(not valid_scope(edited_group(amount)), 'full production rejects invalid receipt amount '+str(amount))
sample = edited_group(1700); sample['entries'].append(dict(sample['entries'][-1],id='extra-difference'))
check(not valid_scope(sample), 'full production rejects duplicated derived difference')
sample = edited_group(1700); sample['entries'][2]['reimbursementAllocations'] = {first['id']:1100,second['id']:600}
check(not valid_scope(sample), 'full production rejects noncanonical allocation even when sum matches')
sample = edited_group(1300); sample['categories'][-1]['isReimbursementSystemCategory'] = False
check(not valid_scope(sample), 'full production rejects an unmarked underpaid difference category')
sample = edited_group(1700); sample['entries'][0]['excludeFromBudget'] = True
check(not valid_scope(sample), 'full production rejects altered parent exclusion')
check(not valid_scope(edited_group(1700), lambda s:s.update(generatedGroupReceiptIDs=[])), 'empty-note group requires receipt identity declaration')
print(f'PASS: {checks} isolated production preview claim-scope guard checks; no deployment or process operation')
