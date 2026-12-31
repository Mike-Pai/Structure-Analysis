# 結構分析 Structure Analysis

給學材料力學與結構學的學生用的 2D 結構分析工具：在畫布上畫出桁架或梁，加上支承與載重，馬上看到反力、桿件內力、剪力圖、彎矩圖與變形圖。

<p>
<img src="docs/images/iphone-edit.png" width="230" alt="iPhone 上編輯華倫桁架">
<img src="docs/images/iphone-results.png" width="230" alt="iPhone 上兩跨連續梁的結果，有反力、變形圖與剪力圖">
</p>
<img src="docs/images/ipad-results.png" width="640" alt="iPad 上華倫桁架的結果，左邊是模型清單，右邊是數值">

## 功能

- 桁架與直梁，直接剛度法、雙精度計算，模型一改就重新計算。
- 支承：鉸支承、滾支承、固定端。載重：節點上的集中力與彎矩。
- 每支桿件可以設定 E、A、I。
- 模型有問題時說明原因並帶你到出錯的地方，例如結構不穩定、支承不足、桿件重疊。
- 自動蓋橋：選好格點、尺寸和材料，由訓練好的神經網路把桁架橋蓋出來，再用 App 自己的分析檢查。見下面的[自動蓋橋](#自動蓋橋)。
- 還原與重做、縮放與平移、範例、自動儲存、匯入與分享模型檔、分享結果圖片。
- iPhone 與 iPad、直向與橫向、深色模式、動態字級、VoiceOver、繁體中文與英文。

目前不支援分布載重、構架（剛接的梁柱）、斜向滾支承與內部鉸接。

## 自動蓋橋

你定好格點、尺寸和材料，App 用一個訓練好的神經網路把桁架橋一支一支蓋出來，再用 App 自己的分析重新檢查一次，告訴你合不合格。

1. 模型清單右上角的「新增」→「自動蓋橋…」。
2. 選格點（八種，從 4 × 2 格到 14 × 6 格），輸入每格邊長、斷面積 A、彈性模數 E、容許應力。支承、載重和撓度限制會跟著算出來。
3. 按「開始蓋橋」。算好之後，圖上照它放的順序把桿件一支一支畫出來，下面寫放完這一支之後橋的狀態；不想看完可以按「直接看結果」。
4. 蓋好的橋會寫「通過檢查」或「沒有通過檢查」和原因。按「加入模型」，它就成為一般的桁架模型，可以照常修改和計算。

<img src="docs/images/iphone-auto-design.png" width="230" alt="iPhone 上自動蓋橋的結果：6 × 3 格的桁架橋通過檢查，下面列出最大應力、撓度、桿件數">

這個網路是圖神經網路，用強化學習（離散 SAC）在六種格點上訓練，再從 PyTorch 轉成 Core ML 放進 App（244 KB）。它在裝置上執行，算一座橋不到一秒。

這是第一版，限制不少：

- 支承固定是左鉸右滾，載重是橋面每個節點相同的向下集中力，大小不能自己設定。
- 所有桿件同一個斷面和材料；沒有檢查受壓桿件的挫屈，也沒有自重和移動載重。
- 蓋出來的橋合格，但不是最輕的：在訓練的題目上，平均比目前找到最輕的橋重約 13%。

網路的來源、單位怎麼對應、檢查哪些項目和全部的限制，見 [docs/自動蓋橋.md](docs/自動蓋橋.md)；轉換的做法見 [tools/rl_export/README.md](tools/rl_export/README.md)。

## 執行 App

需要 Xcode 26；App 支援 iOS 17 以上。沒有任何第三方套件。

```sh
open ios/StructureAnalysis.xcodeproj
```

選 `StructureAnalysis` scheme 與一台模擬器，按 Run。要裝到實機時，先在 Signing & Capabilities 選自己的 Team。

## 專案結構

| 目錄 | 內容 |
|---|---|
| `ios/StructureAnalysis` | SwiftUI App |
| `ios/StructureKit` | Swift 計算核心，不依賴介面，可以單獨測試 |
| `android/core` | Java 計算核心，和 Swift 版算出相同結果；目前沒有 Android 介面 |
| `tools/reference` | Python 參考解，用來產生測試基準 |
| `tools/rl_export` | 把自動蓋橋的網路從 PyTorch 轉成 Core ML，並和原本的輸出比對 |
| `fixtures` | 三份核心共用的 70 個測試案例，以及自動蓋橋的比對基準 |
| `docs` | [優化報告](docs/優化報告.md)、[審查明細](docs/審查明細.md)、[計算核心規格](docs/計算核心規格.md)、[自動蓋橋](docs/自動蓋橋.md) |
| `legacy` | 2019 年的 Android 原型，只做保存，無法建置 |
| `report` | 原專案的成果報告（拿掉封面與評語兩頁）與海報 |

## 測試

```sh
# Swift 核心
cd ios/StructureKit && swift test
```

```sh
# Java 核心（需要 JDK 21）
cd android && ./gradlew test
```

```sh
# Python 參考解，以及確認 fixtures 是最新的
cd tools/reference && python3 -m unittest test_reference && python3 generate_fixtures.py --check
```

App 的單元測試與介面測試在 Xcode 按 Command-U 執行。

## 單位與正負號

長度 m、力 kN、彎矩 kN·m、E 用 GPa、A 用 cm²、I 用 cm⁴、應力 MPa、轉角 rad。向右、向上、逆時針為正；軸力以拉為正；彎矩以下緣受拉為正。

## 授權

[MIT](LICENSE)。`legacy/` 裡有兩個第三方檔案，見 [legacy/說明.md](legacy/說明.md)。
