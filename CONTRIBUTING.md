# Contributing to Leafglide

[简体中文](#贡献者许可协议) · [参与翻译](#参与翻译) · [构建与测试](#构建与测试)

## Contributor license agreement

By submitting a pull request with code, translations, documentation or other contributions, you agree to the Leafglide CLA v1. You retain your copyright and confirm that you can grant both licenses below.

1. You license your contributions to the public under [GPL-3.0-only](LICENSE).
2. You also grant [haoqiangyu](https://github.com/haoqiangyu) a non-exclusive, worldwide, perpetual, irrevocable, royalty-free copyright license to use, reproduce, modify, distribute and sublicense your contributions and derivative works as part of official Leafglide builds and updates for the Mac App Store under [separate commercial terms](COPYING.md#dual-licensing).

List the source and license of any third-party material separately. Before merging, each contributor should confirm agreement in the pull request description or a comment.

> I agree to the Leafglide CLA v1 for my contributions to this pull request.

## Help translate Leafglide

A wording fix can be a one-line pull request. For a new language, use Python 3.9 or later from the repository root. The translation tools use only the standard library.

## Update a translation

For German, edit the values in [Leafglide.json](Resources/de.lproj/Leafglide.json). Keep the English keys. If a menu name changes, update the [guide](Resources/de.lproj/Guide.md) and [README](docs/README.de.md) too.

```sh
python3 Scripts/localizations.py check de
```

Run `python3 Scripts/localizations.py sync de` if new strings are missing. It appends empty entries and lists obsolete keys for manual review. Omit the language code to sync or check all translations.

## Add a language

For example, to add Polish, use the language code and its native name.

```sh
python3 Scripts/localizations.py add pl Polski
```

1. Fill in the empty values in `Resources/pl.lproj/Leafglide.json`. Use concise Mac menu labels. Keep placeholders such as `{0}` and `{1}` in the order your language needs. Preserve shortcuts such as ⌘F and spaces that join text fragments.
2. Translate `Resources/pl.lproj/Guide.md` and `docs/README.pl.md`. Keep the guide link and check that the steps match the translated menus.
3. Run `python3 Scripts/localizations.py check pl`. Include the three translations and the generated changes to `Resources/Languages.json` and `README.md` in your pull request. Mention any terms or layouts that need a second look.

The code can include a script, as in `zh-Hant`. macOS supplies text direction. The reader isolates inserted values in right-to-left text. Quick Look uses the same catalog and follows the system language. Keep existing preference IDs stable. If two pull requests add the same ID, give the new entry the next unused number and run `sync` after rebasing.

English and Simplified Chinese are paired in the Swift sources. If you change an English key, run `sync`, move the existing translations to the new key and review the wording before removing the old key.

## 贡献者许可协议

通过 PR 提交代码、翻译、文档等贡献，即表示你同意本协议（Leafglide CLA v1）。你保留自己的著作权，并确认有权授予以下两项许可。

1. 你按 [GPL-3.0-only](LICENSE) 将自己的贡献授权给公众。
2. 你同时授权 [haoqiangyu](https://github.com/haoqiangyu) 按[独立的商业许可条款](COPYING.md#dual-licensing)，在 Leafglide 的 Mac App Store 官方版本及更新中使用、复制、修改、分发你的贡献及其衍生作品，并可为此向他人再许可。这项著作权许可在全球范围内有效，非独占、永久、不可撤销且免许可费。

如有第三方材料，请在 PR 中注明来源和许可。合并前，请每位贡献者在 PR 描述或评论中分别确认。

> 我同意 Leafglide CLA v1 适用于我在此 PR 中提交的贡献。

## 参与翻译

修正一处文案也欢迎直接提 PR，请在 PR 中[确认贡献者许可协议](#贡献者许可协议)。检查工具只需要 Python 3.9 或更高版本，在项目根目录运行。

- **修改已有翻译**　以德语为例，编辑 [Leafglide.json](Resources/de.lproj/Leafglide.json) 右侧的译文，保留左侧英文键。如果菜单名称有变化，请同步修改[手册](Resources/de.lproj/Guide.md)和 [README](docs/README.de.md)。运行 `python3 Scripts/localizations.py check de` 检查。
- **补齐新增文案**　运行 `python3 Scripts/localizations.py sync de`。脚本会追加空白词条，列出需要手工确认的旧键，保留已有翻译。省略语言代码可同步或检查全部语言。
- **新增语言**　例如运行 `python3 Scripts/localizations.py add pl Polski`。填写 `Resources/pl.lproj/Leafglide.json`，翻译同目录的 `Guide.md` 和 `docs/README.pl.md`。运行 `python3 Scripts/localizations.py check pl`，将这三个文件连同自动更新的语言清单和首页一并提交。

请保留快捷键、拼接处的空格和 `{0}`、`{1}` 等占位符。占位符可以按语序调整。语言代码支持 `zh-Hant` 这样的文字变体，系统会判断书写方向。快速查看与阅读器共用译文，跟随系统语言。

已发布的语言编号用于保存用户偏好，请勿改动。若两个 PR 同时占用同一新编号，合并最新代码后只为新增语言分配下一个空闲编号，再运行 `sync`。简体中文与英文文案在 Swift 源码中成对维护，修改英文键后请同步并迁移已有译文。

## Building and testing

The default build targets your Mac and uses local signing. Run these commands from the repository root for a universal build, bundle verification, XCTest and a release rehearsal. The rehearsal uses simulated signing and notarization services.

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## 构建与测试

默认构建适用于当前 Mac，使用本地签名。在仓库根目录依次运行以下命令，可构建通用版、验证应用包、生成压力样本并运行 Release 配置下的 XCTest，最后模拟签名和公证流程。

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```
