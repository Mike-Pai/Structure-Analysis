package com.mikepai.structureanalysis.core;

import java.util.Objects;

/**
 * 稠密線性方程組 {@code A·x = b} 的求解器：倍精度、部分選主元（partial pivoting）的高斯消去。
 *
 * <p>這個 App 的結構規模很小（幾十個自由度），不需要稀疏矩陣或外部線性代數函式庫。
 */
public final class LinearSolver {

    /**
     * 奇異判定的相對門檻：消去到某一欄時，若 |主元| ≤ 這個值 × |該欄原始的對角元素|，就判定矩陣奇異。
     *
     * <p>以各欄自己的對角元素為基準，而不是整個矩陣的最大值：位移與轉角、長桿與短桿的剛度可以差很多個
     * 數量級，和最大值比會把「極短的梁段接很長的梁段」這種穩定的結構誤判為不穩定。
     */
    public static final double SINGULARITY_TOLERANCE = 1e-9;

    private LinearSolver() {
    }

    /**
     * 解 {@code A·x = b}。
     *
     * <p>每一欄都選該欄中絕對值最大的元素當主元（只換列、不換欄），所以即使對角線上是 0 或很小的數
     * 也能正確求解。傳入的陣列不會被修改。0×0 的方程組是合法的，回傳長度為 0 的陣列。
     *
     * @param matrix 係數矩陣 A，n×n，以列為主（{@code matrix[row][column]}）
     * @param rhs 右手邊向量 b，長度 n
     * @return 解 x，長度 n，順序與未知數（A 的欄）相同
     * @throws NullPointerException 參數或任何一列為 {@code null}
     * @throws IllegalArgumentException 矩陣不是方陣、大小與 {@code rhs} 不符，或輸入含有非有限數
     * @throws SingularMatrixException 矩陣奇異；{@link SingularMatrixException#column()} 是出問題的那一欄
     * @throws ArithmeticException 計算過程溢位，解出現非有限數
     */
    public static double[] solve(double[][] matrix, double[] rhs) {
        Objects.requireNonNull(matrix, "matrix");
        Objects.requireNonNull(rhs, "rhs");
        int n = rhs.length;
        double[][] a = copyChecked(matrix, n);
        double[] b = rhs.clone();
        for (double value : b) {
            if (!Double.isFinite(value)) {
                throw new IllegalArgumentException("rhs 含有非有限數");
            }
        }

        double[] threshold = new double[n];
        for (int i = 0; i < n; i++) {
            threshold[i] = SINGULARITY_TOLERANCE * Math.abs(a[i][i]);
        }

        // 前進消去
        for (int k = 0; k < n; k++) {
            int pivotRow = k;
            double pivotMagnitude = Math.abs(a[k][k]);
            for (int i = k + 1; i < n; i++) {
                double magnitude = Math.abs(a[i][k]);
                if (magnitude > pivotMagnitude) {
                    pivotMagnitude = magnitude;
                    pivotRow = i;
                }
            }
            if (pivotMagnitude <= threshold[k]) {
                throw new SingularMatrixException(k);
            }
            if (!Double.isFinite(pivotMagnitude)) {
                throw new ArithmeticException("主元不是有限數（計算過程溢位）");
            }
            if (pivotRow != k) {
                double[] rowSwap = a[k];
                a[k] = a[pivotRow];
                a[pivotRow] = rowSwap;
                double valueSwap = b[k];
                b[k] = b[pivotRow];
                b[pivotRow] = valueSwap;
            }
            for (int i = k + 1; i < n; i++) {
                double factor = a[i][k] / a[k][k];
                a[i][k] = 0.0;
                if (factor == 0.0) {
                    continue;
                }
                for (int j = k + 1; j < n; j++) {
                    a[i][j] -= factor * a[k][j];
                }
                b[i] -= factor * b[k];
            }
        }

        // 回代
        double[] x = new double[n];
        for (int i = n - 1; i >= 0; i--) {
            double sum = b[i];
            for (int j = i + 1; j < n; j++) {
                sum -= a[i][j] * x[j];
            }
            x[i] = sum / a[i][i];
            if (!Double.isFinite(x[i])) {
                throw new ArithmeticException("解出現非有限數（計算過程溢位）");
            }
        }
        return x;
    }

    private static double[][] copyChecked(double[][] matrix, int n) {
        if (matrix.length != n) {
            throw new IllegalArgumentException("矩陣有 " + matrix.length + " 列，但 rhs 長度是 " + n);
        }
        double[][] copy = new double[n][];
        for (int i = 0; i < n; i++) {
            double[] row = Objects.requireNonNull(matrix[i], "matrix 的列不可為 null");
            if (row.length != n) {
                throw new IllegalArgumentException("矩陣不是方陣：第 " + i + " 列長度是 " + row.length);
            }
            for (double value : row) {
                if (!Double.isFinite(value)) {
                    throw new IllegalArgumentException("矩陣含有非有限數");
                }
            }
            copy[i] = row.clone();
        }
        return copy;
    }
}
