package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.fail;

import java.util.ArrayList;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/** 各測試共用的求解與比對工具。 */
final class Checks {

    private Checks() {
    }

    /** 與封閉解比對：|實際 − 期望| ≤ 1e-12 + 1e-9 × |期望|。 */
    static void assertClose(double expected, double actual, String what) {
        double tolerance = 1e-12 + 1e-9 * Math.abs(expected);
        assertTrue(
                Math.abs(actual - expected) <= tolerance,
                () -> what + "：期望 " + expected + "，實際 " + actual);
    }

    /**
     * 求解一個應該成功的模型，並順便檢查兩件每個成功案例都必須成立的事：
     * 結果裡沒有 −0.0 或非有限數，以及整體平衡。
     */
    static AnalysisResult solve(StructureModel model) {
        AnalysisResult result;
        try {
            result = Analysis.solve(model);
        } catch (AnalysisException e) {
            return fail("預期可以求解，卻得到 " + e, e);
        }
        assertEquals(model.kind(), result.kind());
        assertClean(result);
        assertInEquilibrium(model, result);
        return result;
    }

    /** 結果中的每一個數都必須是有限數，而且不可以是 −0.0，也不可以是絕對值小於 1e-12 的非零數。 */
    static void assertClean(AnalysisResult result) {
        for (double value : allNumbers(result)) {
            assertCleanNumber(value);
        }
    }

    static void assertCleanNumber(double value) {
        assertTrue(Double.isFinite(value), () -> "出現非有限數：" + value);
        assertTrue(Double.doubleToRawLongBits(value) != Double.doubleToRawLongBits(-0.0), "出現 -0.0");
        assertTrue(value == 0.0 || Math.abs(value) >= 1e-12, () -> "小於 1e-12 的數沒有歸零：" + value);
    }

    private static List<Double> allNumbers(AnalysisResult result) {
        List<Double> numbers = new ArrayList<>();
        for (NodeDisplacement d : result.displacements()) {
            numbers.addAll(List.of(d.ux(), d.uy(), d.rz()));
        }
        for (Reaction r : result.reactions()) {
            numbers.addAll(List.of(r.rx(), r.ry(), r.mz()));
        }
        for (MemberResult m : result.members()) {
            numbers.addAll(List.of(
                    m.length(), m.axial(), m.stress(),
                    m.shearStart(), m.momentStart(), m.shearEnd(), m.momentEnd()));
        }
        return numbers;
    }

    /**
     * 規格第 8 節的整體平衡檢查：ΣFx、ΣFy（外力加反力）與對原點的力矩和，
     * 絕對值都 ≤ 1e-6 × max(1, 最大外力絕對值)。
     *
     * <p>這裡刻意不使用核心自己的 {@link AnalysisResult#equilibriumResidual(StructureModel)}，
     * 而是直接由模型與反力重算一次，核心的那一份算錯時才抓得到；最後再確認兩邊的數字一致。
     * 外力只算真正進入計算的部分：沒有連到桿件的節點上的載重不算，桁架不算 {@code m}，梁不算 {@code fx}。
     */
    static void assertInEquilibrium(StructureModel model, AnalysisResult result) {
        double[] sums = equilibriumSums(model, result);
        double tolerance = 1e-6 * Math.max(1.0, sums[3]);
        assertTrue(Math.abs(sums[0]) <= tolerance, () -> "ΣFx 不平衡：" + sums[0] + "（上限 " + tolerance + "）");
        assertTrue(Math.abs(sums[1]) <= tolerance, () -> "ΣFy 不平衡：" + sums[1] + "（上限 " + tolerance + "）");
        assertTrue(Math.abs(sums[2]) <= tolerance, () -> "ΣM 不平衡：" + sums[2] + "（上限 " + tolerance + "）");

        EquilibriumResidual residual = result.equilibriumResidual(model);
        assertTrue(Math.abs(residual.fx() - sums[0]) <= tolerance, () -> "equilibriumResidual 的 ΣFx 與獨立計算不符：" + residual);
        assertTrue(Math.abs(residual.fy() - sums[1]) <= tolerance, () -> "equilibriumResidual 的 ΣFy 與獨立計算不符：" + residual);
        assertTrue(Math.abs(residual.moment() - sums[2]) <= tolerance, () -> "equilibriumResidual 的 ΣM 與獨立計算不符：" + residual);
    }

    /**
     * 由模型的載重與結果的反力直接加總，回傳 {ΣFx, ΣFy, 對原點的 ΣM, 最大外力絕對值}。
     *
     * <p>力矩和：{@code Σ(x·Fy − y·Fx)}，梁再加上節點彎矩與反力矩。
     */
    static double[] equilibriumSums(StructureModel model, AnalysisResult result) {
        boolean truss = model.kind() == StructureKind.TRUSS;
        Map<Integer, Node> nodeById = new HashMap<>();
        for (Node node : model.nodes()) {
            nodeById.putIfAbsent(node.id(), node);
        }
        Set<Integer> connected = new HashSet<>();
        for (Member member : model.members()) {
            connected.add(member.start());
            connected.add(member.end());
        }

        // 規格第 4 節：同一節點的多筆載重先相加，之後才是一筆「外力」。
        Map<Integer, double[]> loadByNode = new LinkedHashMap<>();
        double largestEntry = 0.0;
        for (NodalLoad load : model.loads()) {
            if (!connected.contains(load.node())) {
                continue;
            }
            double fx = truss ? load.fx() : 0.0;
            double fy = load.fy();
            double m = truss ? 0.0 : load.m();
            double[] total = loadByNode.computeIfAbsent(load.node(), id -> new double[3]);
            total[0] += fx;
            total[1] += fy;
            total[2] += m;
            largestEntry = Math.max(largestEntry, Math.max(Math.abs(fx), Math.max(Math.abs(fy), Math.abs(m))));
        }

        double sumFx = 0.0;
        double sumFy = 0.0;
        double sumMoment = 0.0;
        double largestMerged = 0.0;
        for (Map.Entry<Integer, double[]> entry : loadByNode.entrySet()) {
            Node node = nodeById.get(entry.getKey());
            double fx = entry.getValue()[0];
            double fy = entry.getValue()[1];
            double m = entry.getValue()[2];
            sumFx += fx;
            sumFy += fy;
            sumMoment += node.x() * fy - node.y() * fx + m;
            largestMerged = Math.max(largestMerged, Math.max(Math.abs(fx), Math.max(Math.abs(fy), Math.abs(m))));
        }
        // 「最大外力」可以讀成逐筆載重的最大值，也可以讀成同節點相加之後的最大值；取較嚴格（較小）的那一個。
        double largest = Math.min(largestEntry, largestMerged);
        for (Reaction reaction : result.reactions()) {
            Node node = nodeById.get(reaction.node());
            assertTrue(node != null, () -> "反力的節點 " + reaction.node() + " 不在模型中");
            sumFx += reaction.rx();
            sumFy += reaction.ry();
            sumMoment += node.x() * reaction.ry() - node.y() * reaction.rx() + reaction.mz();
        }
        return new double[] {sumFx, sumFy, sumMoment, largest};
    }

    static NodeDisplacement displacement(AnalysisResult result, int node) {
        return result.displacements().stream()
                .filter(d -> d.node() == node)
                .findFirst()
                .orElseThrow(() -> new AssertionError("結果中沒有節點 " + node + " 的位移"));
    }

    static Reaction reaction(AnalysisResult result, int node) {
        return result.reactions().stream()
                .filter(r -> r.node() == node)
                .findFirst()
                .orElseThrow(() -> new AssertionError("結果中沒有節點 " + node + " 的反力"));
    }

    static MemberResult member(AnalysisResult result, int member) {
        return result.members().stream()
                .filter(m -> m.member() == member)
                .findFirst()
                .orElseThrow(() -> new AssertionError("結果中沒有桿件 " + member));
    }

    /** 把一串問題轉成代碼的集合，方便用 contains 斷言。 */
    static Set<IssueCode> codes(List<ValidationIssue> issues) {
        Set<IssueCode> codes = EnumSet.noneOf(IssueCode.class);
        for (ValidationIssue issue : issues) {
            codes.add(issue.code());
        }
        return codes;
    }

    static void assertDisplacement(AnalysisResult result, int node, double ux, double uy, double rz) {
        NodeDisplacement d = displacement(result, node);
        assertClose(ux, d.ux(), "節點 " + node + " ux");
        assertClose(uy, d.uy(), "節點 " + node + " uy");
        assertClose(rz, d.rz(), "節點 " + node + " rz");
    }

    static void assertReaction(AnalysisResult result, int node, double rx, double ry, double mz) {
        Reaction r = reaction(result, node);
        assertClose(rx, r.rx(), "節點 " + node + " rx");
        assertClose(ry, r.ry(), "節點 " + node + " ry");
        assertClose(mz, r.mz(), "節點 " + node + " mz");
    }

    static void assertBeamMember(
            AnalysisResult result, int member, double shearStart, double momentStart, double shearEnd, double momentEnd) {
        MemberResult m = member(result, member);
        assertClose(shearStart, m.shearStart(), "桿件 " + member + " shearStart");
        assertClose(momentStart, m.momentStart(), "桿件 " + member + " momentStart");
        assertClose(shearEnd, m.shearEnd(), "桿件 " + member + " shearEnd");
        assertClose(momentEnd, m.momentEnd(), "桿件 " + member + " momentEnd");
        assertEquals(0.0, m.axial());
        assertEquals(0.0, m.stress());
    }

    static void assertTrussMember(AnalysisResult result, int member, double length, double axial, double stress) {
        MemberResult m = member(result, member);
        assertClose(length, m.length(), "桿件 " + member + " length");
        assertClose(axial, m.axial(), "桿件 " + member + " axial");
        assertClose(stress, m.stress(), "桿件 " + member + " stress");
        assertEquals(0.0, m.shearStart());
        assertEquals(0.0, m.momentStart());
        assertEquals(0.0, m.shearEnd());
        assertEquals(0.0, m.momentEnd());
    }
}
