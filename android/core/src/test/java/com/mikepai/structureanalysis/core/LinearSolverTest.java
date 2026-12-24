package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertThrows;

import java.util.Random;
import org.junit.jupiter.api.Test;

/** 規格第 6 節第 4 點：部分選主元的高斯消去與奇異判定。 */
class LinearSolverTest {

    private static final double EPS = 1e-12;

    @Test
    void solvesIdentity() {
        double[] x = LinearSolver.solve(new double[][] {{1, 0}, {0, 1}}, new double[] {3, -4});
        assertArrayEquals(new double[] {3, -4}, x, EPS);
    }

    @Test
    void solvesGeneralSystem() {
        // 2x + y − z = 8；−3x − y + 2z = −11；−2x + y + 2z = −3 → (2, 3, −1)
        double[][] a = {{2, 1, -1}, {-3, -1, 2}, {-2, 1, 2}};
        double[] x = LinearSolver.solve(a, new double[] {8, -11, -3});
        assertArrayEquals(new double[] {2, 3, -1}, x, EPS);
    }

    @Test
    void emptySystemIsLegal() {
        assertEquals(0, LinearSolver.solve(new double[0][0], new double[0]).length);
    }

    @Test
    void zeroOnLeadingDiagonalNeedsRowExchange() {
        // 第一個對角元素是 0：不選主元的消去法第一步就會除以 0。
        double[][] a = {{0, 2, 1}, {1, 1, 0}, {2, 0, 3}};
        double[] x = LinearSolver.solve(a, new double[] {7, 3, 11});
        assertArrayEquals(new double[] {1, 2, 3}, x, EPS);
    }

    @Test
    void permutationMatrixIsNotSingular() {
        // 對角線全是 0，但矩陣是可逆的。
        double[][] a = {{0, 1}, {1, 0}};
        assertArrayEquals(new double[] {5, 4}, LinearSolver.solve(a, new double[] {4, 5}), EPS);

        double[][] cyclic = {{0, 0, 2}, {3, 0, 0}, {0, 4, 0}};
        assertArrayEquals(new double[] {1, 1, 1}, LinearSolver.solve(cyclic, new double[] {2, 3, 4}), EPS);
    }

    @Test
    void tinyLeadingPivotDoesNotDestroyAccuracy() {
        // 不換列的話會用 1e-20 當主元，x[0] 會被算成 0。
        double[][] a = {{1e-20, 1}, {1, 1}};
        double[] x = LinearSolver.solve(a, new double[] {1, 2});
        assertArrayEquals(new double[] {1, 1}, x, 1e-12);
    }

    @Test
    void doesNotModifyItsArguments() {
        double[][] a = {{0, 2}, {4, 1}};
        double[] b = {2, 9};
        LinearSolver.solve(a, b);
        assertArrayEquals(new double[] {0, 2}, a[0]);
        assertArrayEquals(new double[] {4, 1}, a[1]);
        assertArrayEquals(new double[] {2, 9}, b);
    }

    @Test
    void randomSystemsLeaveSmallResiduals() {
        Random random = new Random(20261224L);
        for (int n = 1; n <= 24; n++) {
            double[][] a = new double[n][n];
            double[] expected = new double[n];
            for (int i = 0; i < n; i++) {
                expected[i] = random.nextDouble() * 20 - 10;
                for (int j = 0; j < n; j++) {
                    a[i][j] = random.nextDouble() * 2 - 1;
                }
            }
            // 加強對角線，確保矩陣條件良好；再把前兩列對調，讓第一個主元一定要靠換列取得。
            for (int i = 0; i < n; i++) {
                a[i][i] += n;
            }
            if (n >= 2) {
                double[] swap = a[0];
                a[0] = a[1];
                a[1] = swap;
            }
            double[] b = new double[n];
            for (int i = 0; i < n; i++) {
                for (int j = 0; j < n; j++) {
                    b[i] += a[i][j] * expected[j];
                }
            }
            assertArrayEquals(expected, LinearSolver.solve(a, b), 1e-9, "n = " + n);
        }
    }

    @Test
    void singularMatrixReportsPivotColumn() {
        // 第二列是第一列的 2 倍。
        SingularMatrixException e = assertThrows(
                SingularMatrixException.class,
                () -> LinearSolver.solve(new double[][] {{1, 2}, {2, 4}}, new double[] {1, 2}));
        assertEquals(1, e.column());
    }

    @Test
    void zeroMatrixIsSingularInFirstColumn() {
        SingularMatrixException e = assertThrows(
                SingularMatrixException.class,
                () -> LinearSolver.solve(new double[2][2], new double[] {0, 0}));
        assertEquals(0, e.column());
    }

    @Test
    void zeroColumnIsReported() {
        double[][] a = {{1, 0, 0}, {0, 0, 0}, {0, 0, 1}};
        SingularMatrixException e = assertThrows(
                SingularMatrixException.class, () -> LinearSolver.solve(a, new double[] {1, 0, 1}));
        assertEquals(1, e.column());
    }

    @Test
    void singularityThresholdIsRelativeToTheColumnsOwnDiagonal() {
        // 整個矩陣放大或縮小都不影響判定。消去後的主元約為原始對角元素的 5e-10 倍 → 奇異；1e-6 倍 → 可以解。
        for (double scale : new double[] {1e-20, 1, 1e20}) {
            double[][] nearlySingular = {{scale, scale}, {scale, scale * (1 + 5e-10)}};
            SingularMatrixException e = assertThrows(
                    SingularMatrixException.class,
                    () -> LinearSolver.solve(nearlySingular, new double[] {scale, scale}));
            assertEquals(1, e.column());

            double[][] wellSeparated = {{scale, scale}, {scale, scale * (1 + 1e-6)}};
            double[] x = LinearSolver.solve(wellSeparated, new double[] {2 * scale, scale * (2 + 1e-6)});
            assertArrayEquals(new double[] {1, 1}, x, 1e-6);
        }
        assertEquals(1e-9, LinearSolver.SINGULARITY_TOLERANCE);
    }

    @Test
    void badlyScaledColumnsAreNotSingular() {
        // 各欄的剛度相差 18 個數量級，但彼此獨立：不是奇異矩陣。
        double[][] a = {{1e9, 0}, {0, 1e-9}};
        assertArrayEquals(new double[] {1, 1}, LinearSolver.solve(a, new double[] {1e9, 1e-9}), EPS);
    }

    @Test
    void thresholdUsesTheMagnitudeOfNegativeDiagonals() {
        // 對角元素是負的：門檻要用絕對值算，否則門檻會是負數，任何主元都不會被判成奇異。
        double[][] nearlySingular = {{-1, -1}, {-1, -1 - 5e-10}};
        SingularMatrixException e = assertThrows(
                SingularMatrixException.class, () -> LinearSolver.solve(nearlySingular, new double[] {1, 1}));
        assertEquals(1, e.column());

        // 負定但條件良好的矩陣照常求解。
        double[][] negativeDefinite = {{-2, 0}, {0, -1}};
        assertArrayEquals(new double[] {-1, -2}, LinearSolver.solve(negativeDefinite, new double[] {2, 2}), EPS);
    }

    @Test
    void pivotIsChosenByMagnitudeNotBySignedValue() {
        // 第一欄絕對值最大的是 −1：要換列用它當主元，不可以因為它是負的就留下 1e-10。
        // 1e-10·x + y = 1、−x + y = 0 → x = y = 1 / (1 + 1e-10)
        double[][] a = {{1e-10, 1}, {-1, 1}};
        double expected = 1 / (1 + 1e-10);
        assertArrayEquals(new double[] {expected, expected}, LinearSolver.solve(a, new double[] {1, 0}), EPS);
    }

    @Test
    void singularMatrixExceptionIsAnArithmeticException() {
        SingularMatrixException e = new SingularMatrixException(3);
        assertInstanceOf(ArithmeticException.class, e);
        assertEquals(3, e.column());
        assertFalse(e.getMessage().isEmpty());
    }

    @Test
    void overflowIsReportedInsteadOfReturningInfinity() {
        double[][] a = {{1e-200, 0}, {0, 1e-200}};
        ArithmeticException e = assertThrows(
                ArithmeticException.class, () -> LinearSolver.solve(a, new double[] {1e200, 1e200}));
        assertFalse(e instanceof SingularMatrixException);
    }

    @Test
    void rejectsMalformedInput() {
        assertThrows(NullPointerException.class, () -> LinearSolver.solve(null, new double[0]));
        assertThrows(NullPointerException.class, () -> LinearSolver.solve(new double[0][0], null));
        assertThrows(NullPointerException.class, () -> LinearSolver.solve(new double[][] {null}, new double[1]));
        assertThrows(IllegalArgumentException.class,
                () -> LinearSolver.solve(new double[][] {{1, 2}, {3, 4}}, new double[] {1}));
        assertThrows(IllegalArgumentException.class,
                () -> LinearSolver.solve(new double[][] {{1, 2}, {3}}, new double[] {1, 2}));
        assertThrows(IllegalArgumentException.class,
                () -> LinearSolver.solve(new double[][] {{Double.NaN}}, new double[] {1}));
        assertThrows(IllegalArgumentException.class,
                () -> LinearSolver.solve(new double[][] {{1}}, new double[] {Double.POSITIVE_INFINITY}));
    }
}
