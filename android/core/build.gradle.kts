// 計算核心：純 Java 函式庫，沒有任何執行期相依，也不依賴 Android。

plugins {
    `java-library`
}

java {
    toolchain {
        languageVersion = JavaLanguageVersion.of(libs.versions.jdk.get().toInt())
    }
}

tasks.withType<JavaCompile>().configureEach {
    options.encoding = "UTF-8"
    // 用 JDK 21 編譯，但只允許 Java 17 的語法與 API，之後 Android 模組才能直接依賴。
    options.release = libs.versions.javaRelease.get().toInt()
    options.compilerArgs.addAll(listOf("-Xlint:all", "-Werror"))
}

tasks.compileJava {
    // 公開 API 缺少 Javadoc 或 Javadoc 寫錯時，直接讓編譯失敗。
    options.compilerArgs.add("-Xdoclint:all/protected")
}

dependencies {
    testImplementation(platform(libs.junit.bom))
    testImplementation(libs.junit.jupiter)
    testImplementation(libs.jackson.databind)
    testRuntimeOnly(libs.junit.platform.launcher)
}

tasks.test {
    useJUnitPlatform()

    // 三份實作（Python、Swift、Java）共用的測試基準放在 repo 根目錄的 fixtures/，
    // 也就是這個 Gradle 專案根目錄（android/）的上一層。位置由 rootProject 推算，不寫死絕對路徑。
    val fixturesDirectory = rootProject.layout.projectDirectory.dir("../fixtures")

    // 把整個目錄宣告成測試的輸入：裡面任何檔案有變動，測試就會重跑，不會沿用上一次的結果。
    // 這裡用 files 而不是 dir：目錄不存在時 Gradle 不會在執行前就中止，測試照常執行，
    // 由 SharedFixturesTest 以「找不到共用測試基準」失敗（不是略過），訊息裡看得到它找的路徑。
    inputs.files(fixturesDirectory)
        .withPropertyName("sharedFixtures")
        .withPathSensitivity(PathSensitivity.RELATIVE)
    systemProperty("structureanalysis.fixtures", fixturesDirectory.file("cases.json").asFile.path)

    testLogging {
        events("failed", "skipped")
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}
