"""Compare optional intermediate builds with the final reader on narrow syntax changes."""
from pathlib import Path
import json
import sys
from run import FIX, invoke

root = Path(sys.argv[1])
cases = [('nested', 'before-nested', b'- outer\n  - inner'),
         ('alert', 'before-alert', b'> [!TIP]\n> read'),
         ('image', 'before-alert', b'![*nested*](abc.png)'),
         ('fallback', 'swift', b'- item\n  > quote')]
for name, version, tail in cases:
    path = root / f'tail-{name}.md'
    path.write_bytes((FIX/'C07.md').read_bytes()+b'\n\n'+tail)
    expected = invoke(root/'swift', 'check', path, 2)
    for binary in [version, 'new']:
        assert invoke(root/binary, 'check', path, 2) == expected
    for r in range(10):
        for v in ([version, 'new'] if r%2 == 0 else ['new', version]):
            for i, row in enumerate(invoke(root/v, 'core', path, 3)):
                if v == 'new':
                    assert row.get('swiftSections', 0) == int(name == 'fallback'), (name, row)
                print(json.dumps(dict(sample=name, version=v, batch=r, index=i, **row)), flush=True)
