<p align="center"><img src="docs/icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">在 Mac 上阅读本地 Markdown，按空格就能在访达里预览。</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/download/v1.0.0/Leafglide-1.0.0-universal.dmg"><strong>下载 macOS 通用版</strong></a> ·
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest">发行说明与校验值</a> ·
  <a href="Resources/使用指南.md">使用指南</a> ·
  <a href="Resources/Getting%20Started.md">English guide</a>
</p>

![Leafglide 显示一份观星笔记，包含章节目录、表格和 Swift 代码](docs/reading.png)

Leafglide is a native, read-only Markdown reader for macOS 14 and later. The [signed and notarized universal DMG](https://github.com/haoqiangyu/Leafglide/releases/latest) includes the reader, parser and Finder Quick Look extension for Apple silicon and Intel Macs.

## 开始阅读

1. 在 macOS 14 或更高版本上打开 DMG，将 Leafglide 拖到「应用程序」，从那里启动一次。Apple 芯片和 Intel Mac 使用同一个安装包。
2. 按 **⌘O** 打开文件，或按 **⇧⌘O** 打开整个文件夹。也可以试试截图中的[山间观星笔记](docs/山间观星笔记.md)。
3. 从「Leafglide → 默认打开与空格预览」选择默认应用，或进入系统设置启用 Leafglide 快速查看扩展。在访达选中文件按空格就能预览。默认应用和预览扩展可分别设置。

## 阅读与查找

- **长文导航**　从目录跳到章节，按 ⌘F 查找全文，按 ⌘[ 返回原处。切换标签时保留阅读位置。
- **源码与排版**　在原文和渲染视图间切换，查看代码高亮、脚注、公式和 Mermaid 图表。宽表格可横向滚动，单元格与整表都能复制。
- **外部编辑**　Leafglide 以只读方式打开文件。选用惯用的编辑器修改，保存后阅读器会重新加载并尝试恢复原位置。
- **本地阅读**　无需账号或导入。阅读位置与最近记录保存在本机，可在设置中清除。

主应用支持 UTF-8 文档，单个文件上限为 32 MiB。行数过多、嵌套过深等复杂输入也可能触发保护。快速查看对大文件按需加载，滚动位置为估算值，跨段表格和代码块的排版可能有差异，公式和图表显示为源码。

## 从源码构建

需要完整的 Xcode、Node.js、npm 和 Python 3。首次运行时需要联网获取 [Swift 依赖](Package.resolved) 和 [npm 依赖](package-lock.json)。首版使用 Xcode 27.3 和 Swift 6.4.4 构建。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
git switch --detach v1.0.0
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

测试脚本会生成本地压力样本，并运行 Release 配置下的 XCTest。发行测试使用模拟的签名和公证服务。正式分发请参阅[签名与公证](Scripts/SIGNING.md)。

| 模块 | 负责内容 |
| --- | --- |
| [Leafglide](Sources/Leafglide) | 窗口、标签、文件访问、搜索和阅读状态 |
| [ReaderCore](Sources/ReaderCore) | Markdown 解析、索引与文本位置 |
| [ReaderRendering](Sources/ReaderRendering) | 正文排版、表格、公式和图片 |
| [LeafglideParser](Sources/LeafglideParser) | 独立进程中的解析与图片处理 |
| [ReaderPreview](Sources/ReaderPreview) | 访达快速查看扩展 |
| [ReaderTests](Tests/ReaderTests) | 自动化测试 |

## 反馈与许可

欢迎在 [Issues](https://github.com/haoqiangyu/Leafglide/issues) 提交问题。请注明 macOS 版本、芯片类型、复现步骤，并尽量提供可公开的最小 Markdown 示例。请移除个人路径、文档隐私和凭据。

Leafglide 采用 [GNU GPL v3.0 only](LICENSE)。详见[源码与授权说明](COPYING.md)。[第三方组件和字体](Resources/ThirdParty.json)保留各自的许可，随应用附带的声明位于 `Leafglide.app/Contents/Resources/Notices`。
