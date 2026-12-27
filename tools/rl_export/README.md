# 把蓋橋的網路從 PyTorch 轉成 Core ML

「自動蓋橋」用的網路是在另一個專案（RL 桁架橋專案，以下叫 RL 專案）用 PyTorch 訓練的。
這個目錄的兩支程式把它轉成 App 用的 Core ML 模型，並產生 Swift 測試要比對的基準。
功能本身的說明在 [docs/自動蓋橋.md](../../docs/自動蓋橋.md)。

| 程式 | 用哪個 Python 環境 | 產生什麼 |
|---|---|---|
| `make_reference.py` | RL 專案自己的環境（訓練時的 PyTorch） | `fixtures/auto_design.json`、`out/reference.npz` |
| `convert_coreml.py` | 另外建的轉換環境（見下面） | `ios/StructureAnalysis/AutoDesign/TrussPolicy.mlpackage`、`out/comparison.json` |

兩支程式都只讀 RL 專案，不會改它。`out/` 不進版本控制。

## 1. 產生基準

用 RL 專案原本的程式和環境，在八種格點上各蓋三座橋（一座每一步選分數最高的桿件，兩座隨機選），
把每一步的狀態、網路的輸出和結構計算的結果記下來。

```sh
<RL 專案>/.venv/bin/python tools/rl_export/make_reference.py --rl <RL 專案>
```

- `fixtures/auto_design.json`：給 Swift 測試用。24 座橋每一步放哪一支、機構數、利用率、撓度比，以及 32 個狀態的完整輸出。
- `out/reference.npz`：給轉換程式用。2,363 個狀態的輸入和輸出。

程式會順便確認三件事，不成立就停下來：每一步選的桿件和訓練時存下來的結果相同；
「分數最高」和「機率最高」選到同一支；受壓挫屈在這些題目裡從來不是控制條件。

## 2. 轉換

Core ML 的轉換工具 coremltools 9.0 只支援到 PyTorch 2.7，比訓練用的版本舊，所以另外建一個環境。
權重檔在兩個版本之間通用。

```sh
uv venv --python 3.12 coreml-venv
uv pip install --python coreml-venv/bin/python coremltools==9.0 torch==2.7.0 numpy
coreml-venv/bin/python tools/rl_export/convert_coreml.py --weights <RL 專案>/scale_study/results/multi/models/MULTI_old_seed1.pt
```

程式做四件事：

1. 把網路改寫成 `PolicyNet`：只留決定放哪一支桿件的那一半，參數名稱不變，所以權重檔可以直接載入。
   原本用索引把節點的資料搬到桿件上（`index_select`、`index_add_`），改成乘上兩個「桿件 × 節點」的 0／1 矩陣，
   Core ML 才能用同一個模型處理不同大小的格點。
2. 確認 `PolicyNet` 和原本的網路輸出相同。
3. 用 `torch.jit.trace` 和 `coremltools.convert` 轉成 ML Program（Float32、iOS 17 以上），節點數和桿件數設成可變。
4. 把轉好的模型載回來，用 `reference.npz` 的 2,363 個狀態和 PyTorch 原本的輸出比對，結果寫到 `out/comparison.json`。

## 比對結果

對象是 `MULTI_old_seed1`（SHA-256 開頭 `1929c3ee`）。分數的範圍大約是 −420 到 +350。

| 比對 | 狀態數 | 選的桿件相同 | 分數最多差 |
|---|---|---|---|
| 改寫的 `PolicyNet` 對原本的網路（Mac） | 2,363 | 2,363 | 0.00014 |
| Core ML 對原本的網路（Mac） | 2,363 | 2,363 | 0.00021 |
| App 裡的 Core ML 對原本的網路（iPhone 17 模擬器，iOS 26.5） | 32 | 32 | 0.00016 |

最容易選錯的狀態，第一名和第二名的分數差 0.0023，是最大誤差的十倍以上。

App 的測試另外確認了整個流程：Core ML 配上 Swift 寫的蓋橋環境和 App 的分析，
八種格點蓋出來的橋和 PyTorch 那邊每一支都相同。

## 換一個權重檔

1. 兩支程式都加上新的名稱或路徑重跑（`make_reference.py --model <名稱>`）。
2. 跑 `ios/StructureKit` 的 `swift test` 和 App 的 `AutoDesignModelTests`。
3. 網路的輸入或結構有變（例如多了座標或載重的輸入）時，`PolicyNet`、
   `BridgeObservation` 和 `CoreMLBridgePolicy` 要一起改。
