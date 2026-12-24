package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.assertDisplacement;
import static com.mikepai.structureanalysis.core.Checks.assertReaction;
import static com.mikepai.structureanalysis.core.Checks.assertTrussMember;
import static org.junit.jupiter.api.Assertions.assertEquals;

import java.util.List;
import org.junit.jupiter.api.Test;

/**
 * 桁架：與手算的封閉解比對。
 *
 * <p>預設斷面 E = 200 GPa、A = 10 cm² → EA = 200 000 kN；應力 σ [MPa] = N [kN] × 10 / A [cm²]。
 */
class TrussAnalysisTest {

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    /** 單一桿件受拉：δ = FL/EA、N = F、σ = N/A，同時驗證單位換算。 */
    @Test
    void singleBarInTension() {
        // E = 70 GPa、A = 25 cm² → EA = 175 000 kN；L = 2 m、F = 50 kN。
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(new Member(1, 1, 2, 70.0, 25.0, 1000.0)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 50, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 1, 0, 0, 0);
        assertDisplacement(result, 2, 50.0 * 2.0 / 175_000.0, 0, 0);
        assertTrussMember(result, 1, 2.0, 50.0, 20.0);
        assertReaction(result, 1, -50, 0, 0);
        assertReaction(result, 2, 0, 0, 0);
        assertEquals(List.of(), result.warnings());
    }

    /** 壓力為負：把同一支桿件往回推。 */
    @Test
    void singleBarInCompression() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 0, 3)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_Y)),
                List.of(NodalLoad.force(2, 0, -60)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 2, 0, -60.0 * 3.0 / 200_000.0, 0);
        assertTrussMember(result, 1, 3.0, -60.0, -60.0);
        assertReaction(result, 1, 0, 60, 0);
    }

    /**
     * 3-4-5 三角桁架：A(0,0) 鉸支、B(4,0) 滾支、C(4,3)，C 點受水平力 8 kN。
     *
     * <p>節點法：N_AC = +10（拉）、N_BC = −6（壓）、N_AB = 0；反力 A = (−8, −6)、B = (0, +6)。
     * 變位：uy_C = N_BC·3/EA = −9e-5；ux_C 由 AC 的伸長 10·5/EA = 0.8·ux_C + 0.6·uy_C 得 3.8e-4。
     */
    @Test
    void threeFourFiveTriangle() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 8, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 1, 0, 0, 0);
        assertDisplacement(result, 2, 0, 0, 0);
        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertTrussMember(result, 1, 4.0, 0.0, 0.0);
        assertTrussMember(result, 2, 3.0, -6.0, -6.0);
        assertTrussMember(result, 3, 5.0, 10.0, 10.0);
        assertReaction(result, 1, -8, -6, 0);
        assertReaction(result, 2, 0, 6, 0);
        assertEquals(List.of(1, 2, 3), result.displacements().stream().map(NodeDisplacement::node).toList());
        assertEquals(List.of(1, 2), result.reactions().stream().map(Reaction::node).toList());
        assertEquals(List.of(1, 2, 3), result.members().stream().map(MemberResult::member).toList());
    }

    /** 桿件的 start、end 對調不影響軸力的正負號（拉力永遠為正）。 */
    @Test
    void memberDirectionDoesNotChangeAxialSign() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 2, 1), Member.of(2, 3, 2), Member.of(3, 3, 1)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 8, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertTrussMember(result, 1, 4.0, 0.0, 0.0);
        assertTrussMember(result, 2, 3.0, -6.0, -6.0);
        assertTrussMember(result, 3, 5.0, 10.0, 10.0);
    }

    /**
     * 一次靜不定：三支桿件由天花板 A(−4,0)、B(0,0)、C(4,0) 吊住 D(0,−3)，D 點受向下 179 kN。
     *
     * <p>設 D 下移 δ：N_BD = EA·δ/3，斜桿伸長 0.6δ → N_AD = N_CD = EA·0.6δ/5。
     * 垂直平衡 N_BD + 2·0.6·N_AD = P → δ = 375P/(179·EA) = 1.875e-3，N_BD = 125、N_AD = N_CD = 45。
     */
    @Test
    void staticallyIndeterminateThreeBarTruss() {
        StructureModel model = truss(
                List.of(new Node(1, -4, 0), new Node(2, 0, 0), new Node(3, 4, 0), new Node(4, 0, -3)),
                List.of(Member.of(1, 1, 4), Member.of(2, 2, 4), Member.of(3, 3, 4)),
                List.of(
                        new Support(1, SupportType.PIN),
                        new Support(2, SupportType.PIN),
                        new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(4, 0, -179)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 4, 0, -1.875e-3, 0);
        assertTrussMember(result, 1, 5.0, 45.0, 45.0);
        assertTrussMember(result, 2, 3.0, 125.0, 125.0);
        assertTrussMember(result, 3, 5.0, 45.0, 45.0);
        assertReaction(result, 1, -36, 27, 0);
        assertReaction(result, 2, 0, 125, 0);
        assertReaction(result, 3, 36, 27, 0);
    }

    /** 靜不定桁架加上不同的斷面：剛度較大的桿件分到較多的力。 */
    @Test
    void stifferMemberAttractsMoreForce() {
        // 兩支共線的桿件左右夾住中間節點：左 EA = 200 000、右 EA = 600 000，長度都是 2 m。
        // 中間節點受 80 kN 向右：位移 u = F / (k1 + k2) = 80 / (100 000 + 300 000) = 2e-4；
        // 左桿受拉 k1·u = 20，右桿受壓 k2·u = 60。
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0)),
                List.of(new Member(1, 1, 2, 200.0, 10.0, 1000.0), new Member(2, 2, 3, 200.0, 30.0, 1000.0)),
                List.of(
                        new Support(1, SupportType.PIN),
                        new Support(2, SupportType.ROLLER_X),
                        new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(2, 80, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 2, 2e-4, 0, 0);
        assertTrussMember(result, 1, 2.0, 20.0, 20.0);
        assertTrussMember(result, 2, 2.0, -60.0, -20.0);
        assertReaction(result, 1, -20, 0, 0);
        assertReaction(result, 3, -60, 0, 0);
    }

    /** 桁架上的 fixed 等同 pin，載重的彎矩 m 被忽略。 */
    @Test
    void fixedActsAsPinAndMomentIsIgnored() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3));
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3));
        StructureModel withFixed = truss(
                nodes,
                members,
                List.of(new Support(1, SupportType.FIXED), new Support(2, SupportType.ROLLER_X)),
                List.of(new NodalLoad(3, 8, 0, 1234.5)));
        AnalysisResult result = Checks.solve(withFixed);

        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertReaction(result, 1, -8, -6, 0);
        assertReaction(result, 2, 0, 6, 0);
    }

    /** 反力要扣掉直接作用在受拘束自由度上的外力：R = K·D − F。 */
    @Test
    void reactionsSubtractLoadsAppliedAtSupports() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 8, 0), NodalLoad.force(1, 3, -7), NodalLoad.force(2, 0, -2)));
        AnalysisResult result = Checks.solve(model);

        // 作用在支承上的力直接由支承吃掉，不會改變桿件內力與位移。
        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertTrussMember(result, 3, 5.0, 10.0, 10.0);
        assertReaction(result, 1, -8 - 3, -6 + 7, 0);
        assertReaction(result, 2, 0, 6 + 2, 0);
    }

    /** 同一節點的多筆載重相加。 */
    @Test
    void multipleLoadsOnOneNodeAreSummed() {
        StructureModel model = truss(
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(3, 5, 0), NodalLoad.force(3, 3, 0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 3, 3.8e-4, -9e-5, 0);
        assertTrussMember(result, 3, 5.0, 10.0, 10.0);
    }
}
