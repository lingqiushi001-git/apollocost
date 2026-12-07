"""Refresh evidence for the one known fictional preview; never read iCost data."""
from pathlib import Path
from datetime import datetime
import hashlib
import json
import shutil
import subprocess
import tempfile
import sys

project = Path(__file__).resolve().parents[1]
work = project.parent / 'stage1-work'
preview = Path('/private/tmp/apollocost-stage1')

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def payload_sha(path):
    # Re-signing the preview changes Mach-O signature bytes. Compare code payloads.
    with tempfile.TemporaryDirectory(prefix='apollocost-fingerprint-') as temporary:
        target = Path(temporary) / 'ApolloCost'
        shutil.copyfile(path, target)
        subprocess.run(['codesign', '--remove-signature', str(target)], check=True, capture_output=True)
        return sha(target)

candidate = project / '.build/ApolloCost.app/Contents/MacOS/ApolloCost'
fixed = preview / '.build/ApolloCost.app/Contents/MacOS/ApolloCost'
now = datetime.now().astimezone().isoformat()
build = {'updated_at': now, 'candidate_binary': str(candidate), 'candidate_sha256': sha(candidate),
         'fixed_preview_binary': str(fixed), 'fixed_preview_sha256': sha(fixed),
         'candidate_unsigned_sha256': payload_sha(candidate), 'fixed_unsigned_sha256': payload_sha(fixed),
         'reason': 'The fixed bundle keeps its own identity and signature; compare unsigned code payloads.'}
build['fixed_preview_updated_to_candidate'] = build['candidate_unsigned_sha256'] == build['fixed_unsigned_sha256']
build['source_sha256'] = {str(p.relative_to(project)): sha(p) for p in sorted((project / 'Sources').glob('*.swift'))}
if '--build-only' in sys.argv:
    build['preview_fixture_mode'] = json.loads((work / 'active-stage1-fixture.json').read_text())['mode']
    build['note'] = 'Build fingerprint only; ledger receipt was not refreshed. Deploy and runtime verification may still be pending.'
    (work / 'current-build.json').write_text(json.dumps(build, ensure_ascii=False, indent=2))
    print(json.dumps({'same_code_payload': build['fixed_preview_updated_to_candidate'], 'preview_fixture_mode': build['preview_fixture_mode'], 'ledger_receipt_refreshed': False}))
    sys.exit(0)

ledger = preview / 'local-data/ledger.json'
document = json.loads(ledger.read_text())
assert all(book['name'].startswith('实验') for book in document['books'])
baseline = json.loads((work / 'fixture-before-ui.json').read_text())
current = {entry['id']: entry for entry in document['entries']}
unchanged = all(current.get(entry['id']) == entry for entry in baseline['entries'])
verification = subprocess.run(['zsh', str(project / 'scripts/verify-stage1-fixture.sh'), str(ledger),
    str(work / 'fixture-before-ui.json'), str(work / 'authorized-ui-records.json')],
    check=True, capture_output=True, text=True)
actual = json.loads(verification.stdout)
receipt = {'updated_at': now, 'ledger_sha256': sha(ledger), 'baseline_unchanged': unchanged,
           'original_entry_count': len(baseline['entries']), 'entry_count': len(current),
           'new_records': [entry for entry in document['entries'] if entry['id'] not in {item['id'] for item in baseline['entries']}],
           'expected_netMinor': 149200, 'expected_expenseMinor': 1175, 'expected_incomeMinor': 375,
           'actual_store_results': actual,
           'note': 'Exact record sets and actual balances/statistics verified by LedgerStore on a disposable copy.'}
assert unchanged, 'An original fictional entry changed; investigate before continuing.'
(work / 'ui-ledger-receipt.json').write_text(json.dumps(receipt, ensure_ascii=False, indent=2))

manifest_path = project.parent / 'visual-baseline/reference-icon-manifest.json'
manifest = json.loads(manifest_path.read_text())
manifest['updated_at'] = now
manifest['icons'] = [{'name': p.name, 'sha256': sha(p), 'bytes': p.stat().st_size}
                     for p in sorted((project / 'Resources/ReferenceIcons').glob('*.png'))]
manifest['exported_count'] = len(manifest['icons'])
manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2))
(work / 'current-build.json').write_text(json.dumps(build, ensure_ascii=False, indent=2))
print(json.dumps({'same_code_payload': build['fixed_preview_updated_to_candidate'],
                  'original_entries_unchanged': unchanged, 'entry_count': len(current),
                  'resource_count': manifest['exported_count']}))
