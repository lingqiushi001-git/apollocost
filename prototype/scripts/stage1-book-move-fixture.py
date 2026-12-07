"""Reversible, strictly checked fictional fixture for the actual book-move UI."""
from pathlib import Path
import argparse,copy,hashlib,json,subprocess,uuid
from datetime import datetime
prototype=Path(__file__).resolve().parents[1];work=prototype.parent/'stage1-work'
ledger=Path('/private/tmp/apollocost-stage1/local-data/ledger.json')
active=work/'active-stage1-fixture.json';manifest=work/'book-move-ui-fixture.json'
parser=argparse.ArgumentParser();parser.add_argument('action',choices=['start','restore']);args=parser.parse_args()
process=subprocess.run(['ps','-axo','comm='],capture_output=True,text=True,check=True)
exe=Path('/private/tmp/apollocost-stage1/.build/ApolloCost.app/Contents/MacOS/ApolloCost').resolve()
assert all(Path(line.strip()).resolve()!=exe for line in process.stdout.splitlines() if line.strip()),'Quit the fixed preview with Computer Use first.'
basebytes=(work/'fixture-before-visual-baseline.json').read_bytes();base=json.loads(basebytes)
sha=lambda b:hashlib.sha256(b).hexdigest()
assert sha(basebytes)=='fb2447fe45a988c32a58c2bd715fb3dc6984084cb8fcc5270ff26d9d7b675111'
write=lambda p,d:p.write_text(json.dumps(d,ensure_ascii=False,indent=2))
if args.action=='start':
 assert ledger.read_bytes()==basebytes,'Only canonical ten-entry fixture may start.'
 assert json.loads(active.read_text())['mode']=='accounting'
 d=copy.deepcopy(base);book=copy.deepcopy(d['books'][0]);book.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL,'stage1-ui-move-target')).upper(),name='实验阶段一迁移目标',sortOrder=1)
 category=copy.deepcopy(next(c for c in d['categories'] if c['kind']=='expense' and c['name']=='服饰'));category.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL,'stage1-ui-move-category')).upper(),bookID=book['id'],name='损益',sortOrder=0);category.pop('parentID',None)
 entry=copy.deepcopy(next(e for e in d['entries'] if e['kind']=='expense' and e['category']=='服饰'));entry.update(id=str(uuid.uuid5(uuid.NAMESPACE_URL,'stage1-ui-move-entry')).upper(),note='stage1-book-move-ui-20261112',amountMinor=213,tagIDs=[],attachmentPaths=[],discountMinor=0,isReimbursable=False,reimbursementStatus='none',reimbursementAmountMinor=0);entry.pop('discountAccountID',None);entry.pop('sourceExpenseID',None)
 d['books'].append(book);d['categories'].append(category);d['entries'].append(entry)
 m={'active':True,'created_at':datetime.now().astimezone().isoformat(),'original_sha256':sha(basebytes),'book':book,'category':category,'entry':entry,'previous_active_manifest':json.loads(active.read_text())}
 write(manifest,m);tmp=ledger.with_suffix('.fixture-tmp');write(tmp,d);tmp.replace(ledger)
 write(active,{'mode':'book-move-ui','scope':'independent fictional temporary book and row; guarded restore','expected':{'entry_count':11,'a_balanceMinor':98237,'b_balanceMinor':50750},'original_sha256':sha(basebytes),'book_id':book['id'],'entry_id':entry['id']})
 print('Activated isolated 11-entry book-move fixture with one temporary target book.')
else:
 m=json.loads(manifest.read_text());assert m['active'],'No active book-move fixture.'
 d=json.loads(ledger.read_bytes());by=lambda xs:{x['id']:x for x in xs}
 assert d['schemaVersion'] in [5,6]
 assert by(d['books'])==by(base['books']+[m['book']])
 assert by(d['categories'])==by(base['categories']+[m['category']])
 assert d['tags']==base['tags']
 old=by(base['entries']);now=by(d['entries']);extra=set(now)-set(old);assert extra<= {m['entry']['id']}
 assert all(now.get(i)==e for i,e in old.items()),'Original entry changed; restore stopped.'
 if extra:
  e=copy.deepcopy(now[m['entry']['id']]);wanted=copy.deepcopy(m['entry'])
  for key in ['bookID','category','categoryID','updatedAt']:e.pop(key,None);wanted.pop(key,None)
  assert e==wanted,'Unexpected temporary entry mutation; restore stopped.'
 orig_accounts=by(base['accounts']);current_accounts=by(d['accounts']);assert set(orig_accounts)==set(current_accounts)
 account_id=m['entry']['accountID']
 for i,a in current_accounts.items():
  a=copy.deepcopy(a)
  if i==account_id:assert a.pop('sharedAcrossBooks',None) in [None,True]
  assert a==orig_accounts[i],'Unexpected account mutation; restore stopped.'
 permitted=set(base)|{'schemaVersion'};assert set(d)==permitted
 for key in set(base)-{'books','categories','tags','accounts','entries','schemaVersion'}:assert d[key]==base[key]
 tmp=ledger.with_suffix('.restore-tmp');tmp.write_bytes(basebytes);tmp.replace(ledger)
 write(active,m['previous_active_manifest']);m['active']=False;m['restored_at']=datetime.now().astimezone().isoformat();m['canonical_bytes_restored']=True;write(manifest,m)
 print('Verified all permitted differences; restored canonical ten entries byte-for-byte.')
