import re, sys
from pathlib import Path
text = Path(sys.argv[1]).read_text()
match = re.search(r'render_seconds=([0-9.]+) entries=72', text)
if not match:
    print('FAIL: missing 72-entry render measurement')
    raise SystemExit(1)
seconds = float(match.group(1))
if seconds >= 4.0:
    print(f'FAIL: 72-entry offscreen render {seconds:.3f}s exceeds diagnostic 4.000s threshold')
    raise SystemExit(1)
print(f'PASS: 72-entry offscreen render {seconds:.3f}s is below diagnostic 4.000s threshold')
