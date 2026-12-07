"""Update the fixed fictional preview only after its process was quit with Computer Use."""
from pathlib import Path
import argparse, hashlib, json, plistlib, shutil, subprocess
from datetime import datetime
parser = argparse.ArgumentParser()
parser.add_argument('--appearance', choices=['system', 'light', 'dark'], default='system')
parser.add_argument('--size', choices=['default', 'small'], default='default')
parser.add_argument('--reference-date', help='YYYY-MM-DD, visual preview clock only; does not change system time')
args = parser.parse_args()
if args.reference_date:
    datetime.strptime(args.reference_date, '%Y-%m-%d')
prototype = Path(__file__).resolve().parents[1]
source = prototype / '.build/ApolloCost.app/Contents'
destination = Path('/private/tmp/apollocost-stage1/.build/ApolloCost.app/Contents')
processes = subprocess.run(['ps', '-axo', 'pid=,comm='], capture_output=True, text=True)
if processes.returncode != 0 or not processes.stdout.strip():
    raise SystemExit('Could not verify preview process state; update stopped before copying.')
executable = (destination / 'MacOS/ApolloCost').resolve()
for line in processes.stdout.splitlines():
    fields = line.strip().split(None, 1)
    if len(fields) != 2:
        raise SystemExit('Incomplete process metadata; update stopped before copying.')
    if Path(fields[1]).resolve() == executable:
        raise SystemExit('Preview is still running; close it with Computer Use before updating. Nothing was copied.')
ledger = destination.parents[2] / 'local-data/ledger.json'
if not ledger.is_file():
    raise SystemExit('Missing known fictional fixture; no ledger was created or replaced.')
original = ledger.read_bytes()
document = json.loads(original)
if not all(book['name'].startswith('实验') for book in document['books']):
    raise SystemExit('Preview fixture identity mismatch; update stopped.')
for name in ['MacOS', 'Resources']:
    target = destination / name
    if target.exists():
        shutil.rmtree(target)
    shutil.copytree(source / name, target)
info = plistlib.loads((source / 'Info.plist').read_bytes())
info['CFBundleIdentifier'] = 'local.apollo.apollocost.stage1'
if args.appearance != 'system':
    info['ApolloCostPreviewAppearance'] = args.appearance
info['ApolloCostPreviewWidth'] = 980.0 if args.size == 'small' else 1335.0
info['ApolloCostPreviewHeight'] = 680.0 if args.size == 'small' else 995.0
if args.reference_date:
    info['ApolloCostPreviewDate'] = args.reference_date + 'T20:00:00Z'
(destination / 'Info.plist').write_bytes(plistlib.dumps(info))
subprocess.run(['codesign','--force','--sign','-',str(destination.parent)],check=True)
subprocess.run(['codesign','--verify','--deep','--strict',str(destination.parent)],check=True)
assert ledger.read_bytes() == original, 'Preview ledger changed unexpectedly'
print('Updated fixed preview; ledger unchanged; binary SHA256:',hashlib.sha256((destination/'MacOS/ApolloCost').read_bytes()).hexdigest())
