package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.assertBeamMember;
import static com.mikepai.structureanalysis.core.Checks.assertClose;
import static com.mikepai.structureanalysis.core.Checks.assertDisplacement;
import static com.mikepai.structureanalysis.core.Checks.assertReaction;
import static com.mikepai.structureanalysis.core.Checks.assertTrussMember;
import static com.mikepai.structureanalysis.core.Checks.codes;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumSet;
import java.util.List;
import org.junit.jupiter.api.Test;

/**
 * 以「找碴」的角度補上的求解測試：id 與索引混用、桿件方向與陣列順序、支承上的載重、
 * 自由的自由度上不該有反力、歸零門檻與奇異門檻的兩側、−0.0、極端的 id 與數值。
 *
 * <p>每一個期望值都另外交給 Python 參考解確認過一致。
 */
class AdversarialAnalysisTest {

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    private static <T> List<T> reversed(List<T> items) {
        List<T> copy = new ArrayList<>(items);
        Collections.reverse(copy);
        return copy;
    }

    // ---- id 與索引 ----

    /**
     * 不穩定時回報的是節點的 id，不是它在陣列或自由度編號裡的位置。
     * id 不連續、順序打亂，而且 nodes 的第一筆是沒有連到桿件的節點（它不佔自由度）。
     */
    @Test
    void unstableNodeIsReportedByIdNotByPosition() {
        StructureModel model = truss(
                List.of(new Node(900, 10, 10), new Node(50, 2, 0), new Node(7, 1, 0), new Node(300, 0, 0)),
                List.of(Member.of(81, 300, 7), Member.of(12, 50, 7)),
                List.of(
                        new Support(50, SupportType.PIN),
                        new Support(300, SupportType.PIN),
                        new Support(900, SupportType.PIN)),
                List.of(NodalLoad.force(7, 0, -1)));

        // 三個節點共線，中間的節點 7 在垂直方向沒有剛度。
        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertEquals(7, e.node());
        assertEquals(Dof.UY, e.dof());
    }

    /**
     * 整個桁架可以水平滑動：自由的自由度是三個節點的 ux，消去到最後一個才發現主元是 0，
     * 所以回報的是依 nodes 順序排在最後的那個節點（規格：自由度依 nodes 的順序編號）。
     */
    @Test
    void slidingTrussReportsTheLastFreeDofInNodeOrder() {
        StructureModel model = truss(
                List.of(new Node(40, 2, 3), new Node(10, 0, 0), new Node(25, 4, 0)),
                List.of(Member.of(1, 10, 25), Member.of(2, 25, 40), Member.of(3, 10, 40)),
                List.of(
                        new Support(40, SupportType.ROLLER_X),
                        new Support(10, SupportType.ROLLER_X),
                        new Support(25, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(40, 1, 0)));

        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
        assertEquals(25, e.node());
        assertEquals(Dof.UX, e.dof());
    }

    /** id 可以是任何互不相同的整數（規格沒有對應的錯誤代碼）：負數、0、int 的上下限都照常求解。 */
    @Test
    void extremeIdsAreJustLabels() {
        int low = Integer.MIN_VALUE;
        int high = Integer.MAX_VALUE;
        StructureModel model = truss(
                List.of(new Node(low, 0, 0), new Node(0, 4, 0), new Node(high, 4, 3)),
                List.of(Member.of(-1, low, 0), Member.of(0, 0, high), Member.of(high, low, high)),
                List.of(new Support(low, SupportType.PIN), new Support(0, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(high, 8, 0)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(List.of(), result.warnings());
        assertDisplacement(result, high, 3.8e-4, -9e-5, 0);
        assertReaction(result, low, -8, -6, 0);
        assertReaction(result, 0, 0, 6, 0);
        assertTrussMember(result, -1, 4, 0, 0);
        assertTrussMember(result, 0, 3, -6, -6);
        assertTrussMember(result, high, 5, 10, 10);
    }

    /** 支承與載重都只放在沒有連到桿件的節點上：等於沒有支承、沒有載重。 */
    @Test
    void supportsAndLoadsOnlyOnUnconnectedNodesDoNotCount() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 5, 5)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(3, 1, 1)));

        InvalidModelException e = assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        assertEquals(EnumSet.of(IssueCode.NO_SUPPORTS, IssueCode.INSUFFICIENT_RESTRAINTS), codes(e.errors()));
        assertEquals(
                EnumSet.of(
                        IssueCode.NO_SUPPORTS,
                        IssueCode.INSUFFICIENT_RESTRAINTS,
                        IssueCode.UNCONNECTED_NODE,
                        IssueCode.NO_LOADS),
                codes(e.issues()));
    }

    // ---- 反力 ----

    /** 梁：直接作用在固定端上的力與彎矩不造成變形，但要從反力裡扣掉（R = K·D − F）。 */
    @Test
    void beamReactionsSubtractLoadsAppliedAtTheFixedSupport() {
        // 懸臂梁 L = 2 m、EI = 2000 kN·m²；自由端 −10 kN，固定端上另有 −7 kN 與 +3 kN·m。
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -10), new NodalLoad(1, 0, -7, 3)));
        AnalysisResult result = Checks.solve(model);

        // 位移只由自由端的載重決定：δ = PL³/3EI、θ = PL²/2EI。
        assertDisplacement(result, 1, 0, 0, 0);
        assertDisplacement(result, 2, 0, -10.0 * 8 / (3 * 2000), -10.0 * 4 / (2 * 2000));
        // ΣFy = 0 → ry = 10 + 7；對原點取力矩：2 × (−10) + 3 + mz = 0 → mz = 17。
        assertReaction(result, 1, 0, 17, 17);
        // 桿件內力不含直接作用在支承上的載重。
        assertBeamMember(result, 1, 10, -20, 10, 0);
    }

    /**
     * 滾支沒有拘束的方向不可能有反力，必須是剛好 0.0——不是「K·D − F 算出來很小」。
     * 載重很大時，後者留下的捨入殘值會超過 1e-12 的歸零門檻而被當成反力輸出。
     */
    @Test
    void unrestrainedDirectionOfASupportHasExactlyZeroReaction() {
        StructureModel trussModel = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 8.1e9, 3.3e9), NodalLoad.force(2, 7.7e9, 0)));
        AnalysisResult trussResult = Checks.solve(trussModel);
        assertEquals(0.0, Checks.reaction(trussResult, 2).rx());
        assertEquals(0.0, Checks.reaction(trussResult, 2).mz());

        // 梁的鉸支與滾支都不擋轉角：反力矩剛好是 0.0。
        StructureModel beamModel = beam(
                List.of(new Node(1, 0, 0), new Node(2, 1.3, 0), new Node(3, 4.1, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.ROLLER_X)),
                List.of(new NodalLoad(2, 0, -7.3e8, 1.9e8), new NodalLoad(1, 0, 0, 5.1e8)));
        AnalysisResult beamResult = Checks.solve(beamModel);
        assertEquals(0.0, Checks.reaction(beamResult, 1).mz());
        assertEquals(0.0, Checks.reaction(beamResult, 3).mz());
        assertEquals(0.0, Checks.reaction(beamResult, 1).rx());
    }

    // ---- 桿件方向與陣列順序 ----

    /**
     * 梁的結果以「x 較小的一端」為左端，與桿件的 start／end 怎麼寫、各陣列的順序都無關：
     * 把每支桿件的方向對調、所有陣列反過來排，位移、反力、桿件內力與取樣點都要相同。
     */
    @Test
    void beamResultsDoNotDependOnMemberDirectionOrArrayOrder() {
        List<Node> nodes =
                List.of(new Node(11, 0, 0), new Node(22, 2, 0), new Node(33, 5, 0), new Node(44, 9, 0));
        List<Member> members = List.of(
                new Member(1, 11, 22, 200, 10, 1000),
                new Member(2, 22, 33, 70, 10, 4000),
                new Member(3, 33, 44, 200, 10, 2500));
        List<Support> supports = List.of(new Support(11, SupportType.FIXED), new Support(33, SupportType.ROLLER_X));
        List<NodalLoad> loads =
                List.of(new NodalLoad(22, 0, -10, 4), NodalLoad.force(44, 0, -5), new NodalLoad(33, 0, 0, -3));
        StructureModel forward = beam(nodes, members, supports, loads);

        List<Member> flipped = new ArrayList<>();
        for (Member member : reversed(members)) {
            flipped.add(new Member(
                    member.id(), member.end(), member.start(),
                    member.elasticModulus(), member.area(), member.inertia()));
        }
        StructureModel backward = beam(reversed(nodes), flipped, reversed(supports), reversed(loads));

        AnalysisResult a = Checks.solve(forward);
        AnalysisResult b = Checks.solve(backward);

        // 右邊的外伸段是靜定的：自由端 −5 kN、長 4 m → V = 5、支承處 M = −20、自由端 M = 0。
        // 支承 33 上另有 −3 kN·m 的節點彎矩，所以支承左側的彎矩是 −23。
        for (AnalysisResult result : List.of(a, b)) {
            assertBeamMember(result, 3, 5, -20, 5, 0);
            assertClose(-23, Checks.member(result, 2).momentEnd(), "桿件 2 momentEnd");
        }

        for (Node node : nodes) {
            NodeDisplacement expected = Checks.displacement(a, node.id());
            assertDisplacement(b, node.id(), expected.ux(), expected.uy(), expected.rz());
        }
        for (Support support : supports) {
            Reaction expected = Checks.reaction(a, support.node());
            assertReaction(b, support.node(), expected.rx(), expected.ry(), expected.mz());
        }
        for (Member member : members) {
            MemberResult expected = Checks.member(a, member.id());
            assertClose(expected.length(), Checks.member(b, member.id()).length(), "桿件 " + member.id() + " length");
            assertBeamMember(
                    b, member.id(),
                    expected.shearStart(), expected.momentStart(), expected.shearEnd(), expected.momentEnd());
        }

        // 取樣點：每支桿件由左到右，與 start／end 的方向無關。
        int perMember = 5;
        List<BeamSample> samplesA = a.beamSamples(forward, perMember);
        List<BeamSample> samplesB = b.beamSamples(backward, perMember);
        assertEquals(members.size() * perMember, samplesA.size());
        assertEquals(samplesA.size(), samplesB.size());
        for (int memberIndex = 0; memberIndex < members.size(); memberIndex++) {
            // backward 的桿件順序相反，所以第 i 支桿件在 samplesB 裡是倒數第 i 組。
            int offsetA = memberIndex * perMember;
            int offsetB = (members.size() - 1 - memberIndex) * perMember;
            for (int k = 0; k < perMember; k++) {
                BeamSample expected = samplesA.get(offsetA + k);
                BeamSample actual = samplesB.get(offsetB + k);
                String what = "桿件 " + expected.member() + " 第 " + k + " 個取樣點";
                assertEquals(expected.member(), actual.member(), what);
                assertClose(expected.x(), actual.x(), what + " x");
                assertClose(expected.uy(), actual.uy(), what + " uy");
                assertClose(expected.rz(), actual.rz(), what + " rz");
                assertClose(expected.moment(), actual.moment(), what + " moment");
                assertClose(expected.shear(), actual.shear(), what + " shear");
            }
        }
    }

    // ---- 門檻 ----

    /** 歸零門檻剛好是 1e-12：5e-13 要歸零，2e-12 要保留。 */
    @Test
    void zeroThresholdIsExactlyOnePicometre() {
        // 單一桿件 L = 2、EA = 200 000 kN → u = F × 1e-5。
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0));
        List<Member> members = List.of(Member.of(1, 1, 2));
        List<Support> supports = List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X));

        AnalysisResult below = Checks.solve(truss(nodes, members, supports, List.of(NodalLoad.force(2, 5e-8, 0))));
        assertEquals(0.0, Checks.displacement(below, 2).ux());

        AnalysisResult above = Checks.solve(truss(nodes, members, supports, List.of(NodalLoad.force(2, 2e-7, 0))));
        assertClose(2e-12, Checks.displacement(above, 2).ux(), "節點 2 ux");

        AnalysisResult negative = Checks.solve(truss(nodes, members, supports, List.of(NodalLoad.force(2, -2e-7, 0))));
        assertClose(-2e-12, Checks.displacement(negative, 2).ux(), "節點 2 ux");
    }

    /**
     * 兩支桿件串接、剛度相差很多時：軟的那支接在末端，各欄彼此獨立，照常求解；
     * 軟的那支接在支承端時，消去後只剩下硬桿剛度的 5e-10 倍，有效位數已經不夠，判定為不穩定。
     */
    @Test
    void singularityThresholdAppliesToStiffnessContrast() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 1, 0), new Node(3, 2, 0));
        List<Support> supports = List.of(
                new Support(1, SupportType.PIN),
                new Support(2, SupportType.ROLLER_X),
                new Support(3, SupportType.ROLLER_X));
        List<NodalLoad> loads = List.of(NodalLoad.force(3, 1e-6, 0));

        // EA₁ = 200 000 kN；EA₂ = 200 000 × 5e-10 = 1e-4 kN。
        StructureModel softEnd = truss(
                nodes, List.of(Member.of(1, 1, 2), new Member(2, 2, 3, 200, 10 * 5e-10, 1000)), supports, loads);
        AnalysisResult result = Checks.solve(softEnd);
        assertDisplacement(result, 2, 1e-6 / 200_000, 0, 0);
        assertDisplacement(result, 3, 1e-6 / 200_000 + 1e-6 / 1e-4, 0, 0);
        assertTrussMember(result, 1, 1, 1e-6, 1e-6);
        assertTrussMember(result, 2, 1, 1e-6, 2000);

        StructureModel softBase = truss(
                nodes, List.of(new Member(1, 1, 2, 200, 10 * 5e-10, 1000), Member.of(2, 2, 3)), supports, loads);
        UnstableStructureException e = assertThrows(UnstableStructureException.class, () -> Analysis.solve(softBase));
        assertEquals(3, e.node());
        assertEquals(Dof.UX, e.dof());
    }

    /** 極短的梁段接很長的梁段是穩定的：懸臂梁自由端位移 PL³/3EI、固定端彎矩 PL。 */
    @Test
    void veryShortBeamSegmentIsSolved() throws AnalysisException {
        for (double first : new double[] {0.05, 0.005, 0.001, 0.0001}) {
            StructureModel model = beam(
                    List.of(new Node(1, 0, 0), new Node(2, first, 0), new Node(3, 10, 0)),
                    List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                    List.of(new Support(1, SupportType.FIXED)),
                    List.of(NodalLoad.force(3, 0, -1)));
            AnalysisResult result = Analysis.solve(model);
            assertEquals(-1000.0 / (3 * 2000), Checks.displacement(result, 3).uy(), 1e-6, "第一段 " + first + " m");
            assertEquals(10.0, result.reactions().get(0).mz(), 1e-5, "第一段 " + first + " m");
        }
    }

    // ---- 數值 ----

    /** 輸入裡的 −0.0 與 0.0 是同一個數：結果必須逐位元相同，而且不會把 −0.0 帶到輸出。 */
    @Test
    void negativeZeroInputsBehaveLikePositiveZero() {
        StructureModel positive = truss(
                List.of(new Node(1, 0.0, 0.0), new Node(2, 4, 0.0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(new NodalLoad(3, 8, 0.0, 0.0), new NodalLoad(2, 0.0, 0.0, 0.0)));
        StructureModel negative = truss(
                List.of(new Node(1, -0.0, -0.0), new Node(2, 4, -0.0), new Node(3, 4, 3)),
                positive.members(),
                positive.supports(),
                List.of(new NodalLoad(3, 8, -0.0, -0.0), new NodalLoad(2, -0.0, -0.0, -0.0)));
        // record 的 equals 以位元比較 double，所以 −0.0 與 0.0 不相等：只要有一個 −0.0 漏到輸出就會失敗。
        assertEquals(Checks.solve(positive), Checks.solve(negative));

        StructureModel beamPositive = beam(
                List.of(new Node(1, 0.0, 0.0), new Node(2, 2, 0.0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(new NodalLoad(2, 0.0, -10, 0.0)));
        StructureModel beamNegative = beam(
                List.of(new Node(1, -0.0, -0.0), new Node(2, 2, -0.0)),
                beamPositive.members(),
                beamPositive.supports(),
                List.of(new NodalLoad(2, -0.0, -10, -0.0)));
        AnalysisResult expected = Checks.solve(beamPositive);
        AnalysisResult actual = Checks.solve(beamNegative);
        assertEquals(expected, actual);
        assertEquals(expected.beamSamples(beamPositive, 4), actual.beamSamples(beamNegative, 4));

        // 全部都是 −0.0 的載重等於沒有載重。
        StructureModel onlyNegativeZeros = truss(
                positive.nodes(), positive.members(), positive.supports(), List.of(new NodalLoad(3, -0.0, -0.0, -0.0)));
        assertTrue(codes(Checks.solve(onlyNegativeZeros).warnings()).contains(IssueCode.NO_LOADS));
    }

    /** 所有自由度都被拘束（K_ff 是 0×0）時，剛度溢位仍然要被發現，不可以回傳 NaN 的反力。 */
    @Test
    void overflowIsDetectedEvenWhenNothingIsFree() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(new Member(1, 1, 2, 1e308, 1e308, 1000)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.PIN)),
                List.of(NodalLoad.force(2, 1, 0)));
        assertEquals(List.of(), ModelValidator.validate(model));
        assertThrows(NumericalException.class, () -> Analysis.solve(model));
    }
}
