# 共用測試基準

`cases.json` 是 Python 參考解、Swift 與 Java 三份計算核心共用的測試案例。
三份實作讀同一個檔案、對同一份輸入必須給出相同結果。
這個檔案是產生出來的，**不要手動編輯**；要改請改 `tools/reference/generate_fixtures.py` 再重新產生。

## 檔案格式

```json
{
  "version": 1,
  "units": "m, kN, kN·m, GPa, cm², cm⁴; displacements in m, rotations in rad",
  "cases": [
    { "id": "...", "title": "...", "source": "analytic", "model": { }, "expect": { } }
  ]
}
```

- `id`：小寫英文、數字與連字號，全檔唯一。`title`：繁體中文的說明。
- `source`：期望值的來源。
  - `analytic`：封閉解或手算（節點法、教科書撓度公式、三彎矩方程式），以分數精確計算後寫入。
  - `reference`：靜不定或較複雜的案例，數字取自參考解，寫入前另外確認過平衡與變形諧和。
- `model`：輸入模型，鍵固定為 `kind`、`nodes`、`members`、`supports`、`loads`。
  少數案例刻意省略 `E`、`A`、`I` 或載重分量，用來測預設值（E = 200、A = 10、I = 1000、載重 0）。
- `expect.status`：
  - `ok`：`displacements`、`reactions`、`members` 列出的每個數值欄位都要比對；
    `warnings` 有列出時，這些代碼必須出現。
  - `invalid`：`errors` 列出的代碼必須全部出現，可以多不可以少。
  - `unstable`：通過驗證，但求解時判定結構不穩定。
- 數值比對：`|實際 − 期望| ≤ 1e-9 + 1e-6 × |期望|`。期望值保留 12 位有效數字。
- 每個 `ok` 案例都列出所有連到桿件的節點、所有有效支承與所有桿件的完整欄位，順序跟著 `nodes`、`members` 陣列。

## 單位

| 量 | 單位 |
|---|---|
| 座標、長度、位移 | m |
| 力、反力、軸力、剪力 | kN |
| 彎矩 | kN·m |
| E | GPa |
| A | cm² |
| I | cm⁴ |
| 轉角 | rad |
| 應力 | MPa |

換算：`EA [kN] = E × A × 100`、`EI [kN·m²] = E × I × 0.01`、`σ [MPa] = N × 10 / A`。

## 正負號

- x 向右、y 向上為正；`fx`、`fy`、`ux`、`uy`、`rx`、`ry` 同向為正。
- 彎矩載重 `m`、轉角 `rz`、反力矩 `mz` 以逆時針為正。
- 桁架軸力 `axial`：拉力為正、壓力為負。
- 反力是支承作用在結構上的力，已經扣掉直接作用在受拘束自由度上的外力。
- 梁的彎矩以下緣受拉為正；剪力以「斷面左側向上」為正。
  `shearStart`、`momentStart` 指 x 較小那端，與 `start`/`end` 的先後無關。

## 整體平衡檢查

測試除了比對數值，還要對每個 `ok` 案例檢查外力加反力的 `ΣFx`、`ΣFy` 與對原點的力矩和，
絕對值都不超過 `1e-6 × max(1, 最大外力絕對值)`。外力只算真正進入計算的部分：

- 未連接節點上的載重不算（`truss-unconnected-node`、`beam-unconnected-node`）；
- 桁架不算載重的 `m`（`truss-irrelevant-fields-ignored`）；
- 梁不算載重的 `fx`（`beam-irrelevant-fields-ignored`）；
- 同一節點的多筆載重要相加（`truss-multiple-loads-same-node`）。

力矩和：桁架為 `Σ(x·Fy − y·Fx)`；梁為 `Σ(x·Fy) + Σm + Σmz`。

## 重新產生與檢查

只需要 Python 3 的標準函式庫（在 3.14 測過）。在 repo 根目錄執行：

```sh
python3 -B tools/reference/generate_fixtures.py           # 重新產生 fixtures/cases.json
python3 -B tools/reference/generate_fixtures.py --check   # 只比對，不寫檔
python3 -B tools/reference/test_reference.py              # 參考解與基準的自我檢查
python3 -B tools/reference/structure_ref.py < model.json  # 對單一模型印出參考解的結果
```

重跑的結果逐位元組相同。任何一個案例沒通過檢核，產生器就會停下來，不寫檔。

## 新增案例

在 `tools/reference/generate_fixtures.py` 找到對應的函式（`truss_ok_cases`、`beam_invalid_cases` 等），加入：

- `ok_case(id, title, model, solution)`：`solution` 是用 `Fraction` 寫的封閉解
  （桁架用 `truss_solution`，梁用 `beam_solution` 整理），會標成 `analytic`。
  省略 `solution` 就採用參考解的數字並標成 `reference`。
  靜定桁架要讓桿長是有理數（3-4-5 這類幾何），才能精確計算。
- `invalid_case(id, title, model, errors)`：`errors` 是至少要回報的代碼。
- `unstable_case(id, title, model)`。

然後重新產生、執行 `test_reference.py`。產生器會自動確認：封閉解精確滿足節點平衡、桿件平衡、
變形諧和與邊界條件；參考解與封閉解的相對誤差在 1e-9 以內；`reference` 案例的數字通過同一組檢核。
新案例請避免接近奇異的結構（消去過程的主元比例不要靠近 1e-9 的門檻），並讓非零位移大於 1e-6，
否則不同實作可能得到不同結論，或比對失去鑑別力。

## 這個檔案沒有涵蓋的情況

- JSON 無法表示 NaN 與無限大，所以 `nonFiniteValue` 與「斷面性質不是有限數」沒有案例；
  參考解對這兩種情況的行為由 `test_reference.py` 直接測試。
- 規格沒有寫死、各實作可能不同的地方，案例都避開了：
  沒有支承時是否同時回報 `noSupports` 與 `insufficientRestraints`（參考解兩個都報，案例只要求 `noSupports`）；
  只有被忽略的載重（未連接節點上的、桁架的 `m`、梁的 `fx`）時是否算 `noLoads`（參考解算）。
- 梁上的 `rollerY` 節點仍有一筆全為 0 的反力（`beam-roller-y-ineffective`），
  依據是規格「每個有支承且有連到桿件的節點回報一筆反力」。

## 自動蓋橋的比對基準

`auto_design.json` 和上面的 `cases.json` 無關，只有 Swift 用。它記錄 RL 專案原本的程式（PyTorch）
在八種格點上蓋橋的過程，Swift 的蓋橋環境和轉成 Core ML 的網路要跟它一致。
由 `tools/rl_export/make_reference.py` 產生，**不要手動編輯**；做法見 [tools/rl_export/README.md](../tools/rl_export/README.md)。

- `model`：權重檔的名稱、SHA-256、參數數量，以及產生時的 PyTorch 版本。
- `problem`：訓練題目用的數字（沒有單位）：E、A、容許應力、撓度限制 ÷ 跨徑。
- `specs`：八種格點。每一種有：
  - `nx`、`ny`、`load`、`pairs`（候選桿件兩端的節點，順序就是網路輸出的順序）、
    `partner`（和它交叉的另一條對角線，沒有是 −1）、`mechEmpty`（空橋的機構數）。
  - `greedy`：每一步放分數最高的桿件蓋出來的橋；`random`：兩座隨機選合法桿件蓋出來的橋。
    每座橋有 `actions`（每一步放哪一根）、`globs`（網路看到的整座橋的 4 個數，第 0 筆是空橋）、
    `mech`、`util`、`disp`（每一步之後的機構數、利用率、撓度比；還沒求解時是 `null`）、
    `status`、`mass`、`members`、`bits`。
  - `logits`：4 個狀態下，網路對每根候選桿件算出的分數（`values`）和它選的桿件（`best`）。
