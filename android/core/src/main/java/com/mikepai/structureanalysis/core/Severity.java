package com.mikepai.structureanalysis.core;

/** 驗證結果的嚴重程度。 */
public enum Severity {
    /** 錯誤：只要出現任何一個，就不會求解。 */
    ERROR("error"),
    /** 警告：不阻止求解，會跟著結果一起回報。 */
    WARNING("warning");

    private final String jsonName;

    Severity(String jsonName) {
        this.jsonName = jsonName;
    }

    /**
     * 規格與 JSON 中使用的名稱。
     *
     * @return {@code "error"} 或 {@code "warning"}
     */
    public String jsonName() {
        return jsonName;
    }
}
