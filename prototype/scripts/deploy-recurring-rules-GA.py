"""Deploy only the declared synthetic GA fixture to the validation identity."""
from pathlib import Path
import hashlib
import json
import plistlib
import shutil
import subprocess

prototype = Path(__file__).resolve().parents[1]
base = prototype.parent
evidence = base / 'stage3-work'
scope = json.loads((evidence / 'GA-native-fixture.json').read_bytes())
root = Path(scope['root']).resolve(strict=True)
assert scope['onlyFictional'] is True
assert root == (base / 'stage2-work/visual-fixtures/recurring-rules-GA').resolve(strict=True)
for relative, digest in scope['before'].items():
    path = root / relative
    assert not path.is_symlink() and path.is_file()
    assert hashlib.sha256(path.read_bytes()).hexdigest() == digest
document = json.loads((root / 'ledger.json').read_bytes())
assert len(document['books']) == 5 and len(document['accounts']) == 4 and len(document['entries']) == 12
sentinel = scope['legacyTokyoSentinel']
assert len(document.get('recurringPlans', [])) == 1
plan = document['recurringPlans'][0]
assert plan['id'] == sentinel['id'] and plan['timeZoneIdentifier'] == 'Asia/Tokyo'
assert plan['startAt'] == sentinel['persistedStartAt']
assert 'rule' not in plan and 'isUnlimited' not in plan and document['schemaVersion'] == 14
log = (evidence / 'GA-integration-build-attempt3.log').read_text()
assert 'Built: ' in log and 'error:' not in log
app = Path('/private/tmp/apollocost-stage2/.build/ApolloCost-Validation.app')
processes = subprocess.run(['ps', '-axo', 'comm='], capture_output=True, text=True, check=True).stdout
assert str(app / 'Contents/MacOS/ApolloCost') not in processes
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'local.apollo.apollocost.stage1'
info.pop('ApolloCostLegacyLedger', None)
info['ApolloCostPreviewLedger'] = str(root / 'ledger.json')
info['ApolloCostPreviewWidth'] = 1335.0
info['ApolloCostPreviewHeight'] = 995.0
info['ApolloCostPreviewAppearance'] = 'dark'
info['ApolloCostPreviewDate'] = '2026-11-16T20:00:00Z'
info['ApolloCostPreviewInitialBookID'] = next(book['id'] for book in document['books'] if book['name'] == '实验iCost1024')
shutil.rmtree(app / 'Contents')
shutil.copytree(prototype / '.build/ApolloCost.app/Contents', app / 'Contents')
(app / 'Contents/Info.plist').write_bytes(plistlib.dumps(info))
subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True, capture_output=True)
result = dict(onlyValidationIdentity=True, onlyFictional=True,
              ledger=str(root / 'ledger.json'), initialClock=info['ApolloCostPreviewDate'],
              binarySHA256=hashlib.sha256((app / 'Contents/MacOS/ApolloCost').read_bytes()).hexdigest())
(evidence / 'GA-native-deployment.json').write_text(json.dumps(result, indent=2))
print(json.dumps(result))
