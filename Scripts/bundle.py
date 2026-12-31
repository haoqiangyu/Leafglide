import pathlib,plistlib,sys,shutil
import notices
import localizations
files=pathlib.Path(sys.argv[1])/'Contents'
ext=files/'PlugIns'/'ReaderPreview.appex'/'Contents'
def save(where,obj):
    where.parent.mkdir(parents=True,exist_ok=True)
    where.write_bytes(plistlib.dumps(obj))
# Another app may supply the effective declaration for the common Markdown
# UTI with only md and markdown tags. Give the other two file suffixes
# independently discoverable imported types for Finder and Quick Look.
markdown = 'net.daringfireball.markdown'
imports = [dict(UTTypeIdentifier=markdown, UTTypeDescription='Markdown',
                UTTypeConformsTo=['public.plain-text'],
                UTTypeTagSpecification={'public.filename-extension':['md','markdown'],
                                        'public.mime-type':'text/markdown'})]
for suffix in ('mkd', 'mdown'):
    imports.append(dict(UTTypeIdentifier='app.leafglide.markdown.' + suffix, UTTypeDescription='Markdown',
                        UTTypeConformsTo=[markdown, 'public.plain-text'],
                        UTTypeTagSpecification={'public.filename-extension':[suffix]}))
types = [markdown, 'public.markdown'] + [entry['UTTypeIdentifier'] for entry in imports[1:]]
base=dict(LeafglideLanguages=localizations.registry,CFBundleDevelopmentRegion='en',CFBundleLocalizations=localizations.languages,CFBundleInfoDictionaryVersion='6.0',
    CFBundleShortVersionString='1.2.0', CFBundleVersion='8', LSMinimumSystemVersion='14.0',
    NSHumanReadableCopyright='© 2026 Leafglide')
bid='app.leafglide.reader'
save(files/'Info.plist',dict(base,CFBundleIdentifier=bid,CFBundleName='Leafglide',CFBundleExecutable='Leafglide',
    CFBundlePackageType='APPL',CFBundleIconFile='AppIcon',NSHighResolutionCapable=True,
    NSPrincipalClass='NSApplication',NSSupportsAutomaticGraphicsSwitching=True,
    CFBundleDocumentTypes=[dict(CFBundleTypeName='Markdown',CFBundleTypeRole='Viewer',LSHandlerRank='Alternate',LSItemContentTypes=types)],
    UTImportedTypeDeclarations=imports))
save(ext/'Info.plist',dict(base,CFBundleIdentifier=bid+'.preview',CFBundleName='ReaderPreview',
    CFBundleDisplayName='Leafglide Quick Look',CFBundlePackageType='XPC!',CFBundleExecutable='ReaderPreview',
    NSExtension=dict(NSExtensionPointIdentifier='com.apple.quicklook.preview',NSExtensionPrincipalClass='LeafglidePreview',
        NSExtensionAttributes=dict(QLSupportedContentTypes=types,QLSupportsSearchableItems=False,QLIsDataBasedPreview=False))))
sandbox={'com.apple.security.app-sandbox':True}
# WebKit's network subprocess requires the client entitlement even for an
# offline about:blank page. The renderer blocks navigation and external loads.
save(pathlib.Path('.build/Preview.entitlements'),dict(sandbox,**{
    'com.apple.security.files.user-selected.read-only':True, 'com.apple.security.network.client':True}))
save(pathlib.Path('.build/Leafglide.entitlements'),dict(sandbox,**{
    'com.apple.security.files.user-selected.read-write':True,
    'com.apple.security.network.client':True,'com.apple.security.files.bookmarks.app-scope':True}))
save(pathlib.Path('.build/Parser.entitlements'),{'com.apple.security.app-sandbox':True,'com.apple.security.inherit':True})
notices.install(files/'Resources', pathlib.Path(sys.argv[2]))
localizations.install(files, ext)
if (ext/'MacOS'/'ReaderPreview').exists():
    target = ext/'Resources'
    target.mkdir(exist_ok=True)
    shutil.copyfile(files/'Resources'/'mermaid.min.js', target/'mermaid.min.js')
    shutil.copytree(files/'Resources'/notices.bundle, target/notices.bundle)
