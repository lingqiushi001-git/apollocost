"""Exercise synthetic-reference isolation guards without launching or deploying apps."""
import copy,hashlib,json,subprocess,sys,uuid
from pathlib import Path
project=Path(__file__).resolve().parents[1];work=project.parent/'stage2-work';root=work/'reference-fixtures';script=project/'scripts/prepare-stage2-preview.py'
protected=json.loads((work/'same-scale-DM-protected-files.json').read_text());info=Path('/private/tmp/apollocost-stage2/.build/ApolloCost.app/Contents/Info.plist');info_bytes=info.read_bytes();checks=0
common=[sys.executable,str(script),'--width','2560','--height','1325','--date','2026-11-15T20:00:00Z','--validate-only']
for name in ['baseline','discount-tag-image','split']:
 result=subprocess.run(common+['--reference-fixture',str(root/('same-scale-DM-'+name+'.json'))],capture_output=True,text=True)
 assert result.returncode==0,result.stderr;checks+=1
base_path=root/'same-scale-DM-discount-tag-image.json';base=json.loads(base_path.read_text());base_scope=json.loads(base_path.with_suffix('.scope.json').read_text())
for mode in ['digest','bank','location','account-endpoint','duplicate-id','tag-name','image-escape','discount-recipient','duplicate-attachment','too-many-attachments']:
 path=root/('guard-DM-'+uuid.uuid4().hex+'.json');scope_path=path.with_suffix('.scope.json');value=copy.deepcopy(base);scope=copy.deepcopy(base_scope)
 if mode=='bank':value['accounts'][0]['kind']='bank'
 elif mode=='location':value['entries'][-1]['location']={'latitude':'0','longitude':'0','label':'实验位置'}
 elif mode=='account-endpoint':value['entries'][-1]['accountID']=str(uuid.uuid4()).upper()
 elif mode=='duplicate-id':value['entries'][-1]['id']=value['entries'][0]['id'];scope['ids']['entries']=[x['id'] for x in value['entries']]
 elif mode=='tag-name':value['tags'][0]['name']='实验未声明标签'
 elif mode=='discount-recipient':
  transfer=next(x for x in value['entries'] if x['kind']=='transfer');transfer['discountAccountID']=transfer['fromAccountID']
 elif mode=='duplicate-attachment':value['entries'][-1]['attachmentPaths']*=2
 elif mode=='too-many-attachments':value['entries'][-1]['attachmentPaths']*=4
 elif mode=='image-escape':
  relative='../interaction-fixtures/assets/CT-fictional-grid.png';value['entries'][-1]['attachmentPaths']=[relative];scope['ownedAttachmentFiles']={relative:next(iter(scope['ownedAttachmentFiles'].values()))}
 else:value['entries'][-1]['note']='实验单笔组合DK-20261115-支出'
 data=json.dumps(value,ensure_ascii=False,indent=2).encode();path.write_bytes(data)
 if mode!='digest':scope['fixtureSHA256']=hashlib.sha256(data).hexdigest()
 scope_path.write_text(json.dumps(scope,ensure_ascii=False,indent=2))
 try:
  result=subprocess.run(common+['--reference-fixture',str(path)],capture_output=True,text=True)
  assert result.returncode!=0,'Invalid reference accepted: '+mode;checks+=1
 finally:path.unlink();scope_path.unlink()
result=subprocess.run(common+['--reference-fixture','/private/tmp/apollocost-stage2/local-data/ledger.json'],capture_output=True,text=True)
assert result.returncode!=0 and 'dedicated synthetic fixture' in result.stderr;checks+=1
result=subprocess.run([sys.executable,str(script),'--width','2560','--height','1325','--interaction-fixture',str(work/'interaction-fixtures/direct-book-split-DL.json')],capture_output=True,text=True)
assert result.returncode!=0 and 'dimensions outside' in result.stderr;checks+=1
assert info.read_bytes()==info_bytes
assert all(Path(p).exists() and hashlib.sha256(Path(p).read_bytes()).hexdigest()==sha for p,sha in protected.items());checks+=1
(work/'same-scale-DM-guard-checks.json').write_text(json.dumps({'checks':checks,'validReferences':3,'invalidReferenceCases':10,'normalAsReferenceRejected':True,'nativeInteractionBoundsPreserved':True,'normalAndNativeFilesUnchanged':len(protected),'appInfoUnchanged':True},indent=2))
print('PASS: '+str(checks)+' synthetic-reference isolation checks; '+str(len(protected))+' normal/native files and app configuration unchanged')
