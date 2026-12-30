"""Verify the final, nested code signatures and sandbox privileges."""
from pathlib import Path
import notices
import localizations
import plistlib
import subprocess
import sys
import tempfile
import unicodedata

def require(ok, message):
    if not ok:
        raise SystemExit(message)

def signature(target):
    subprocess.run(['codesign','--verify','--strict',str(target)],check=True)
    result = subprocess.run(['codesign','--display','--entitlements','-','--xml',str(target)],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    return plistlib.loads(result.stdout)

def plist(path):
    return plistlib.loads(path.read_bytes())

def verify(app):
    files = app/'Contents'
    # Check directory entries, not just existence: APFS can resolve different
    # Unicode spellings to the same file while the signature seals one spelling.
    for path in files.rglob('*'):
        require(unicodedata.is_normalized('NFD', path.name),
                f'Finder may change a signed path during installation: {path.relative_to(app)}')
    parser = files/'MacOS/LeafglideParser'
    extension = files/'PlugIns/ReaderPreview.appex'
    notices.verify(files/'Resources')
    require(parser.is_file() and not parser.is_symlink(), 'Missing parser executable')
    for binary in (files/'MacOS/Leafglide', parser, extension/'Contents/MacOS/ReaderPreview'):
        payload = binary.read_bytes()
        require(b'/.build/' not in payload and b'/Sources/Leafglide/' not in payload,
                f'Local build paths found in {binary.name}')
        require(b'activateIgnoringOtherApps:' not in payload,
                f'Forced application activation found in {binary.name}')
        require(not any(token in payload for token in
                        (b'LEAF_ALLOW_FOREGROUND', b'LEAF_FOLDER_CYCLES', b'LEAF_BENCH', b'LEAF_VIEWPORT', b'LEAF_SHORT', b'LEAF_PACED',
                         b'LEAF_COMMANDS', b'LEAF_READONLY', b'LEAF_REVISION', b'LEAF_FRONT', b'LEAF_INLINE_GALLERY', b'LEAF_OBJECTS', b'LEAF_NOTES', b'LEAF_MODES',
                         b'LEAF_FIND_INPUT', b'LEAF_CONTINUITY', b'LEAF_LIFETIME', b'LEAF_OPEN_TEST', b'LEAF_JUMP', b'JUMP_FAIL', b'LEAF_STREAM', b'STREAM_FAIL', b'LEAF_RETURN_PAIR', b'LEAF_OPEN_COUNT', b'OPEN_DIAGNOSTIC', b'OPEN_RESULT', b'LIFETIME_ERROR', b'LEAF_PROFILE')),
                f'Benchmark controls found in {binary.name}')
    require(signature(parser) == {'com.apple.security.app-sandbox': True,
                                  'com.apple.security.inherit': True},
            'Parser must only inherit the parent sandbox')
    info = plist(files/'Info.plist')
    require(info.get('CFBundleIdentifier') == 'app.leafglide.reader', 'Unexpected app identifier')
    require(all(x.get('CFBundleTypeRole') == 'Viewer' for x in info['CFBundleDocumentTypes']),
            'Expected Viewer registration')
    ext = plist(extension/'Contents/Info.plist')
    require(ext['CFBundleIdentifier'] == 'app.leafglide.reader.preview', 'Unexpected preview identifier')
    for bundle in (info, ext):
        require(bundle.get('LeafglideLanguages') == localizations.registry, 'Incorrect language registry')
        require(bundle.get('CFBundleLocalizations') == localizations.languages, 'Incorrect supported languages')
        require(bundle['CFBundleShortVersionString'] == info['CFBundleShortVersionString'], 'Version mismatch')
    for preview, relative, data in localizations.resources():
        target = (extension / 'Contents' if preview else files) / 'Resources' / relative
        require(target.is_file() and target.read_bytes() == data, f'Incorrect localization: {target}')
    require(ext['CFBundleVersion'] == info['CFBundleVersion'], 'Extension build number mismatch')
    for target in (app,extension):
        flags = signature(target)
        require(flags.get('com.apple.security.app-sandbox'), 'Expected a sandbox')
        require(bool(flags.get('com.apple.security.files.user-selected.read-only')) == (target == extension),
                'Expected read-only access for Quick Look only')
        require(bool(flags.get('com.apple.security.files.user-selected.read-write')) == (target == app),
                'Expected user-selected write access for the reader only')
        require(not flags.get('com.apple.security.get-task-allow'), 'Debuggable build')
        require(flags.get('com.apple.security.network.client') is True and not flags.get('com.apple.security.network.server'),
                'Expected WebKit client entitlement only')
    resources = files / 'Resources'
    preview_assets = extension / 'Contents' / 'Resources'
    for asset in [Path('mermaid.min.js'), *(notices.fonts / name for name in notices.font_files)]:
        target = preview_assets / asset
        require(target.is_file() and not target.is_symlink() and target.read_bytes() == (resources / asset).read_bytes(),
                f'Incorrect offline preview resource: {asset}')
    for name in ('LICENSE', 'COPYING.md', 'Resources/Getting Started.md', 'Resources/使用指南.md'):
        require((resources / Path(name).name).read_bytes() == (Path(__file__).resolve().parents[1] / name).read_bytes(),
                f'Incorrect bundled file: {name}')
    require(not any(list(resources.glob(pattern)) for pattern in ('C[0-9]*.md', 'S[0-9]*.md',
                                                                   'Q[0-9]*.md', 'W[0-9]*.md', 'loop*.md')),
            'Benchmark corpus present in a user build')
    subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
    print('Verified reader, parser and preview signatures, document roles and entitlements')

def verify_install(dmg):
    with tempfile.TemporaryDirectory() as directory:
        mount = Path(directory) / 'volume'
        mount.mkdir()
        app = Path(directory) / 'Leafglide.app'
        subprocess.run(['hdiutil', 'attach', '-readonly', '-nobrowse', '-noautoopen',
                        '-mountpoint', mount, dmg], check=True)
        try:
            require((mount / 'Applications').readlink() == Path('/Applications'),
                    'Incorrect Applications shortcut')
            subprocess.run(['ditto', mount / 'Leafglide.app', app], check=True)
        finally:
            subprocess.run(['diskutil', 'eject', mount], check=True)
        verify(app)
        subprocess.run(['spctl', '--assess', '--type', 'execute', '--verbose=2', app], check=True)

if __name__ == '__main__':
    if sys.argv[1] == '--disk-image':
        verify_install(Path(sys.argv[2]))
    else:
        verify(Path(sys.argv[1]))
