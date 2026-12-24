/// 倍精度、部分選主元的高斯消去法。
///
/// 矩陣以列優先（row-major）的一維陣列儲存：第 `r` 列第 `c` 行在 `r * n + c`。
struct LinearSolver {
    /// 求解失敗的原因。
    enum Failure: Error, Equatable {
        /// 消去到第 `column` 行時找不到夠大的主元，矩陣視為奇異。
        case singular(column: Int)
        /// 矩陣或右端向量的大小與維度不符。
        case dimensionMismatch
    }

    /// 奇異判定的相對門檻：`|主元| ≤ pivotTolerance × |該欄原始對角元素|` 時視為奇異。
    static let pivotTolerance = 1e-9

    /// 解 `A · x = b`。
    ///
    /// - Parameters:
    ///   - matrix: `n × n` 的係數矩陣，列優先。
    ///   - rhs: 長度為 `n` 的右端向量。
    ///   - dimension: 維度 `n`；為 0 時回傳空陣列。
    /// - Returns: 解向量 `x`。
    static func solve(matrix: [Double], rhs: [Double], dimension n: Int) throws(Failure) -> [Double] {
        guard n >= 0, rhs.count == n, matrix.count == n * n else { throw .dimensionMismatch }
        guard n > 0 else { return [] }

        var a = matrix
        var b = rhs

        // 門檻以「這一欄」原始的對角元素為基準。位移與轉角、長桿與短桿的剛度可以差很多個數量級，
        // 若和整個矩陣的最大值比，極短的梁段接長梁段這種穩定的結構會被誤判為不穩定。
        let diagonal = (0..<n).map { abs(matrix[$0 * n + $0]) }

        for column in 0..<n {
            // 部分選主元：在這一行、對角線以下（含）找絕對值最大的元素
            var pivotRow = column
            var pivotMagnitude = abs(a[column * n + column])
            for row in (column + 1)..<n {
                let magnitude = abs(a[row * n + column])
                if magnitude > pivotMagnitude {
                    pivotMagnitude = magnitude
                    pivotRow = row
                }
            }
            if pivotMagnitude <= pivotTolerance * diagonal[column] {
                throw .singular(column: column)
            }
            if pivotRow != column {
                for index in column..<n {
                    a.swapAt(column * n + index, pivotRow * n + index)
                }
                b.swapAt(column, pivotRow)
            }

            let pivot = a[column * n + column]
            for row in (column + 1)..<n {
                let factor = a[row * n + column] / pivot
                if factor == 0 { continue }
                a[row * n + column] = 0
                for index in (column + 1)..<n {
                    a[row * n + index] -= factor * a[column * n + index]
                }
                b[row] -= factor * b[column]
            }
        }

        // 回代
        var x = [Double](repeating: 0, count: n)
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sum = b[row]
            for index in (row + 1)..<n {
                sum -= a[row * n + index] * x[index]
            }
            x[row] = sum / a[row * n + row]
        }
        return x
    }
}
