<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">在 Mac 上閱讀本機的 Markdown 檔案。在 Finder 按下空白鍵即可預覽。</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>下載 macOS 通用版</strong></a> ·
  <a href="../Resources/zh-Hant.lproj/Guide.md">使用手冊</a> ·
  <a href="../README.md">其他語言</a>
</p>

![Leafglide 顯示一篇觀星筆記，包含章節目錄、表格和 Swift 程式碼](reading.png)

Leafglide 是 macOS 原生的唯讀 Markdown 閱讀器，適用於 macOS 14 或以上版本。下載檔內含閱讀器和 Finder 的快速查看延伸功能，支援搭載 Apple 晶片和 Intel 處理器的 Mac。

## 開始閱讀

1. 打開 DMG，將 Leafglide 拖到「應用程式」資料夾，再從該資料夾啟動一次。
2. 按 **⌘O** 開啟檔案，或按 **⇧⌘O** 瀏覽資料夾。也可以試讀畫面中的[山間觀星筆記](山间观星笔记.md)。
3. 按 **⌘,**，在「一般 → 語言」選擇介面語言。從「輔助說明 → 使用手冊」開啟對應語言的手冊。
4. 選擇「Leafglide → 預設 App 與快速查看…」，指定按兩下 Markdown 檔案時要使用的 App，或前往「系統設定」啟用快速查看。兩項設定互相獨立。

## 閱讀與尋找

- **切換文件**　未開啟資料夾時，側邊欄的「檔案」會列出這個視窗中已開啟的文件。關閉最後一個閱讀視窗時，Leafglide 會自動結束。
- **瀏覽長文**　從目錄跳到章節，按 ⌘F 搜尋全文，按 ⌘[ 回到原處。每個分頁都會保留閱讀位置。
- **檢視原始碼**　按 ⌘/ 切換原始碼和排版畫面，查看程式碼、註腳、公式及 Mermaid 圖表。寬表格可以水平捲動，也能複製儲存格或整個表格。
- **使用外部編輯器**　按 ⇧⌘E 開啟慣用的編輯器。儲存檔案後，閱讀器會重新載入並嘗試回到原本的段落。
- **本機閱讀**　無須帳號，也不必匯入檔案。可在設定中清除最近開啟的檔案記錄和閱讀位置。

閱讀器支援最大 32 MiB 的 UTF-8 檔案。行數過多或巢狀結構過深時，可能無法顯示全文。快速查看會視需要載入大型檔案，捲軸顯示的是估計位置。跨越載入範圍的程式碼與表格可能有排版差異，公式和圖表則以原始碼顯示。

## 從原始碼建置

需安裝完整版 Xcode、Node.js、npm 和 Python 3。首次建置時會下載 [Swift 套件](../Package.resolved)和 [npm 套件](../package-lock.json)。

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

預設會建置適用於這台 Mac 的本機簽署版本。若要建置通用版、驗證 App 並執行測試，請使用下列指令。

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## 回報問題與授權

[回報問題](https://github.com/haoqiangyu/Leafglide/issues)時，請註明 macOS 版本、處理器和重現步驟。請先移除範例中的個人路徑、私人內容及憑證。

Leafglide 採用 [GNU GPL v3.0 only](../LICENSE) 授權。詳見[原始碼與授權說明](../COPYING.md)及[第三方元件授權](../Resources/ThirdParty.json)。
