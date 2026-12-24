# 結構分析（Android）

這個目錄是 Android 版的 Gradle 專案。目前只有一個模組：

| 模組 | 內容 |
|---|---|
| `core` | 純 Java 的計算核心：以直接剛度法分析 2D 桁架與直梁。沒有任何執行期相依，也不依賴 Android。 |

舊版 App（現在保存在 `legacy/` 的 `com.example.Eric_app`）把計算寫在 Activity 裡，用 `float`、沒有選主元、
也沒有測試。`core` 是照三個平台共用的計算核心規格（單位、正負號、驗證代碼、結果形狀）重寫的獨立模組，
套件名稱是 `com.mikepai.structureanalysis.core`，沒有沿用舊程式碼。

## 需要的環境

- JDK 21（Gradle 的 toolchain 會自動找到已安裝的 JDK 21；沒有設定自動下載 JDK）。
- 不需要另外安裝 Gradle，請一律用目錄裡的 Gradle Wrapper（`./gradlew`）。第一次執行會下載
  `gradle/wrapper/gradle-wrapper.properties` 指定的 Gradle，並核對其中的 SHA-256。
- 目前不需要 Android SDK。

## 執行測試

```sh
cd android
./gradlew clean test        # 編譯並執行全部測試
./gradlew --stop            # 結束背景的 Gradle daemon（或在指令後面加 --no-daemon）
```

測試報告在 `core/build/reports/tests/test/index.html`。

編譯時開啟了 `-Xlint:all -Werror`，主程式另外加上 `-Xdoclint`：有任何警告、或公開 API 缺少 Javadoc，
建置就會失敗。

### 測試的內容

- 每一個驗證代碼、`LinearSolver`（含需要換列的矩陣與奇異矩陣）、與手算封閉解的比對
  （懸臂梁、簡支梁、兩端固定梁、3-4-5 桁架、靜不定桁架等）、不連續的 id、不穩定結構、
  所有自由度都被拘束、整體平衡、`beamSamples`，以及結果中不可出現 `-0.0` 或非有限數。
- `SharedFixturesTest` 會讀 repo 根目錄的 `fixtures/cases.json`——Python 參考解、Swift 與 Java
  三份實作共用的測試基準——逐一求解並比對；每個案例是一個獨立的測試，名稱就是案例的 id，
  失敗時看得出是哪一個。每個可以求解的案例還會另外檢查整體平衡（由模型與反力直接重算，不靠核心自己的檢查）。
  整個 `fixtures/` 目錄是測試的輸入，裡面的檔案一有變動測試就會重跑；找不到 `cases.json` 時測試會失敗，不會略過。
- 邊界與強健性：容許誤差剛好在 1e-9 的那一側、歸零門檻 1e-12、奇異判定門檻、不連續又打亂的 id、
  桿件方向與陣列順序對調、同節點多筆載重、極端數值，以及公開 API 遇到對不起來的資料時丟出文件載明的例外。

## 使用方式

```java
StructureModel model = new StructureModel(
        StructureKind.TRUSS,
        List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
        List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
        List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
        List.of(NodalLoad.force(3, 8, 0)));
try {
    AnalysisResult result = Analysis.solve(model);
    // result.displacements()、result.reactions()、result.members()、result.warnings()
} catch (InvalidModelException e) {
    // e.issues()：模型哪裡有錯（代碼與相關的節點、桿件 id）
} catch (UnstableStructureException e) {
    // e.node()、e.dof()：可能缺少拘束的位置
} catch (NumericalException e) {
    // 數值溢位
}
```

單位固定：座標與位移 m、力 kN、彎矩 kN·m、E 為 GPa、A 為 cm²、I 為 cm⁴、應力 MPa。
正負號與各欄位的意義寫在各類別的 Javadoc 與 `package-info.java`。

三個例外都是受檢例外（checked exception）：模型有錯、結構不穩定是使用者輸入就會造成的正常情況，
呼叫端一定要處理並告訴使用者，不能讓 App 當掉。

## 版本

所有版本集中在 `gradle/libs.versions.toml`；Gradle 本身的版本在 `gradle/wrapper/gradle-wrapper.properties`。

| 項目 | 版本 | 說明 |
|---|---|---|
| Gradle | 9.9.4 | Wrapper，含發行檔的 SHA-256 |
| JDK（toolchain） | 21 | 編譯與執行測試 |
| `javac --release` | 17 | 產生的位元碼與可用的 API 等級，Android 模組才能直接依賴 |
| JUnit | 6.1.3 | 只有測試使用 |
| Jackson | 3.3.1 | 只有測試使用（讀 `fixtures/cases.json`） |

升級 Gradle 時請用 `./gradlew wrapper --gradle-version <版本> --gradle-distribution-sha256-sum <官方公布的雜湊>`，
不要手動改檔。

## 為什麼還沒有 App 模組

1. 舊 App 的問題出在計算核心（精度、選主元、索引、沒有測試）。先把核心獨立出來並用測試固定住，
   之後畫面怎麼改都不會再動到計算的正確性。
2. 建立這個專案的機器沒有安裝 Android SDK，無法建置也無法驗證 App 模組；不放一個沒有實際建置過的模組進來。

## 之後如何加入 App 模組

1. 安裝 Android Studio（或只裝 command-line tools），讓它產生 `local.properties`（已列在 `.gitignore`）。
2. 在 `settings.gradle.kts` 加上 `pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }`，
   並在 `dependencyResolutionManagement.repositories` 加上 `google()`；最後 `include(":app")`。
3. 在 `gradle/libs.versions.toml` 加入 Android Gradle Plugin 與 AndroidX 的版本，根目錄的 `build.gradle.kts` 以
   `alias(libs.plugins.android.application) apply false` 宣告外掛。請選擇支援目前 Gradle 版本的 AGP。
4. 建立 `app/build.gradle.kts`，設定 `compileOptions` 為 Java 17，並加上：

   ```kotlin
   dependencies {
       implementation(project(":core"))
   }
   ```

5. 畫面與 ViewModel 只呼叫 `Analysis.solve(...)` 與 `ModelValidator.validate(...)`，不要再把計算寫進 Activity。

`core` 使用 record 與 sealed class（Java 17 的語法），需要靠 AGP 在建置時轉換（desugar）才能在 Android 上執行。
函式庫方面刻意只用 Java 8 就有的 API（沒有用 `List.of`、`List.copyOf`、`Stream.toList` 等較新的方法），
目的是讓較低的 `minSdk` 不必開啟 core library desugaring 也能使用。這一點已經拿編譯出來的 class 檔與 JDK 8 的
`rt.jar` 核對過：主程式參照的 JDK 類別與方法在 Java 8 都存在，例外只有 record 與字串串接需要的三個語言支援類別
（`java.lang.Record`、`java.lang.runtime.ObjectMethods`、`java.lang.invoke.StringConcatFactory`），它們要由 AGP 處理。
不過整個模組還沒有在 Android 上實際建置過（這台機器沒有 Android SDK），加入 App 模組後請以實際建置與 Lint 的
`NewApi` 檢查結果為準。
