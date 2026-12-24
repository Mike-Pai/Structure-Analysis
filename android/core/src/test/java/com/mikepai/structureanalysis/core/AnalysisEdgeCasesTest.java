package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.assertClose;
import static com.mikepai.structureanalysis.core.Checks.assertDisplacement;
import static com.mikepai.structureanalysis.core.Checks.assertReaction;
import static com.mikepai.structureanalysis.core.Checks.assertTrussMember;
import static com.mikepai.structureanalysis.core.Checks.codes;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertInstanceOf;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.EnumSet;
import java.util.List;
import org.junit.jupiter.api.Test;

/** 求解流程的邊界情況：id、不穩定、全拘束、數值整理、例外。 */
class AnalysisEdgeCasesTest {

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    // ---- id 與順序 ----

    /** id 不連續、不從 1 開始、陣列順序打亂：結果與 3-4-5 桁架相同，並依 nodes／members 的順序輸出。 */
    @Test
    void nonContiguousIdsInShuffledOrder() {
        StructureModel model = truss(
                List.of(new Node(300, 4, 3), new Node(7, 0, 0), new Node(42, 4, 0)),
                List.of(Member.of(90, 7, 300), Member.of(5, 42, 300), Member.of(61, 42, 7)),
                List.of(new Support(42, SupportType.ROLLER_X), new Support(7, SupportType.PIN)),
                List.of(NodalLoad.force(300, 8, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 300, 3.8e-4, -9e-5, 0);
        assertDisplacement(result, 7, 0, 0, 0);
        assertDisplacement(result, 42, 0, 0, 0);
        assertTrussMember(result, 90, 5.0, 10.0, 10.0);
        assertTrussMember(result, 5, 3.0, -6.0, -6.0);
        assertTrussMember(result, 61, 4.0, 0.0, 0.0);
        assertReaction(result, 7, -8, -6, 0);
        assertReaction(result, 42, 0, 6, 0);

        assertEquals(List.of(300, 7, 42), result.displacements().stream().map(NodeDisplacement::node).toList());
        assertEquals(List.of(7, 42), result.reactions().stream().map(Reaction::node).toList());
        assertEquals(List.of(90, 5, 61), result.members().stream().map(MemberResult::member).toList());
    }

    /** 同樣的做法用在梁上：節點由右到左排列、id 很大。 */
    @Test
    void nonContiguousIdsOnBeam() {
        double p = 12.0;
        double l = 6.0;
        StructureModel model = beam(
                List.of(new Node(9000, l, 0), new Node(15, l / 2, 0), new Node(404, 0, 0)),
                List.of(Member.of(77, 9000, 15), Member.of(3, 15, 404)),
                List.of(new Support(9000, SupportType.ROLLER_X), new Support(404, SupportType.PIN)),
                List.of(NodalLoad.force(15, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 15, 0, -p * l * l * l / (48 * 2000.0), 0);
        assertReaction(result, 404, 0, p / 2, 0);
        assertReaction(result, 9000, 0, p / 2, 0);
        // 桿件 77 在右半（x = 3–6），桿件 3 在左半（x = 0–3）；Start 一律是 x 較小的那端。
        Checks.assertBeamMember(result, 77, -p / 2, p * l / 4, -p / 2, 0);
        Checks.assertBeamMember(result, 3, p / 2, 0, p / 2, p * l / 4);
        assertEquals(List.of(9000, 404), result.reactions().stream().map(Reaction::node).toList());
    }

    /** 沒有連到桿件的節點不參與計算：它的支承與載重都被忽略，也不出現在位移與反力中。 */
    @Test
    void unconnectedNodeIsIgnored() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(99, 50, 50), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(
                        new Support(1, SupportType.PIN),
                        new Support(2, SupportType.ROLLER_X),
                        new Support(99, SupportType.FIXED)),
                List.of(NodalLoad.force(3, 8, 0), NodalLoad.force(99, 1000, -1000)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(List.of(1, 2, 3), result.displacements().stream().map(NodeDisplacement::node).toList());
        assertEquals(List.of(1, 2), result.reactions().stream().map(Reaction::node).toList());
        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertReaction(result, 1, -8, -6, 0);
        assertEquals(1, result.warnings().size());
        assertEquals(IssueCode.UNCONNECTED_NODE, result.warnings().get(0).code());
        assertEquals(List.of(99), result.warnings().get(0).nodes());
    }

    // ---- K_ff 為 0×0 ----

    /** 所有自由度都被拘束是合法的：位移全為 0，反力等於負的外力。 */
    @Test
    void fullyRestrainedTruss() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 3, 4)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.PIN)),
                List.of(NodalLoad.force(2, 5, -3)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(new NodeDisplacement(1, 0.0, 0.0, 0.0), Checks.displacement(result, 1));
        assertEquals(new NodeDisplacement(2, 0.0, 0.0, 0.0), Checks.displacement(result, 2));
        assertEquals(new Reaction(1, 0.0, 0.0, 0.0), Checks.reaction(result, 1));
        assertEquals(new Reaction(2, -5.0, 3.0, 0.0), Checks.reaction(result, 2));
        assertEquals(new MemberResult(1, 5.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0), Checks.member(result, 1));
        assertEquals(List.of(), result.warnings());
    }

    @Test
    void fullyRestrainedBeam() {
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED), new Support(2, SupportType.FIXED)),
                List.of(new NodalLoad(2, 0, -4, 2)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(new NodeDisplacement(2, 0.0, 0.0, 0.0), Checks.displacement(result, 2));
        assertEquals(new Reaction(1, 0.0, 0.0, 0.0), Checks.reaction(result, 1));
        assertEquals(new Reaction(2, 0.0, 4.0, -2.0), Checks.reaction(result, 2));
        assertEquals(new MemberResult(1, 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0), Checks.member(result, 1));
    }

    // ---- 不穩定 ----

    /** 三個節點共線：中間節點在垂直方向完全沒有剛度，主元剛好是 0。 */
    @Test
    void collinearTrussIsUnstableAtTheMiddleNode() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 1, 0), new Node(3, 2, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(2, 0, -1)));
        // 驗證會過（拘束數足夠），是求解時才發現不穩定。
        assertEquals(List.of(), ModelValidator.validate(model));

        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertEquals(2, e.node());
        assertEquals(Dof.UY, e.dof());
        assertTrue(e.getMessage().contains("2"));
        assertInstanceOf(AnalysisException.class, e);
    }

    /** 沒有斜撐的四邊形：支承足夠，但結構本身是機構。 */
    @Test
    void squareWithoutDiagonalIsAMechanism() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 1, 0), new Node(3, 1, 1), new Node(4, 0, 1)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 3, 4), Member.of(4, 4, 1)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(4, 1, 0)));
        assertEquals(List.of(), ModelValidator.validate(model));

        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertTrue(List.of(2, 3, 4).contains(e.node()), () -> "節點 " + e.node());
        assertTrue(StructureKind.TRUSS.uses(e.dof()));

        // 加上斜撐就穩定了。
        StructureModel braced = truss(
                model.nodes(),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 3, 4), Member.of(4, 4, 1), Member.of(5, 1, 3)),
                model.supports(),
                model.loads());
        Checks.solve(braced);
    }

    /** 三角桁架的兩個滾支都只擋垂直方向再加一個垂直滾支：3 個拘束但水平方向可以滑動。 */
    @Test
    void trussFreeToSlideHorizontally() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 2, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(
                        new Support(1, SupportType.ROLLER_X),
                        new Support(2, SupportType.ROLLER_X),
                        new Support(3, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 1, 0)));
        assertFalse(codes(ModelValidator.validate(model)).contains(IssueCode.INSUFFICIENT_RESTRAINTS));

        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertEquals(Dof.UX, e.dof());
    }

    /** 梁分成不相連的兩段，只有左段有支承：右段可以自由移動。 */
    @Test
    void unsupportedBeamSegmentIsUnstable() {
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, 1, 0), new Node(3, 2, 0), new Node(4, 3, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 3, 4)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(4, 0, -1)));
        assertEquals(List.of(), ModelValidator.validate(model));

        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertTrue(List.of(3, 4).contains(e.node()), () -> "節點 " + e.node());
        assertTrue(StructureKind.BEAM.uses(e.dof()));
    }

    // ---- 模型錯誤 ----

    @Test
    void invalidModelCarriesAllIssues() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(8, 9, 9)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN)),
                List.of());

        InvalidModelException e = assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        assertEquals(ModelValidator.validate(model), e.issues());
        assertEquals(
                EnumSet.of(IssueCode.INSUFFICIENT_RESTRAINTS, IssueCode.UNCONNECTED_NODE, IssueCode.NO_LOADS),
                codes(e.issues()));
        assertEquals(List.of(IssueCode.INSUFFICIENT_RESTRAINTS),
                e.errors().stream().map(ValidationIssue::code).toList());
        assertTrue(e.getMessage().contains("insufficientRestraints"));
        assertFalse(e.getMessage().contains("noLoads"));
        assertThrows(UnsupportedOperationException.class, () -> e.issues().clear());
        assertThrows(UnsupportedOperationException.class, () -> e.errors().clear());
        assertInstanceOf(AnalysisException.class, e);
    }

    @Test
    void emptyModelIsInvalid() {
        StructureModel model = truss(List.of(), List.of(), List.of(), List.of());
        InvalidModelException e = assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        assertTrue(codes(e.errors()).containsAll(EnumSet.of(IssueCode.NO_NODES, IssueCode.NO_MEMBERS)));
    }

    @Test
    void solveRejectsNull() {
        assertThrows(NullPointerException.class, () -> Analysis.solve(null));
        assertThrows(NullPointerException.class, () -> new InvalidModelException(null));
        assertThrows(NullPointerException.class, () -> new UnstableStructureException(1, null));
    }

    // ---- 數值 ----

    /** 斷面性質大到剛度溢位：回報數值問題，而不是回傳 Infinity 或誤判成不穩定。 */
    @Test
    void overflowingStiffnessIsANumericalProblem() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(
                        new Member(1, 1, 2, 1e308, 1e308, 1000.0),
                        new Member(2, 2, 3, 1e308, 1e308, 1000.0),
                        new Member(3, 1, 3, 1e308, 1e308, 1000.0)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 8, 0)));
        assertEquals(List.of(), ModelValidator.validate(model));

        NumericalException e = assertThrows(NumericalException.class, () -> Analysis.solve(model));
        assertInstanceOf(AnalysisException.class, e);
        assertFalse(e.getMessage().isEmpty());
    }

    /** 位移溢位（極軟的桿件配上極大的載重）也屬於數值問題。 */
    @Test
    void overflowingDisplacementIsANumericalProblem() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(new Member(1, 1, 2, 1e-150, 1e-150, 1000.0)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 1e200, 0)));
        assertThrows(NumericalException.class, () -> Analysis.solve(model));
    }

    /** 沒有載重：照樣求解，結果全部是正的 0.0（不可以是 −0.0），並帶有 noLoads 警告。 */
    @Test
    void noLoadsGivesExactPositiveZeros() {
        StructureModel trussModel = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of());
        AnalysisResult trussResult = Checks.solve(trussModel);
        assertEquals(List.of(IssueCode.NO_LOADS), trussResult.warnings().stream().map(ValidationIssue::code).toList());
        for (NodeDisplacement d : trussResult.displacements()) {
            assertEquals(new NodeDisplacement(d.node(), 0.0, 0.0, 0.0), d);
        }
        for (Reaction r : trussResult.reactions()) {
            assertEquals(new Reaction(r.node(), 0.0, 0.0, 0.0), r);
        }
        for (MemberResult m : trussResult.members()) {
            assertEquals(new MemberResult(m.member(), m.length(), 0.0, 0.0, 0.0, 0.0, 0.0, 0.0), m);
        }

        // 梁的 momentStart = −Mi，Mi 為 0 時不整理就會得到 −0.0。
        StructureModel beamModel = beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.FIXED), new Support(3, SupportType.ROLLER_X)),
                List.of());
        AnalysisResult beamResult = Checks.solve(beamModel);
        assertEquals(List.of(IssueCode.NO_LOADS), beamResult.warnings().stream().map(ValidationIssue::code).toList());
        for (MemberResult m : beamResult.members()) {
            assertEquals(new MemberResult(m.member(), 2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0), m);
        }
        for (Reaction r : beamResult.reactions()) {
            assertEquals(new Reaction(r.node(), 0.0, 0.0, 0.0), r);
        }
    }

    /** 絕對值小於 1e-12 的結果一律輸出 0.0；剛好夠大的值要保留。 */
    @Test
    void valuesBelowThresholdAreSnappedToZero() {
        // F = 1e-9 kN、L = 2、EA = 200 000 → u = 1e-14 m（歸零）；軸力 1e-9 kN、應力 1e-9 MPa（保留）。
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 1e-9, 0)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(new NodeDisplacement(2, 0.0, 0.0, 0.0), Checks.displacement(result, 2));
        assertTrussMember(result, 1, 2.0, 1e-9, 1e-9);
        assertReaction(result, 1, -1e-9, 0, 0);

        // 載重放大 1000 倍：u = 1e-11 m，高於門檻，必須保留。
        StructureModel larger = truss(
                model.nodes(), model.members(), model.supports(), List.of(NodalLoad.force(2, 1e-6, 0)));
        assertDisplacement(Checks.solve(larger), 2, 1e-11, 0, 0);
    }

    /** 對稱結構容易算出 −0.0 或 1e-17 之類的殘值：整理後必須是乾淨的 0.0。 */
    @Test
    void symmetricStructureHasCleanZeros() {
        StructureModel model = truss(
                List.of(new Node(1, -4, 0), new Node(2, 0, 0), new Node(3, 4, 0), new Node(4, 0, -3)),
                List.of(Member.of(1, 1, 4), Member.of(2, 2, 4), Member.of(3, 3, 4)),
                List.of(
                        new Support(1, SupportType.PIN),
                        new Support(2, SupportType.PIN),
                        new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(4, 0, -179)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(0.0, Checks.displacement(result, 4).ux());
        assertEquals(0.0, Checks.reaction(result, 2).rx());
        assertEquals(0.0, Checks.displacement(result, 4).rz());
    }

    // ---- 整體平衡 ----

    @Test
    void equilibriumResidualAccountsForEveryLoadAndReaction() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 0, 3)),
                List.of(
                        Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 3, 4),
                        Member.of(4, 4, 1), Member.of(5, 1, 3), Member.of(6, 2, 4)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 25, -40), NodalLoad.force(4, -10, -15), NodalLoad.force(1, 7, 7)));
        AnalysisResult result = Checks.solve(model);

        EquilibriumResidual residual = result.equilibriumResidual(model);
        assertTrue(residual.maxAbs() <= 1e-9, residual::toString);
        Checks.assertCleanNumber(residual.fx());
        Checks.assertCleanNumber(residual.fy());
        Checks.assertCleanNumber(residual.moment());

        // 手算反力：ΣM_A = 0 → 4·R_By = 3·(25 − 10) + 4·40 → R_By = 51.25；
        // ΣFy = 0 → R_Ay = 40 + 15 − 7 − 51.25 = −3.25；ΣFx = 0 → R_Ax = −(25 − 10 + 7) = −22。
        assertReaction(result, 2, 0, 51.25, 0);
        assertReaction(result, 1, -22, -3.25, 0);

        // 拿掉一筆載重再檢查，殘差就是那筆載重（負號），證明這個檢查真的有在算。
        StructureModel withoutOneLoad = truss(
                model.nodes(), model.members(), model.supports(),
                List.of(NodalLoad.force(3, 25, -40), NodalLoad.force(1, 7, 7)));
        EquilibriumResidual broken = result.equilibriumResidual(withoutOneLoad);
        assertClose(10.0, broken.fx(), "ΣFx");
        assertClose(15.0, broken.fy(), "ΣFy");
        // 節點 4 在 (0, 3)：少掉的力矩是 x·Fy − y·Fx = 0·(−15) − 3·(−10) = 30。
        assertClose(-30.0, broken.moment(), "ΣM");
        assertClose(30.0, broken.maxAbs(), "maxAbs");
    }

    @Test
    void equilibriumResidualIncludesBeamMoments() {
        StructureModel model = beam(
                List.of(new Node(1, 1, 0), new Node(2, 3, 0), new Node(3, 6, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.FIXED), new Support(3, SupportType.ROLLER_X)),
                List.of(new NodalLoad(2, 123, -20, 15), new NodalLoad(3, 0, -5, -8)));
        AnalysisResult result = Checks.solve(model);

        EquilibriumResidual residual = result.equilibriumResidual(model);
        assertEquals(0.0, residual.fx());
        assertTrue(residual.maxAbs() <= 1e-9, residual::toString);
    }
}
