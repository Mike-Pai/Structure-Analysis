package com.mikepai.structureanalysis.core;

/**
 * 數值問題：剛度矩陣、載重或計算結果出現非有限數（溢位或 NaN）。
 *
 * <p>通常代表輸入的數量級不合理（例如極端巨大的 E、A、I）。
 */
public final class NumericalException extends AnalysisException {

    private static final long serialVersionUID = 1L;

    /**
     * 建立例外。
     *
     * @param message 說明哪一個量出了問題
     */
    public NumericalException(String message) {
        super(message);
    }

    /**
     * 建立帶有原因的例外。
     *
     * @param message 說明哪一個量出了問題
     * @param cause 底層的例外
     */
    public NumericalException(String message, Throwable cause) {
        super(message, cause);
    }
}
