"""Exercise disposable documents under real tab eviction and simulated memory pressure."""
import ctypes
import json
from pathlib import Path
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tab_memory import run

root = Path(sys.argv[1]).resolve()
library = ctypes.CDLL(str(root/'group.dylib'))
for version in sys.argv[2] if len(sys.argv)>2 else 'ADDA':
    with tempfile.TemporaryDirectory() as temp:
        files = []
        for index in range(3):
            doc = Path(temp) / f'large-{index}.md'
            doc.write_bytes(f'# Revision {index}\n\n'.encode()+Path('Fixtures/generated/C03.md').read_bytes())
            files.append(doc)
        result = run(root / f'app-{version}/LeafglideBench.app', files, library)
        print(json.dumps(dict(version=version, **result)), flush=True)
