# Leafglide

**Mac 上的 Markdown 阅读器，带访达快速查看扩展。** 直接打开本地文件或整个文件夹，无需导入，也不用注册账号。

[官网与在线预览](https://leafglide.app/) · [下载 macOS 通用版](https://github.com/haoqiangyu/Leafglide/releases/latest) · [使用指南](Resources/使用指南.md) · [English](docs/README.en.md) · [其他语言](#languages)

## 安装

支持 macOS 14 及以上版本，适用于 Apple 芯片和 Intel Mac。两种安装方式都包含快速查看扩展。

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[下载 DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)**，打开后将 Leafglide 拖到「应用程序」文件夹。

首次启动后，选择「Leafglide → 默认应用与快速查看…」，在系统设置中启用快速查看。你可以保留原来的默认编辑器。

## 阅读项目文档

在访达里选中一份 Markdown，按空格就能预览。要查一整套项目文档，打开文件夹，按 `⇧⌘F` 搜索文件名和正文。结果按文件分组，点一段文字就能跳到原文。

![山间观星笔记](docs/reading.png)

[打开图中的《山间观星笔记》](docs/山间观星笔记.md)

- **读长文**　从目录跳转到章节，按 `⌘[` 回到之前的位置。每个标签页单独记住阅读进度，下次打开还能接着读。你也可以将标签页拖到另一个窗口。
- **查看链接**　将指针停在链接上半秒，查看链接文字和目标地址。点按本地 Markdown 链接可直接阅读，PDF、图片等附件用默认应用打开，右键可选择其他应用。
- **看技术细节**　按 `⌘/` 在排版和源码间切换。正文支持代码高亮、脚注、公式和 Mermaid 图表，表格可以按单元格或整表复制。
- **边写边看**　Leafglide 以只读方式打开文件。按 `⇧⌘E` 交给常用编辑器修改，保存后阅读器会重新加载并尝试回到原来的段落。

> **大文件**　Leafglide 按需分段读取超过 32 MiB 的 UTF-8 文档。分段阅读支持全文查找、目录导航和整篇复制，滚动位置为估算值。快速查看会渲染公式和 Mermaid 图表，失败或超限时显示源码。

## 更新与迁移

- 通过 Homebrew 更新，依次运行 `brew update` → `brew upgrade --cask leafglide`。
- 如果已从 DMG 安装了完全相同的应用，可运行 `brew install --cask --adopt haoqiangyu/tap/leafglide` 让 Homebrew 接管。

## 从源码构建

需要完整版 Xcode、Node.js、npm 和 Python 3。首次构建会下载 [Swift 依赖](Package.resolved) 和 [npm 依赖](package-lock.json)。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

默认构建在本机签名。通用版构建、验证与测试见[开发说明](CONTRIBUTING.md#构建与测试)。

## 参与项目

[反馈问题](https://github.com/haoqiangyu/Leafglide/issues) · [参与翻译](CONTRIBUTING.md#参与翻译) · [GPL-3.0-only](LICENSE) · [源码与授权](COPYING.md) · [第三方许可](Resources/ThirdParty.json)

## Languages

<!-- languages -->

**简体中文** · [繁體中文](docs/README.zh-Hant.md) · [English](docs/README.en.md) · [Bahasa Indonesia](docs/README.id.md) · [Dansk](docs/README.da.md) · [Deutsch](docs/README.de.md) · [Español](docs/README.es.md) · [Français](docs/README.fr.md) · [Italiano](docs/README.it.md) · [Nederlands](docs/README.nl.md) · [Norsk bokmål](docs/README.nb.md) · [Português](docs/README.pt.md) · [Suomi](docs/README.fi.md) · [Svenska](docs/README.sv.md) · [العربية](docs/README.ar.md) · [اردو](docs/README.ur.md) · [हिन्दी](docs/README.hi.md) · [বাংলা](docs/README.bn.md) · [日本語](docs/README.ja.md) · [한국어](docs/README.ko.md)

<!-- /languages -->
