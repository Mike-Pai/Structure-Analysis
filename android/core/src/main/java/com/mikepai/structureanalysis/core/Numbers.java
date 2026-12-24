package com.mikepai.structureanalysis.core;

/** 規格中固定的數值門檻，以及輸出前的數值整理。 */
final class Numbers {

    /** 長度與座標的容許誤差（m）。 */
    static final double LENGTH_TOLERANCE = 1e-9;

    /** 輸出時，絕對值小於這個門檻的數一律視為 0。 */
    static final double ZERO_THRESHOLD = 1e-12;

    private Numbers() {
    }

    /** 兩點之間的距離（m）。 */
    static double distance(Node a, Node b) {
        return Math.hypot(b.x() - a.x(), b.y() - a.y());
    }

    /**
     * 把絕對值小於 {@link #ZERO_THRESHOLD} 的數（包含 −0.0）換成 +0.0，其餘原樣傳回。
     * 非有限數不處理，由呼叫端自行檢查。
     */
    static double snap(double value) {
        return Math.abs(value) < ZERO_THRESHOLD ? 0.0 : value;
    }

    /** 輸出求解結果前的整理：非有限數丟出 {@link NumericalException}，接近 0 的數換成 +0.0。 */
    static double clean(double value, String what) throws NumericalException {
        if (!Double.isFinite(value)) {
            throw new NumericalException(what + "不是有限數");
        }
        return snap(value);
    }

    /** 給不能丟出受檢例外的衍生計算使用：非有限數丟出 {@link ArithmeticException}。 */
    static double cleanUnchecked(double value, String what) {
        if (!Double.isFinite(value)) {
            throw new ArithmeticException(what + "不是有限數");
        }
        return snap(value);
    }
}
