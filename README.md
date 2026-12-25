<p align="center"><img src="docs/icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">在 Mac 上阅读本地 Markdown，按空格就能在访达里预览。</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>下载 macOS 通用版</strong></a> ·
  <a href="Resources/使用指南.md">使用指南</a> ·
  <a href="https://github.com/haoqiangyu/Leafglide/issues">反馈问题</a>
</p>

<!-- languages -->

**简体中文** · [繁體中文](docs/README.zh-Hant.md) · [English](docs/README.en.md) · [Bahasa Indonesia](docs/README.id.md) · [Dansk](docs/README.da.md) · [Deutsch](docs/README.de.md) · [Español](docs/README.es.md)<br>
[Français](docs/README.fr.md) · [Italiano](docs/README.it.md) · [Nederlands](docs/README.nl.md) · [Norsk bokmål](docs/README.nb.md) · [Português](docs/README.pt.md) · [Suomi](docs/README.fi.md) · [Svenska](docs/README.sv.md)<br>
[العربية](docs/README.ar.md) · [اردو](docs/README.ur.md) · [हिन्दी](docs/README.hi.md) · [বাংলা](docs/README.bn.md) · [日本語](docs/README.ja.md) · [한국어](docs/README.ko.md)

<!-- /languages -->

![Leafglide 显示一份观星笔记，包含章节目录、表格和 Swift 代码](docs/reading.png)

Leafglide 是一款原生、只读的 Markdown 阅读器，支持 macOS 14 及以上版本。安装包内含阅读器和访达快速查看扩展，适用于 Apple 芯片和 Intel Mac。

## 开始阅读

1. 打开 DMG，将 Leafglide 拖到「应用程序」，从那里启动一次。
2. 按 **⌘O** 打开文件，或按 **⇧⌘O** 打开整个文件夹。也可以试试截图中的[山间观星笔记](docs/山间观星笔记.md)。
3. 按 **⌘,**，在「通用 → 语言」中选择界面语言。从「帮助 → 使用指南」打开对应语言的手册。
4. 在「Leafglide → 默认应用与快速查看…」中设置双击打开文件的应用，或前往系统设置开启快速查看。在访达选中文件后按空格即可预览，两项设置互相独立。

## 阅读与查找

- **窗口与标签页**　按 ⌘N 新建窗口，按 ⌘T 新建标签页。打开文件夹时可选新窗口或当前窗口，并在本机记住选择。未打开文件夹时，侧栏「文件」列出本窗口已打开的文档。
- **长文导航**　从目录跳到章节，按 ⌘F 查找全文，按 ⌘[ 返回原处。切换标签时保留阅读位置。
- **源码与排版**　在原文和渲染视图间切换，查看代码高亮、脚注、公式和 Mermaid 图表。宽表格可横向滚动，单元格与整表都能复制。
- **外部编辑**　Leafglide 以只读方式打开文件。选用惯用的编辑器修改，保存后阅读器会重新加载并尝试恢复原位置。
- **本地阅读**　无需账号或导入。阅读位置与最近记录保存在本机，可在设置中清除。

主应用支持 UTF-8 文档，单个文件上限为 32 MiB。行数过多、嵌套过深等复杂输入也可能触发保护。快速查看对大文件按需加载，滚动位置为估算值，跨段表格和代码块的排版可能有差异，公式和图表显示为源码。

## 从源码构建

需要完整的 Xcode、Node.js、npm 和 Python 3。首次运行时需要联网获取 [Swift 依赖](Package.resolved) 和 [npm 依赖](package-lock.json)。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

默认构建适合当前 Mac 的本地签名版本。构建双架构版本、验证应用包和运行测试可使用以下命令。

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

测试脚本会生成本地压力样本，并运行 Release 配置下的 XCTest。发行流程测试使用模拟的签名和公证服务。

## 反馈与许可

欢迎[参与翻译](CONTRIBUTING.md#参与翻译)，也可以在 [Issues](https://github.com/haoqiangyu/Leafglide/issues) 提交问题。请注明 macOS 版本、芯片类型、复现步骤，并尽量提供可公开的最小 Markdown 示例。请移除个人路径、文档隐私和凭据。

Leafglide 采用 [GNU GPL v3.0 only](LICENSE)。详见[源码与授权说明](COPYING.md)。[第三方组件和字体](Resources/ThirdParty.json)保留各自的许可，随应用附带的声明位于 `Leafglide.app/Contents/Resources/Notices`。
