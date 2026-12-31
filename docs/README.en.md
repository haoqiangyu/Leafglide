# Leafglide

**A Markdown reader for Mac with Quick Look in Finder.** Open local files or a whole folder without importing anything or creating an account.

[Website](https://leafglide.app/en/) · [Download for macOS](https://github.com/haoqiangyu/Leafglide/releases/latest) · [User guide](../Resources/Getting%20Started.md) · [Other languages](../README.md#languages)

## Install

Both options include the Finder extension and run on Apple silicon and Intel Macs with macOS 14 or later.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[Download the DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)**, open it and drag Leafglide to Applications.

Launch Leafglide, choose **Leafglide → Default app & Quick Look…** and enable Quick Look in System Settings. You can keep your editor as the default app.

## Read a project’s documentation

Select a Markdown file in Finder and press **Space** to preview it. To search a whole project, open its folder and press `⇧⌘F`. Results include file names and matching passages, grouped by file. Select a passage to jump to it.

![Stargazing notes](reading.png)

[Read the notes in the screenshot (Chinese)](山间观星笔记.md)

- **Navigate long documents.** Jump to a heading and press `⌘[` to return. Each tab remembers your place so you can pick up where you left off. Drag a tab to another window to move it there.
- **Preview links.** Hover for half a second to see the link text and destination. Click a Markdown link to read it in Leafglide. Open PDFs and images in their default apps or right-click to choose another app.
- **Check the source.** Press `⌘/` to switch between Markdown and the rendered page. Read highlighted code, footnotes, equations and Mermaid diagrams. Copy individual cells or entire tables.
- **Edit alongside the reader.** Leafglide opens files read-only. Press `⇧⌘E` to edit in your preferred app. When you save, Leafglide reloads the file and tries to return to the same passage.

> **Large files.** Leafglide loads UTF-8 files larger than 32 MiB in sections. You can search the whole document, browse its outline and copy all its text. Scroll positions are approximate. Quick Look renders equations and diagrams and falls back to source on failure or when over budget.

## Upgrade or migrate

- To upgrade, run `brew update` → `brew upgrade --cask leafglide`.
- To let Homebrew manage an identical copy installed from the DMG, run `brew install --cask --adopt haoqiangyu/tap/leafglide`.

## Build from source

Install Xcode, Node.js, npm and Python 3. The first build downloads the pinned [Swift](../Package.resolved) and [npm](../package-lock.json) dependencies.

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

The default build is signed locally. See [Building and testing](../CONTRIBUTING.md#building-and-testing) for universal builds and verification.

## Contribute

[Report an issue](https://github.com/haoqiangyu/Leafglide/issues) · [Help translate](../CONTRIBUTING.md) · [GPL-3.0-only](../LICENSE) · [Source and licensing](../COPYING.md) · [Third-party licenses](../Resources/ThirdParty.json)
