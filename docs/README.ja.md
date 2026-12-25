<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Macで手元のMarkdownを読む。Finderではスペースキーでプレビュー。</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>macOS版をダウンロード</strong></a> ·
  <a href="../Resources/ja.lproj/Guide.md">ユーザガイド</a> ·
  <a href="../README.md">ほかの言語</a>
</p>

![Leafglideで星空観察のメモを表示。目次、表、Swiftコードが並ぶ](reading.png)

LeafglideはmacOS 14以降で使える、閲覧専用のMarkdownリーダーです。AppleシリコンとIntelの両方に対応したユニバーサル版に、Finderのクイックルック機能拡張が付属します。

## 使い始める

1. DMGを開き、Leafglideを「アプリケーション」にドラッグして、そこから一度起動します。
2. **⌘O** でファイルを、**⇧⌘O** でフォルダを開きます。画面例の[星空観察のメモ（中国語）](山间观星笔记.md)もお試しください。
3. **⌘,** を押して「一般」→「言語」で日本語を選びます。「ヘルプ」→「ユーザガイド」で日本語のガイドを開けます。
4. 「Leafglide」→「デフォルトのアプリとクイックルック…」から、Markdownを開くアプリの選択と、システム設定でのクイックルックの有効化を個別に行えます。

## 読む・探す

- フォルダを開いていないときは、サイドバーの「ファイル」に現在のウインドウで開いている書類が並びます。最後のウインドウを閉じるとアプリが終了します。
- 目次から見出しに移動し、**⌘F** で全文を検索、**⌘[** で元の場所に戻れます。閲覧位置はタブごとに保持されます。
- **⌘/** で本文とソースを切り替えます。コードの色分け、脚注、数式、Mermaid図表に対応。幅の広い表は横にスクロールでき、セル単位でも表全体でもコピーできます。
- **⇧⌘E** で外部エディタを開きます。保存するとLeafglideが書類を再読み込みし、できるだけ元の閲覧位置に戻ります。
- アカウント登録やファイルの取り込みは不要です。最近使ったファイルのリストや閲覧位置はMacに保存され、設定から消去できます。

アプリは32 MiBまでのUTF-8ファイルに対応しています。行数や入れ子の深さにも上限があります。クイックルックは大きなファイルを必要に応じて読み込むため、スクロール位置は概算です。読み込みの境界で表やコードの表示が変わることがあり、数式や図表はソースで表示されます。

## ソースからビルドする

Xcode一式、Node.js、npm、Python 3が必要です。初回はインターネットから[Swift](../Package.resolved)と[npm](../package-lock.json)の依存パッケージを取得します。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

通常は使用中のMac向けにローカル署名したアプリが作成されます。ユニバーサル版のビルド、アプリの検証、テストには以下のコマンドを使います。

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## フィードバックとライセンス

[不具合の報告](https://github.com/haoqiangyu/Leafglide/issues)にはmacOSのバージョン、チップの種類、再現手順を添えてください。サンプルから個人のパス、非公開情報、認証情報を取り除いてください。

Leafglideのライセンスは[GNU GPL v3.0 only](../LICENSE)です。[ソースとライセンスの詳細](../COPYING.md)、[サードパーティのコンポーネントとフォント](../Resources/ThirdParty.json)もご覧ください。
