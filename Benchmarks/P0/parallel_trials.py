import json
import os
from pathlib import Path
import sys
from run import FIX, invoke

root = Path(sys.argv[1])
for name in ['C07', 'C03']:
    path = FIX / (name + '.md')
    original = invoke(root / 'swift', 'check', path, 2)
    for width in [1, 2, 4]:
        os.environ['SECTION_LANES'] = str(width)
        assert invoke(root / 'parallel', 'check', path, 2) == original
    for batch in range(10 if name == 'C07' else 2):
        for width in ([1, 2, 4] if batch % 2 == 0 else [4, 2, 1]):
            os.environ['SECTION_LANES'] = str(width)
            for trial, row in enumerate(invoke(root / 'parallel', 'core', path, 3)):
                assert ('merge' in row) == (name == 'C07' and width > 1)
                print(json.dumps(dict(sample=name, version=width, batch=batch, trial=trial, **row)), flush=True)
