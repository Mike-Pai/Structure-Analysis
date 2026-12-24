// 結構分析 App 的 Gradle 根專案設定。
// 目前只有純 Java 的計算核心 :core；Android App 模組之後再加入（見 README.md）。

dependencyResolutionManagement {
    // 相依的來源統一在這裡宣告，子專案不得自行加入 repository。
    repositoriesMode = RepositoriesMode.FAIL_ON_PROJECT_REPOS
    repositories {
        mavenCentral()
    }
}

rootProject.name = "structure-analysis"

include(":core")
