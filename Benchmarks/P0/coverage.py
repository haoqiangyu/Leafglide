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
if 'quotes' in sys.argv[2:]:
    cases = [('quote-after', 'before-quote', b'- item\n  > quote'),
             ('quote-first', 'before-quote', b'7. > [!TIP]\n   > [word](link)\n   >\n   > next'),
             ('quote-reject', 'before-quote', b'- item\n  > # heading'),
             ('quote-many', 'before-quote', b'- [x] done\n  > **bold** [link](guide)\n- > first\n  >\n  > next\n\n' * 2000),
             ('control-list', 'before-quote', None),
             ('control-links', 'before-quote', None)]
for name, version, tail in cases:
    path = root / f'tail-{name}.md'
    if tail is None:
        path = FIX / ('S04.md' if name == 'control-list' else 'C07.md')
    elif name == 'quote-many':
        path.write_bytes(tail)
    else:
        path.write_bytes((FIX/'C07.md').read_bytes()+b'\n\n'+tail)
    # Keep the historical single-section fallback reproducible even after
    # ordinary quotes in lists become eligible for direct parsing.
    candidate = 'shipping' if version == 'before-quote' else 'new'
    if name == 'fallback':
        candidate = 'before-quote'
    expected = invoke(root/'swift', 'check', path, 2)
    for binary in [version, candidate]:
        assert invoke(root/binary, 'check', path, 2) == expected
    for r in range(10):
        for v in ([version, candidate] if r%2 == 0 else [candidate, version]):
            for i, row in enumerate(invoke(root/v, 'core', path, 3)):
                if name in ('quote-after', 'quote-first', 'quote-reject'):
                    assert row.get('swiftSections', 0) == int(v == version or name == 'quote-reject'), (name, row)
                elif name == 'quote-many':
                    fast = row.get('direct', 0) or row.get('sections', 0)
                    assert bool(fast) == (v == candidate), (name, row)
                elif v == candidate and not name.startswith('control-'):
                    assert row.get('swiftSections', 0) == int(name == 'fallback'), (name, row)
                print(json.dumps(dict(sample=name, version=v, batch=r, index=i, **row)), flush=True)
