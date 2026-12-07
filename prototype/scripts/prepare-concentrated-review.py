"""Prepare the persistent, explicitly fictional review app; never overwrite review data."""
from pathlib import Path
from datetime import datetime, timezone
import hashlib
import json
import plistlib
import shutil
import subprocess
import tempfile

project = Path(__file__).resolve().parents[1]
base = project.parent
root = base / 'preview'
app = root / 'ApolloCost.app'
source = project / '.build/ApolloCost.app'
regular = Path('/private/tmp/apollocost-stage2/local-data/ledger.json')
expected = 'd4dc7d3358249c497d76bf4f2a94f9134a9beef0a8cea5b39e01c019d8153919'

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def payload(path):
    with tempfile.TemporaryDirectory(prefix='apollocost-review-code-') as temporary:
        copy = Path(temporary) / 'ApolloCost'
        shutil.copy2(path, copy)
        subprocess.run(['codesign', '--remove-signature', str(copy)], check=True, capture_output=True)
        return sha(copy)

commands = subprocess.check_output(['ps', '-axo', 'command='], text=True).splitlines()
assert not any(x.strip() in [str(app / 'Contents/MacOS/ApolloCost'),
                            '/private/tmp/apollocost-stage2/.build/ApolloCost.app/Contents/MacOS/ApolloCost']
               for x in commands), 'Quit both owned previews before preparing the review app'
before = regular.read_bytes()
assert hashlib.sha256(before).hexdigest() == expected, 'Regular fictional baseline changed'
document = json.loads(before)
assert len(document['entries']) == 11 and len(document['accounts']) == 2
assert {x['name'] for x in document['accounts']} == {'实验A20261024', '实验B20261024'}
assert all(not x.get('attachmentPaths') and not x.get('location') for x in document['entries'])
ledger = root / 'local-data/ledger.json'
if ledger.exists():
    assert ledger.read_bytes() == before, 'Existing review data differs; preserve it instead of replacing it'
else:
    ledger.parent.mkdir(parents=True, exist_ok=True)
    ledger.write_bytes(before)
if app.exists():
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    assert info.get('CFBundleIdentifier') == 'local.apollo.apollocost.stage2'
    assert info.get('ApolloCostPreviewLedger') == str(ledger)
    shutil.rmtree(app)
shutil.copytree(source, app)
info_path = app / 'Contents/Info.plist'
info = plistlib.loads(info_path.read_bytes())
info.update(CFBundleIdentifier='local.apollo.apollocost.stage2',
            ApolloCostPreviewLedger=str(ledger), ApolloCostPreviewAppearance='dark',
            ApolloCostPreviewWidth=1335.0, ApolloCostPreviewHeight=995.0,
            ApolloCostPreviewDate='2026-11-14T20:00:00Z')
for key in list(info):
    if key == 'ApolloCostLegacyLedger' or key.startswith('ApolloCostPreviewFixture') or key in [
        'ApolloCostPreviewInteractionFixture', 'ApolloCostPreviewReferenceFixture']:
        del info[key]
info_path.write_bytes(plistlib.dumps(info))
subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True)
subprocess.run(['codesign', '--verify', '--deep', '--strict', str(app)], check=True)
original_payload = payload(source / 'Contents/MacOS/ApolloCost')
review_payload = payload(app / 'Contents/MacOS/ApolloCost')
assert original_payload == review_payload
assert regular.read_bytes() == before and ledger.read_bytes() == before
receipt = dict(updatedAt=datetime.now(timezone.utc).isoformat(), state='built-native-check-next',
               app=str(app), ledger=str(ledger), ledgerSHA256=expected,
               codePayloadSHA256=review_payload, sameCodePayload=True,
               appBinarySHA256=sha(app / 'Contents/MacOS/ApolloCost'),
               ordinaryLedgerPreserved=True, entryCount=11, accountCount=2,
               stage1HistoricalTenFixturePreserved=True, noICloud=True,
               sourceSHA256={str(p.relative_to(project)): sha(p) for p in sorted((project / 'Sources').glob('*.swift'))})
(base / 'stage2-work/persistent-review-FF-manifest.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2))
print(json.dumps({key: receipt[key] for key in ['app', 'ledgerSHA256', 'sameCodePayload', 'entryCount', 'state']}, ensure_ascii=False, indent=2))
