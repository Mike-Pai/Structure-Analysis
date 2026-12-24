package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

import java.util.List;
import org.junit.jupiter.api.Test;

/**
 * 測試用的整體平衡檢查（{@link Checks#assertInEquilibrium}）本身要靠得住：
 * 它是每一個可求解案例的最後一道關卡，所以用手寫的結果確認它擋得下錯的反力，
 * 而且上限不會被「其實沒有進入計算」的載重撐大。
 */
class EquilibriumCheckTest {

    private static final List<Node> NODES =
            List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(9, 50, 50));
    private static final List<Member> MEMBERS =
            List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3));
    private static final List<Support> SUPPORTS =
            List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X));

    /** 3-4-5 桁架、節點 3 受水平力 8 kN 的正確反力是 (−8, −6) 與 (0, 6)。 */
    private static AnalysisResult trussResult(Reaction first, Reaction second) {
        return new AnalysisResult(StructureKind.TRUSS, List.of(), List.of(first, second), List.of(), List.of());
    }

    private static StructureModel trussModel(List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, NODES, MEMBERS, SUPPORTS, loads);
    }

    @Test
    void acceptsCorrectReactions() {
        StructureModel model = trussModel(List.of(NodalLoad.force(3, 8, 0)));
        AnalysisResult result = trussResult(new Reaction(1, -8, -6, 0), new Reaction(2, 0, 6, 0));
        Checks.assertInEquilibrium(model, result);
        assertArrayEquals(new double[] {0, 0, 0, 8}, Checks.equilibriumSums(model, result));
    }

    @Test
    void rejectsAnErrorInAnySingleDirection() {
        StructureModel model = trussModel(List.of(NodalLoad.force(3, 8, 0)));
        // 上限是 1e-6 × 8 = 8e-6；每次只弄錯一個方向 1e-4。
        assertRejected(model, trussResult(new Reaction(1, -8.0001, -6, 0), new Reaction(2, 0, 6, 0)));
        assertRejected(model, trussResult(new Reaction(1, -8, -6.0001, 0), new Reaction(2, 0, 6, 0)));
        // 兩個垂直反力互換：ΣFx、ΣFy 仍然是 0，只有力矩和不平衡。
        assertRejected(model, trussResult(new Reaction(1, -8, 6, 0), new Reaction(2, 0, -6, 0)));
        // 反力的正負號整個弄反（忘了 R = K·D − F 的負號那一類錯誤）。
        assertRejected(model, trussResult(new Reaction(1, 8, 6, 0), new Reaction(2, 0, -6, 0)));
    }

    /** 沒有進入計算的載重不可以把上限撐大，否則真正的錯誤會被放過。 */
    @Test
    void ignoredLoadsDoNotLoosenTheLimit() {
        AnalysisResult slightlyWrong = trussResult(new Reaction(1, -8.0001, -6, 0), new Reaction(2, 0, 6, 0));
        AnalysisResult correct = trussResult(new Reaction(1, -8, -6, 0), new Reaction(2, 0, 6, 0));

        // 節點 9 沒有連到桿件：它身上的 1e9 kN 不算外力。
        StructureModel unconnected = trussModel(List.of(NodalLoad.force(3, 8, 0), NodalLoad.force(9, 1e9, 1e9)));
        Checks.assertInEquilibrium(unconnected, correct);
        assertRejected(unconnected, slightlyWrong);

        // 桁架不使用節點彎矩。
        StructureModel momentOnTruss = trussModel(List.of(new NodalLoad(3, 8, 0, 1e9)));
        Checks.assertInEquilibrium(momentOnTruss, correct);
        assertRejected(momentOnTruss, slightlyWrong);

        // 同一節點互相抵銷的兩筆大載重，相加之後才是一筆外力。
        StructureModel cancelling = trussModel(
                List.of(NodalLoad.force(3, 1e9, 0), NodalLoad.force(3, -1e9, 0), NodalLoad.force(3, 8, 0)));
        Checks.assertInEquilibrium(cancelling, correct);
        assertRejected(cancelling, slightlyWrong);
    }

    /** 梁：水平力不算，節點彎矩與反力矩要算進力矩和。 */
    @Test
    void beamCountsMomentsAndIgnoresHorizontalForce() {
        // 懸臂梁 L = 2，自由端 −10 kN 與 +3 kN·m：ry = 10、mz = 2 × 10 − 3 = 17。
        StructureModel model = new StructureModel(
                StructureKind.BEAM,
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(new NodalLoad(2, 1e9, -10, 3)));
        AnalysisResult correct = new AnalysisResult(
                StructureKind.BEAM, List.of(), List.of(new Reaction(1, 0, 10, 17)), List.of(), List.of());
        Checks.assertInEquilibrium(model, correct);
        assertArrayEquals(new double[] {0, 0, 0, 10}, Checks.equilibriumSums(model, correct));

        // 忘了節點彎矩（mz = 20）或反力矩的正負號弄反（mz = −17）都要被擋下。
        assertRejected(model, new AnalysisResult(
                StructureKind.BEAM, List.of(), List.of(new Reaction(1, 0, 10, 20)), List.of(), List.of()));
        assertRejected(model, new AnalysisResult(
                StructureKind.BEAM, List.of(), List.of(new Reaction(1, 0, 10, -17)), List.of(), List.of()));
    }

    private static void assertRejected(StructureModel model, AnalysisResult result) {
        assertThrows(AssertionError.class, () -> Checks.assertInEquilibrium(model, result));
    }
}
