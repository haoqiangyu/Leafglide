"""Prepare and check Leafglide translations without Xcode or third-party packages."""
import argparse
import json
from pathlib import Path
import plistlib
import re
import unicodedata

root = Path(__file__).resolve().parents[1]
manifest = root / 'Resources/Languages.json'
registry = json.loads(manifest.read_bytes())
languages = [entry['code'] for entry in registry]
builtins = {'en': 'Quick Look', 'zh-Hans': '快速查看'}
code_pattern = re.compile(r'[a-z]{2,3}(?:-[A-Z][a-z]{3})?')


def validate_registry():
    ids = {entry['code']: entry['id'] for entry in registry}
    if len(ids) != len(registry) or len(set(ids.values())) != len(ids):
        raise ValueError('Duplicate language code or preference ID in Resources/Languages.json')
    if ids.get('zh-Hans') != 1 or ids.get('en') != 2:
        raise ValueError('The built-in language IDs must stay unchanged')
    for item in registry:
        if (not code_pattern.fullmatch(item['code']) or not item['name'].strip()
                or type(item['id']) is not int or item['id'] <= 0):
            raise ValueError(f'Invalid language entry: {item}')


def unique_keys(pairs):
    table = {}
    for key, value in pairs:
        if key in table:
            raise ValueError(f'Duplicate translation key: {key!r}')
        table[key] = value
    return table


# English literals paired with Chinese defaults, including singular/plural choices.
pair = re.compile(r'"[^"\n]*[\u4e00-\u9fff][^"\n]*"\s*,\s*(?:[\w.]+ == 1 \? )?'
                  r'"([^"\n]*)"(?:\s*:\s*"([^"\n]*)")?')


def templates(module):
    keys = {}
    for path in sorted((root / 'Sources' / module).glob('*.swift')):
        if 'Benchmark' in path.name or 'Probe' in path.name:
            continue
        for match in pair.finditer(path.read_text(encoding='utf-8')):
            for literal in filter(None, match.groups()):
                slots = iter(range(100))
                keys[re.sub(r'\\\([^()]*\)', lambda _: '{%d}' % next(slots), literal)] = None
    return keys


def all_keys():
    return (templates('Leafglide') | templates('ReaderCore')
            | templates('ReaderPreview') | templates('ReaderRendering')).keys()


def catalog(code, keys):
    path = root / 'Resources' / (code + '.lproj') / 'Leafglide.json'
    raw = path.read_bytes()
    try:
        table = json.loads(raw, object_pairs_hook=unique_keys)
    except ValueError as error:
        raise ValueError(f'{path}: {error}') from error
    shortcuts = re.compile(r'[⇧⌥⌘⌃]+[A-Z/\[\]]')
    slots = re.compile(r'\{\d+\}')
    errors = []
    if not isinstance(table, dict):
        raise ValueError(f'{path}: expected a JSON object')
    if keys - table.keys():
        errors.append(f'Missing {len(keys - table.keys())} keys. Run python3 Scripts/localizations.py sync {code}')
    for key, value in table.items():
        if key not in keys:
            errors.append(f'Obsolete key: {key!r}')
        elif not isinstance(value, str) or not value.strip():
            errors.append(f'Empty translation: {key!r}')
        elif sorted(slots.findall(key)) != sorted(slots.findall(value)):
            errors.append(f'Changed placeholders: {key!r}')
        elif sorted(shortcuts.findall(key)) != sorted(shortcuts.findall(value)):
            errors.append(f'Changed shortcut: {key!r}')
    if errors:
        raise ValueError(f'{path}: {len(errors)} issues\n' + '\n'.join(errors[:10]))
    return raw, table


def resources(only=None):
    validate_registry()
    preview = templates('ReaderPreview')
    keys = all_keys()
    quick_look = builtins.copy()
    for code in languages:
        if code in builtins or (only and code != only):
            continue
        folder = Path(code + '.lproj')
        source = root / 'Resources' / folder
        raw, table = catalog(code, keys)
        quick_look[code] = table['Quick Look']
        # Finder decomposes filenames when copying from the DMG. Sign the
        # same spelling it will install, while keeping the localized title.
        name = unicodedata.normalize('NFD', table['User guide']) + '.md'
        if Path(name).name != name:
            raise ValueError(f'{code} invalid guide name')
        yield False, folder / name, (source / 'Guide.md').read_bytes()
        yield False, folder / 'Leafglide.json', raw
        # Finder needs only the messages used by the extension, never the manual.
        subset = {key: table[key] for key in sorted(preview)}
        yield True, folder / 'Leafglide.json', json.dumps(subset, ensure_ascii=False).encode()

    for code, title in quick_look.items():
        display = {'CFBundleDisplayName': f'Leafglide {title}'}
        yield True, Path(code + '.lproj') / 'InfoPlist.strings', plistlib.dumps(display, fmt=plistlib.FMT_BINARY)


def install(reader, extension):
    for preview, path, data in resources():
        target = (extension if preview else reader) / 'Resources' / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)


def readme_index():
    links = []
    for entry in registry:
        code, name = entry['code'], entry['name']
        links.append(f'**{name}**' if code == 'zh-Hans' else f'[{name}](docs/README.{code}.md)')
    rows = [' · '.join(links[i:i+7]) for i in range(0, len(links), 7)]
    path = root / 'README.md'
    text = path.read_text(encoding='utf-8')
    begin, end = '<!-- languages -->', '<!-- /languages -->'
    left, rest = text.split(begin)
    _, right = rest.split(end)
    return left + begin + '\n\n' + '<br>\n'.join(rows) + '\n\n' + end + right


def write_catalog(path, table):
    path.write_text(json.dumps(table, ensure_ascii=False, indent=2) + '\n', encoding='utf-8')


def add(code, name):
    folder = root / 'Resources' / (code + '.lproj')
    readme = root / 'docs' / f'README.{code}.md'
    if not code_pattern.fullmatch(code) or not name.strip():
        raise ValueError('Use a language code such as pl or zh-Hant and a native name')
    if code in languages or folder.exists() or readme.exists():
        raise ValueError(f'{code} already exists. Use sync to add missing keys.')
    registry.append(dict(id=max(entry['id'] for entry in registry) + 1, code=code, name=name))
    validate_registry()
    index = readme_index()
    template = (root / 'docs/README.en.md').read_text(encoding='utf-8')
    guide = (root / 'Resources/Getting Started.md').read_text(encoding='utf-8')
    folder.mkdir()
    write_catalog(folder / 'Leafglide.json', dict.fromkeys(all_keys(), ''))
    (folder / 'Guide.md').write_text(guide, encoding='utf-8')
    readme.write_text(template.replace('Getting%20Started.md', code + '.lproj/Guide.md'), encoding='utf-8')
    entries = ',\n'.join('  ' + json.dumps(item, ensure_ascii=False) for item in registry)
    manifest.write_text('[\n' + entries + '\n]\n', encoding='utf-8')
    (root / 'README.md').write_text(index, encoding='utf-8')
    print(f'Translate Resources/{folder.name}/Leafglide.json, Guide.md and docs/{readme.name}.')


def sync(only):
    keys = all_keys()
    for code in languages:
        if code in builtins or (only and code != only):
            continue
        path = root / 'Resources' / (code + '.lproj') / 'Leafglide.json'
        table = json.loads(path.read_bytes(), object_pairs_hook=unique_keys)
        missing = [key for key in keys if key not in table]
        if missing:
            table.update(dict.fromkeys(missing, ''))
            write_catalog(path, table)
            print(f'{code}: added {len(missing)} blank entries')
        for key in table.keys() - keys:
            print(f'{code}: obsolete key, review before removing: {key!r}')
    index = readme_index()
    path = root / 'README.md'
    if path.read_text(encoding='utf-8') != index:
        path.write_text(index, encoding='utf-8')


def check(only):
    if readme_index() != (root / 'README.md').read_text(encoding='utf-8'):
        raise ValueError('Run sync to update the README language links')
    for _, path, data in resources(only):
        if not unicodedata.is_normalized('NFD', str(path)):
            raise ValueError(f'Finder may rename a signed resource: {path}')
        if not data.strip():
            raise ValueError(f'Empty resource: {path}')
    english = (root / 'docs/README.en.md').read_text(encoding='utf-8')
    original = (root / 'Resources/Getting Started.md').read_bytes()
    for code in languages:
        if only and code != only:
            continue
        if code == 'zh-Hans':
            if not (root / 'Resources/使用指南.md').read_bytes().strip():
                raise ValueError('Empty Chinese guide')
            continue
        readme = (root / 'docs' / f'README.{code}.md').read_text(encoding='utf-8')
        guide = 'Getting%20Started.md' if code == 'en' else f'{code}.lproj/Guide.md'
        if f'../Resources/{guide}' not in readme or '../README.md' not in readme:
            raise ValueError(f'{code}: link the translated guide and language index in the README')
        if code == 'en':
            continue
        if readme == english.replace('Getting%20Started.md', guide):
            raise ValueError(f'{code}: translate the README template')
        if (root / 'Resources' / guide).read_bytes() == original:
            raise ValueError(f'{code}: translate the guide template')
    print(f'Checked strings, placeholders, shortcuts, guides and links for {only or str(len(languages)) + " languages"}.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command')
    new = commands.add_parser('add', help='create an empty catalog and English documentation templates')
    new.add_argument('code')
    new.add_argument('name', help='language name in its own language')
    for command, help_text in [('sync', 'append missing keys without removing translations'),
                               ('check', 'validate translations and documentation (default)')]:
        commands.add_parser(command, help=help_text).add_argument('code', nargs='?', choices=languages)
    args = parser.parse_args()
    try:
        validate_registry()
        if args.command == 'add':
            add(args.code, args.name)
        elif args.command == 'sync':
            sync(args.code)
        else:
            check(getattr(args, 'code', None))
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
