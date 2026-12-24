package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import org.junit.jupiter.api.Test;

/** 規格第 6 節：輸出前的數值整理。門檻兩側與正負號都要固定住。 */
class NumbersTest {

    private static final double THRESHOLD = 1e-12;

    /** 規格寫的是「小於」1e-12 才歸零：剛好等於門檻的值要原樣保留。 */
    @Test
    void snapKeepsValuesAtOrAboveTheThreshold() {
        assertEquals(THRESHOLD, Numbers.snap(THRESHOLD));
        assertEquals(-THRESHOLD, Numbers.snap(-THRESHOLD));
        assertEquals(2e-12, Numbers.snap(2e-12));
        assertEquals(-2e-12, Numbers.snap(-2e-12));
        assertEquals(123.456, Numbers.snap(123.456));
        assertEquals(-1e300, Numbers.snap(-1e300));
    }

    /** assertEquals 以位元比較 double，所以這裡同時確認結果是 +0.0 而不是 −0.0。 */
    @Test
    void snapTurnsSmallerValuesIntoPositiveZero() {
        assertEquals(0.0, Numbers.snap(Math.nextDown(THRESHOLD)));
        assertEquals(0.0, Numbers.snap(-Math.nextDown(THRESHOLD)));
        assertEquals(0.0, Numbers.snap(5e-13));
        assertEquals(0.0, Numbers.snap(-5e-13));
        assertEquals(0.0, Numbers.snap(Double.MIN_VALUE));
        assertEquals(0.0, Numbers.snap(-0.0));
        assertEquals(0.0, Numbers.snap(0.0));
    }

    @Test
    void cleanRejectsNonFiniteValues() throws NumericalException {
        assertEquals(0.0, Numbers.clean(-0.0, "值"));
        assertEquals(1.5, Numbers.clean(1.5, "值"));
        for (double bad : new double[] {Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY}) {
            NumericalException checked = assertThrows(NumericalException.class, () -> Numbers.clean(bad, "位移 ux"));
            assertEquals("位移 ux不是有限數", checked.getMessage());
            ArithmeticException unchecked =
                    assertThrows(ArithmeticException.class, () -> Numbers.cleanUnchecked(bad, "ΣM"));
            assertEquals("ΣM不是有限數", unchecked.getMessage());
        }
        assertEquals(0.0, Numbers.cleanUnchecked(-1e-13, "值"));
        assertEquals(-1e-11, Numbers.cleanUnchecked(-1e-11, "值"));
    }

    @Test
    void distanceIsEuclidean() {
        assertEquals(5.0, Numbers.distance(new Node(1, 1, 1), new Node(2, 4, 5)));
        assertEquals(5.0, Numbers.distance(new Node(2, 4, 5), new Node(1, 1, 1)));
        assertEquals(0.0, Numbers.distance(new Node(1, -2, 7), new Node(2, -2, 7)));
        // 座標很大時平方會溢位，距離本身沒有：不可以算成 Infinity。
        assertEquals(5e200, Numbers.distance(new Node(1, 0, 0), new Node(2, 3e200, 4e200)), 1e186);
    }
}
