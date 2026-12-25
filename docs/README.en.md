<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Read local Markdown on your Mac. Press Space in Finder for a quick preview.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Download for macOS</strong></a> ·
  <a href="../Resources/Getting%20Started.md">User guide</a> ·
  <a href="../README.md">Other languages</a>
</p>

![Leafglide showing stargazing notes with an outline, table and Swift code](reading.png)

Leafglide is a native, read-only Markdown reader for macOS 14 and later. One universal installer includes the reader and Finder Quick Look extension for Apple silicon and Intel Macs.

## Get started

1. Open the DMG, drag Leafglide to Applications and launch it there once.
2. Press **⌘O** to open files or **⇧⌘O** to browse a folder. Try the [stargazing notes from the screenshot](山间观星笔记.md).
3. Press **⌘,** and choose **General → Language**. Open **Help → User guide** for the guide in your chosen language.
4. Choose **Leafglide → Default app & Quick Look…** to set the app that opens Markdown files or enable Quick Look in System Settings. You can use either feature independently.

## Reading and navigation

- **Windows and tabs.** Press ⌘N for a new window or ⌘T for a new tab. Open folders in a new window or the current one and save your choice on this Mac. Without a folder open, Files lists the documents in this window.
- **Find your place.** Jump to a heading from the outline, search with **⌘F** and go back with **⌘[**. Each tab keeps its reading position.
- **Inspect the source.** Press **⌘/** to switch between Markdown and the rendered page. Read highlighted code, footnotes, equations and Mermaid diagrams. Scroll wide tables and copy cells or whole tables.
- **Edit externally.** Press **⇧⌘E** to open your editor. When you save, Leafglide reloads and tries to return to the same passage.
- **Keep files local.** No accounts or imports. Clear recent files and reading positions in settings.

The reader supports UTF-8 files up to 32 MiB. Very high line counts and deep nesting can exceed its complexity limits. Quick Look loads large files on demand and estimates scroll positions. Tables and code may look different at section boundaries. Equations and diagrams appear as source.

## Build from source

Install Xcode, Node.js, npm and Python 3. The first build downloads the pinned [Swift](../Package.resolved) and [npm](../package-lock.json) dependencies.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

The default build is signed locally for your Mac. To build for both architectures, verify the bundle and run the tests, use the following commands.

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## Feedback and license

To improve a translation or add a language, see [Contributing](../CONTRIBUTING.md).

Please include your macOS version, processor and steps to reproduce when [reporting issues](https://github.com/haoqiangyu/Leafglide/issues). Remove personal paths, credentials and private content from examples.

Leafglide is licensed under [GNU GPL v3.0 only](../LICENSE). See [source and license information](../COPYING.md) and [third-party licenses](../Resources/ThirdParty.json).
