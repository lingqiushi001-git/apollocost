"""Deploy the declared fictional first-launch scenario to the validation identity."""
from pathlib import Path
import hashlib
import json
import plistlib
import shutil
import subprocess

project = Path(__file__).resolve().parents[1]
base = project.parent
receipt_dir = base / 'stage3-work'
scope = json.loads((receipt_dir / 'first-migration-FY-fixture.json').read_bytes())
fixture_root = (base / 'stage2-work/visual-fixtures/first-migration-FY').resolve(strict=True)
source = Path(scope['sourceLedger']).resolve(strict=True)
target = Path(scope['targetLedger'])
assert scope['onlyFictional'] is True
assert source == fixture_root / 'legacy/ledger.json'
assert target == fixture_root / 'installed/ledger.json'
assert not target.parent.exists(), 'First-launch target must still be absent'
for relative, digest in scope['sourceFiles'].items():
    path = source.parent / relative
    assert not path.is_symlink() and path.is_file()
    assert hashlib.sha256(path.read_bytes()).hexdigest() == digest
ledger = json.loads(source.read_bytes())
assert len(ledger['books']) == 5 and len(ledger['accounts']) == 3 and len(ledger['entries']) == 12
app = Path('/private/tmp/apollocost-stage2/.build/ApolloCost-Validation.app')
processes = subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True, check=True).stdout
assert not any(line.strip().split(None, 1)[-1] == str(app / 'Contents/MacOS/ApolloCost')
               for line in processes.splitlines())
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'local.apollo.apollocost.stage1'
staged = app / 'Contents-FY-staging'
assert not staged.exists()
build_log = (receipt_dir / 'FY-integration-build-attempt1.log').read_text()
assert 'Built: ' in build_log and 'error:' not in build_log
shutil.copytree(project / '.build/ApolloCost.app/Contents', staged)
info['ApolloCostPreviewLedger'] = str(target)
info['ApolloCostLegacyLedger'] = str(source)
(staged / 'Info.plist').write_bytes(plistlib.dumps(info))
shutil.rmtree(app / 'Contents')
staged.rename(app / 'Contents')
subprocess.run(['codesign', '--force', '--sign', '-', str(app)], check=True, capture_output=True)
result = dict(app=str(app), validationIdentityOnly=True,
              sourceLedger=str(source), targetLedger=str(target),
              targetAbsentBeforeLaunch=True, sourceFilesExact=True,
              binarySHA256=hashlib.sha256((app / 'Contents/MacOS/ApolloCost').read_bytes()).hexdigest(),
              usesApplicationSupport=False, userPreviewModified=False)
(receipt_dir / 'FY-first-launch-deployment.json').write_text(json.dumps(result, indent=2))
print(json.dumps(result))
