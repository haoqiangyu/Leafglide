# Leafglide

Macで手元のMarkdownを読む。Finderではスペースキーでプレビュー。

[公式サイト](https://leafglide.app/ja/) · [macOS版をダウンロード](https://github.com/haoqiangyu/Leafglide/releases/latest) · [ユーザガイド](../Resources/ja.lproj/Guide.md) · [ほかの言語](../README.md#languages)

## インストール

LeafglideはmacOS 14以降で使える、閲覧専用のMarkdownリーダーです。AppleシリコンとIntelの両方に対応したユニバーサル版に、Finderのクイックルック機能拡張が付属します。

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · DMGを開き、Leafglideを「アプリケーション」にドラッグして、そこから一度起動します。

「Leafglide」→「デフォルトのアプリとクイックルック…」から、Markdownを開くアプリの選択と、システム設定でのクイックルックの有効化を個別に行えます。

## 読む・探す

| 操作 | ショートカット |
| --- | --- |
| ファイルを開く | `⌘O` |
| フォルダを開く | `⇧⌘O` |
| フォルダ内のファイル名と本文を検索 | `⇧⌘F` |

![Leafglideで星空観察のメモを表示。目次、表、Swiftコードが並ぶ](reading.png)

[星空観察のメモ（中国語）](山间观星笔记.md)

`⌘/` で本文とソースを切り替えます。コードの色分け、脚注、数式、Mermaid図表に対応。幅の広い表は横にスクロールでき、セル単位でも表全体でもコピーできます。

`⇧⌘E` で外部エディタを開きます。保存するとLeafglideが書類を再読み込みし、できるだけ元の閲覧位置に戻ります。

`⌘,` を押して「一般」→「言語」で日本語を選びます。「ヘルプ」→「ユーザガイド」で日本語のガイドを開けます。

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** アプリは大きなUTF-8ファイルを必要に応じて部分的に読み込みます。行数や入れ子の深さにも上限があります。クイックルックは大きなファイルを必要に応じて読み込むため、スクロール位置は概算です。読み込みの境界で表やコードの表示が変わることがあり、数式やMermaid図は可能な場合にレンダリングされます。

## Homebrew · アップデート

- **アップデート** · `brew update` → `brew upgrade --cask leafglide`
- **DMG から同じアプリをインストール済みの場合** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## ソースからビルドする

Xcode一式、Node.js、npm、Python 3が必要です。初回はインターネットから[Swift](../Package.resolved)と[npm](../package-lock.json)の依存パッケージを取得します。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## フィードバックとライセンス

[不具合の報告](https://github.com/haoqiangyu/Leafglide/issues)にはmacOSのバージョン、チップの種類、再現手順を添えてください。サンプルから個人のパス、非公開情報、認証情報を取り除いてください。

Leafglideのライセンスは[GNU GPL v3.0 only](../LICENSE)です。[ソースとライセンスの詳細](../COPYING.md)、[サードパーティのコンポーネントとフォント](../Resources/ThirdParty.json)もご覧ください。
