# Leafglide

在 Mac 上閱讀本機的 Markdown 檔案。在 Finder 按下空白鍵即可預覽。

[官方網站](https://leafglide.app/zh-hant/) · [下載 macOS 通用版](https://github.com/haoqiangyu/Leafglide/releases/latest) · [使用手冊](../Resources/zh-Hant.lproj/Guide.md) · [其他語言](../README.md#languages)

## 安裝

macOS 原生的唯讀 Markdown 閱讀器。直接開啟本機檔案，無須註冊或匯入。

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · 打開 DMG，將 Leafglide 拖到「應用程式」資料夾，再從該資料夾啟動一次。

選擇「Leafglide → 預設 App 與快速查看…」，指定按兩下 Markdown 檔案時要使用的 App，或前往「系統設定」啟用快速查看。兩項設定互相獨立。

## 閱讀與尋找

| 操作 | 快速鍵 |
| --- | --- |
| 開啟檔案 | `⌘O` |
| 瀏覽檔案夾 | `⇧⌘O` |
| 搜尋檔案夾中的檔名與內文 | `⇧⌘F` |

![Leafglide 顯示一篇觀星筆記，包含章節目錄、表格和 Swift 程式碼](reading.png)

[山間觀星筆記](山间观星笔记.md)

**檢視原始碼**　按 ⌘/ 切換原始碼和排版畫面，查看程式碼、註腳、公式及 Mermaid 圖表。寬表格可以水平捲動，也能複製儲存格或整個表格。

**使用外部編輯器**　按 ⇧⌘E 開啟慣用的編輯器。儲存檔案後，閱讀器會重新載入並嘗試回到原本的段落。

按 `⌘,`，在「一般 → 語言」選擇介面語言。從「輔助說明 → 使用手冊」開啟對應語言的手冊。

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** 主程式會視需要分段載入大型 UTF-8 檔案。行數過多或巢狀結構過深時，可能無法顯示全文。快速查看會視需要載入大型檔案，捲軸顯示的是估計位置。跨越載入範圍的程式碼與表格可能有排版差異，快速查看會嘗試排版公式並繪製 Mermaid 圖表，失敗或超限時顯示原始碼。

## Homebrew · 更新

- **更新** · `brew update` → `brew upgrade --cask leafglide`
- **用 Homebrew 管理已安裝的相同版本** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## 從原始碼建置

需安裝完整版 Xcode、Node.js、npm 和 Python 3。首次建置時會下載 [Swift 套件](../Package.resolved)和 [npm 套件](../package-lock.json)。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## 回報問題與授權

[回報問題](https://github.com/haoqiangyu/Leafglide/issues)時，請註明 macOS 版本、處理器和重現步驟。請先移除範例中的個人路徑、私人內容及憑證。

Leafglide 採用 [GNU GPL v3.0 only](../LICENSE) 授權。詳見[原始碼與授權說明](../COPYING.md)及[第三方元件授權](../Resources/ThirdParty.json)。
