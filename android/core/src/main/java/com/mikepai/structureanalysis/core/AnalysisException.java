package com.mikepai.structureanalysis.core;

/**
 * {@link Analysis#solve(StructureModel)} 無法算出結果時丟出的例外的共同父類別。
 *
 * <p>刻意設計成受檢例外（checked exception）：模型有錯、結構不穩定都是使用者輸入就會造成的正常情況，
 * 不是程式錯誤，呼叫端一定要處理並把原因告訴使用者；用受檢例外讓編譯器幫忙確保這件事不會被漏掉
 * （舊版 App 就是因為沒有處理這些情況而直接當掉）。參數為 {@code null} 這類程式錯誤則照慣例丟出
 * 非受檢的 {@link NullPointerException}、{@link IllegalArgumentException}。
 *
 * <p>這是 sealed 類別，子類別只有三個：
 * <ul>
 *   <li>{@link InvalidModelException}：模型驗證有錯誤，沒有求解。</li>
 *   <li>{@link UnstableStructureException}：結構不穩定（剛度矩陣奇異）。</li>
 *   <li>{@link NumericalException}：計算結果出現非有限數。</li>
 * </ul>
 */
public abstract sealed class AnalysisException extends Exception
        permits InvalidModelException, UnstableStructureException, NumericalException {

    private static final long serialVersionUID = 1L;

    AnalysisException(String message) {
        super(message);
    }

    AnalysisException(String message, Throwable cause) {
        super(message, cause);
    }
}
