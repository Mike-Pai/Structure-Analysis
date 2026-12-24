package com.mikepai.structureanalysis.core;

/**
 * {@link LinearSolver} 判定係數矩陣奇異時丟出。
 *
 * <p>這是純線性代數層級的例外，不屬於 {@link AnalysisException}；
 * {@link Analysis#solve(StructureModel)} 會把它轉成帶有節點與自由度的 {@link UnstableStructureException}。
 */
public final class SingularMatrixException extends ArithmeticException {

    private static final long serialVersionUID = 1L;

    private final int column;

    /**
     * 建立例外。
     *
     * @param column 找不到可用主元的欄索引（從 0 開始）
     */
    public SingularMatrixException(int column) {
        super("矩陣奇異：第 " + column + " 欄找不到可用的主元");
        this.column = column;
    }

    /**
     * 找不到可用主元的欄。
     *
     * @return 欄索引（從 0 開始），對應原本未知數的順序
     */
    public int column() {
        return column;
    }
}
