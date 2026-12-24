import Testing

@testable import StructureKit

@Suite("線性方程組求解")
struct LinearSolverTests {
    @Test("2×2")
    func twoByTwo() throws {
        let x = try LinearSolver.solve(matrix: [2, 1, 1, 3], rhs: [3, 5], dimension: 2)
        #expect(isClose(x[0], 0.8))
        #expect(isClose(x[1], 1.4))
    }

    @Test("3×3")
    func threeByThree() throws {
        let matrix: [Double] = [
            4, -2, 1,
            -2, 4, -2,
            1, -2, 4,
        ]
        let x = try LinearSolver.solve(matrix: matrix, rhs: [11, -16, 17], dimension: 3)
        #expect(isClose(x[0], 1))
        #expect(isClose(x[1], -2))
        #expect(isClose(x[2], 3))
    }

    @Test("對角線第一個元素是 0：必須交換列")
    func zeroLeadingPivot() throws {
        let x = try LinearSolver.solve(matrix: [0, 1, 1, 0], rhs: [2, 3], dimension: 2)
        #expect(x == [3, 2])
    }

    @Test("消去途中出現 0 主元：必須交換列")
    func zeroPivotDuringElimination() throws {
        // 第一步消去後，(1,1) 位置變成 0
        let matrix: [Double] = [
            1, 2, 3,
            2, 4, 5,
            3, 5, 6,
        ]
        let expected: [Double] = [1, -1, 2]
        let rhs = (0..<3).map { row in (0..<3).reduce(0.0) { $0 + matrix[row * 3 + $1] * expected[$1] } }
        let x = try LinearSolver.solve(matrix: matrix, rhs: rhs, dimension: 3)
        for index in 0..<3 {
            #expect(isClose(x[index], expected[index], relative: 1e-12))
        }
    }

    @Test("主元極小：不選主元會嚴重失準")
    func tinyLeadingPivot() throws {
        let x = try LinearSolver.solve(matrix: [1e-20, 1, 1, 1], rhs: [1, 2], dimension: 2)
        #expect(isClose(x[0], 1, relative: 1e-12))
        #expect(isClose(x[1], 1, relative: 1e-12))
    }

    @Test("排列矩陣：每一步都要交換")
    func permutationMatrix() throws {
        let matrix: [Double] = [
            0, 0, 0, 1,
            1, 0, 0, 0,
            0, 0, 1, 0,
            0, 1, 0, 0,
        ]
        let x = try LinearSolver.solve(matrix: matrix, rhs: [4, 1, 3, 2], dimension: 4)
        #expect(x == [1, 2, 3, 4])
    }

    @Test("較大的稠密矩陣與已知解比對")
    func denseSystem() throws {
        let n = 12
        var generator = SeededGenerator(seed: 42)
        var matrix = [Double](repeating: 0, count: n * n)
        for index in matrix.indices {
            matrix[index] = Double(generator.int(below: 2001)) / 100 - 10
        }
        let expected = (0..<n).map { Double($0) - 5.5 }
        let rhs = (0..<n).map { row in (0..<n).reduce(0.0) { $0 + matrix[row * n + $1] * expected[$1] } }
        let x = try LinearSolver.solve(matrix: matrix, rhs: rhs, dimension: n)
        for index in 0..<n {
            #expect(isClose(x[index], expected[index], relative: 1e-9, absolute: 1e-9))
        }
    }

    @Test("奇異矩陣：回報找不到主元的那一行")
    func singular() {
        #expect(throws: LinearSolver.Failure.singular(column: 1)) {
            try LinearSolver.solve(matrix: [1, 2, 2, 4], rhs: [1, 2], dimension: 2)
        }
        #expect(throws: LinearSolver.Failure.singular(column: 0)) {
            try LinearSolver.solve(matrix: [0, 0, 0, 0], rhs: [1, 2], dimension: 2)
        }
        #expect(throws: LinearSolver.Failure.singular(column: 0)) {
            try LinearSolver.solve(matrix: [0], rhs: [0], dimension: 1)
        }
    }

    @Test("各欄剛度相差很多個數量級不算奇異")
    func badlyScaledIsNotSingular() throws {
        let x = try LinearSolver.solve(matrix: [1e6, 0, 0, 1e-6], rhs: [1, 1], dimension: 2)
        #expect(isClose(x[0], 1e-6))
        #expect(isClose(x[1], 1e6))
    }

    @Test("門檻：消去後的主元不超過該欄原始對角元素的 1e-9 倍時視為奇異")
    func relativeThreshold() throws {
        for scale in [1e-6, 1, 1e6] {
            #expect(throws: LinearSolver.Failure.singular(column: 1)) {
                try LinearSolver.solve(matrix: [1, 1, 1, 1 + 5e-10].map { $0 * scale }, rhs: [1, 1], dimension: 2)
            }
            let x = try LinearSolver.solve(matrix: [1, 1, 1, 1 + 1e-6].map { $0 * scale }, rhs: [scale, scale], dimension: 2)
            #expect(isClose(x[0], 1))
        }
        // 對角元素為 0 時門檻是 0：只要選得到非零主元就能解
        #expect(try LinearSolver.solve(matrix: [0, 2, 4, 0], rhs: [2, 4], dimension: 2) == [1, 1])
    }

    @Test("0×0：回傳空陣列")
    func emptySystem() throws {
        #expect(try LinearSolver.solve(matrix: [], rhs: [], dimension: 0) == [])
    }

    @Test("大小不符")
    func dimensionMismatch() {
        #expect(throws: LinearSolver.Failure.dimensionMismatch) {
            try LinearSolver.solve(matrix: [1, 2, 3], rhs: [1, 2], dimension: 2)
        }
        #expect(throws: LinearSolver.Failure.dimensionMismatch) {
            try LinearSolver.solve(matrix: [1, 2, 3, 4], rhs: [1], dimension: 2)
        }
        #expect(throws: LinearSolver.Failure.dimensionMismatch) {
            try LinearSolver.solve(matrix: [], rhs: [], dimension: -1)
        }
    }
}
