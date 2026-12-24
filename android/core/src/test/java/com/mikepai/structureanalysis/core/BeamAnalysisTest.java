package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.assertBeamMember;
import static com.mikepai.structureanalysis.core.Checks.assertClose;
import static com.mikepai.structureanalysis.core.Checks.assertDisplacement;
import static com.mikepai.structureanalysis.core.Checks.assertReaction;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.List;
import org.junit.jupiter.api.Test;

/**
 * 梁：與材料力學的封閉解比對。
 *
 * <p>預設斷面 E = 200 GPa、I = 1000 cm⁴ → EI = 2000 kN·m²。
 * 正負號：向下的載重 fy 為負；彎矩以下緣受拉為正；剪力以「斷面左側向上」為正。
 */
class BeamAnalysisTest {

    private static final double EI = 2000.0;

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    /** 懸臂梁、自由端集中載重 P：δ = PL³/3EI、θ = PL²/2EI、固定端彎矩 −PL。 */
    @Test
    void cantileverWithTipLoad() {
        double p = 10.0;
        double l = 2.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 1, 0, 0, 0);
        assertDisplacement(result, 2, 0, -p * l * l * l / (3 * EI), -p * l * l / (2 * EI));
        assertReaction(result, 1, 0, p, p * l);
        assertBeamMember(result, 1, p, -p * l, p, 0);
        assertClose(l, Checks.member(result, 1).length(), "length");
        assertEquals(List.of(1), result.reactions().stream().map(Reaction::node).toList());
    }

    /**
     * 較長的懸臂梁：K_ff = EI/L³·[[12, −6L], [−6L, 4L²]]，L = 5 時第一欄絕對值最大的元素（30）
     * 不在對角線上（12），求解時一定會換列。
     */
    @Test
    void cantileverWhoseStiffnessMatrixNeedsRowExchange() {
        double p = 6.0;
        double l = 5.0;
        assertTrue(6 * l > 12, "這個案例的前提：第一欄的最大元素不在對角線上");
        // 用不同於預設值的斷面，順便驗證 EI = E × I × 0.01：E = 70、I = 4000 → EI = 2800。
        double ei = 2800.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l, 0)),
                List.of(new Member(1, 1, 2, 70.0, 10.0, 4000.0)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 2, 0, -p * l * l * l / (3 * ei), -p * l * l / (2 * ei));
        assertReaction(result, 1, 0, p, p * l);
        assertBeamMember(result, 1, p, -p * l, p, 0);
    }

    /** 懸臂梁、自由端彎矩 M₀（逆時針）：θ = M₀L/EI、δ = M₀L²/2EI（向上），全長彎矩 +M₀、剪力 0。 */
    @Test
    void cantileverWithTipMoment() {
        double m0 = 5.0;
        double l = 2.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(new NodalLoad(2, 0, 0, m0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 2, 0, m0 * l * l / (2 * EI), m0 * l / EI);
        assertReaction(result, 1, 0, 0, -m0);
        assertBeamMember(result, 1, 0, m0, 0, m0);
    }

    /** 簡支梁、跨度中央集中載重：δ = PL³/48EI、端點轉角 PL²/16EI、最大彎矩 PL/4。 */
    @Test
    void simplySupportedWithCentralLoad() {
        double p = 12.0;
        double l = 6.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l / 2, 0), new Node(3, l, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        double endRotation = p * l * l / (16 * EI);
        assertDisplacement(result, 1, 0, 0, -endRotation);
        assertDisplacement(result, 2, 0, -p * l * l * l / (48 * EI), 0);
        assertDisplacement(result, 3, 0, 0, endRotation);
        assertReaction(result, 1, 0, p / 2, 0);
        assertReaction(result, 3, 0, p / 2, 0);
        assertBeamMember(result, 1, p / 2, 0, p / 2, p * l / 4);
        assertBeamMember(result, 2, -p / 2, p * l / 4, -p / 2, 0);
    }

    /**
     * 簡支梁、偏心集中載重（a = 2、b = 4）：R₁ = Pb/L、R₂ = Pa/L、載重點彎矩 Pab/L、
     * 載重點撓度 Pa²b²/3EIL。第二支桿件故意由右往左定義，結果仍然以 x 較小的那端為 Start。
     */
    @Test
    void simplySupportedWithOffCentreLoadAndReversedMember() {
        double p = 9.0;
        double a = 2.0;
        double b = 4.0;
        double l = a + b;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, a, 0), new Node(3, l, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 3, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.PIN)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertClose(-p * a * a * b * b / (3 * EI * l), Checks.displacement(result, 2).uy(), "載重點撓度");
        assertReaction(result, 1, 0, p * b / l, 0);
        assertReaction(result, 3, 0, p * a / l, 0);
        assertBeamMember(result, 1, p * b / l, 0, p * b / l, p * a * b / l);
        assertBeamMember(result, 2, -p * a / l, p * a * b / l, -p * a / l, 0);
        assertClose(b, Checks.member(result, 2).length(), "length");
    }

    /** 兩端固定、跨度中央集中載重：δ = PL³/192EI，端點彎矩 −PL/8、中央彎矩 +PL/8。 */
    @Test
    void fixedFixedWithCentralLoad() {
        double p = 16.0;
        double l = 4.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l / 2, 0), new Node(3, l, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.FIXED), new Support(3, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 2, 0, -p * l * l * l / (192 * EI), 0);
        // 左端的反力矩逆時針（+），右端順時針（−）。
        assertReaction(result, 1, 0, p / 2, p * l / 8);
        assertReaction(result, 3, 0, p / 2, -p * l / 8);
        assertBeamMember(result, 1, p / 2, -p * l / 8, p / 2, p * l / 8);
        assertBeamMember(result, 2, -p / 2, p * l / 8, -p / 2, -p * l / 8);
    }

    /**
     * 一端固定一端滾支（一次靜不定）、跨度中央集中載重：
     * 滾支反力 5P/16、固定端反力 11P/16、固定端彎矩 −3PL/16、載重點撓度 7PL³/768EI。
     */
    @Test
    void proppedCantileverWithCentralLoad() {
        double p = 16.0;
        double l = 4.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l / 2, 0), new Node(3, l, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(new Support(1, SupportType.FIXED), new Support(3, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        assertClose(-7 * p * l * l * l / (768 * EI), Checks.displacement(result, 2).uy(), "載重點撓度");
        assertReaction(result, 1, 0, 11 * p / 16, 3 * p * l / 16);
        assertReaction(result, 3, 0, 5 * p / 16, 0);
        assertBeamMember(result, 1, 11 * p / 16, -3 * p * l / 16, 11 * p / 16, 5 * p * l / 32);
        assertBeamMember(result, 2, -5 * p / 16, 5 * p * l / 32, -5 * p / 16, 0);
    }

    /** 簡支梁左端受彎矩 M₀：θ₁ = M₀L/3EI、θ₂ = −M₀L/6EI，反力 ±M₀/L；也驗證 pin 在梁上不拘束轉角。 */
    @Test
    void simplySupportedWithEndMoment() {
        double m0 = 6.0;
        double l = 3.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X)),
                List.of(new NodalLoad(1, 0, 0, m0)));
        AnalysisResult result = Checks.solve(model);

        assertDisplacement(result, 1, 0, 0, m0 * l / (3 * EI));
        assertDisplacement(result, 2, 0, 0, -m0 * l / (6 * EI));
        assertReaction(result, 1, 0, m0 / l, 0);
        assertReaction(result, 2, 0, -m0 / l, 0);
        assertBeamMember(result, 1, m0 / l, -m0, m0 / l, 0);
    }

    /** 梁忽略 fx；pin 與 rollerX 在梁上完全相同。 */
    @Test
    void horizontalForceIsIgnoredAndPinEqualsRollerX() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 3, 0), new Node(3, 6, 0));
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3));
        AnalysisResult withPins = Checks.solve(beam(
                nodes,
                members,
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.PIN)),
                List.of(new NodalLoad(2, 999, -12, 0))));
        AnalysisResult withRollers = Checks.solve(beam(
                nodes,
                members,
                List.of(new Support(1, SupportType.ROLLER_X), new Support(3, SupportType.ROLLER_X)),
                List.of(new NodalLoad(2, 0, -12, 0))));

        assertEquals(withRollers.displacements(), withPins.displacements());
        assertEquals(withRollers.reactions(), withPins.reactions());
        assertEquals(withRollers.members(), withPins.members());
        assertReaction(withPins, 1, 0, 6, 0);
    }

    /** 梁上的 rollerY 沒有作用：產生警告，仍然回報一筆全為 0 的反力。 */
    @Test
    void ineffectiveSupportIsReportedWithZeroReaction() {
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, 3, 0), new Node(3, 6, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(
                        new Support(1, SupportType.PIN),
                        new Support(2, SupportType.ROLLER_Y),
                        new Support(3, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 0, -12)));
        AnalysisResult result = Checks.solve(model);

        assertEquals(List.of(IssueCode.INEFFECTIVE_SUPPORT),
                result.warnings().stream().map(ValidationIssue::code).toList());
        assertEquals(new Reaction(2, 0.0, 0.0, 0.0), Checks.reaction(result, 2));
        assertClose(-12 * 216.0 / (48 * EI), Checks.displacement(result, 2).uy(), "中央撓度");
    }

    // ---- beamSamples ----

    /** 懸臂梁的取樣點要落在精確解上：v(x) = −Px²(3L − x)/6EI、θ(x) = −Px(2L − x)/2EI、M(x) = −P(L − x)。 */
    @Test
    void beamSamplesFollowExactCantileverCurve() {
        double p = 10.0;
        double l = 2.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        List<BeamSample> samples = result.beamSamples(model, 9);
        assertEquals(9, samples.size());
        for (int k = 0; k < samples.size(); k++) {
            BeamSample sample = samples.get(k);
            double x = l * k / 8.0;
            assertEquals(1, sample.member());
            assertClose(x, sample.x(), "x");
            assertClose(-p * x * x * (3 * l - x) / (6 * EI), sample.uy(), "v(" + x + ")");
            assertClose(-p * x * (2 * l - x) / (2 * EI), sample.rz(), "θ(" + x + ")");
            assertClose(-p * (l - x), sample.moment(), "M(" + x + ")");
            assertClose(p, sample.shear(), "V(" + x + ")");
        }
        // 兩端剛好等於節點值。
        assertEquals(0.0, samples.get(0).x());
        assertEquals(0.0, samples.get(0).uy());
        assertEquals(l, samples.get(8).x());
        assertEquals(Checks.displacement(result, 2).uy(), samples.get(8).uy());
        assertEquals(Checks.displacement(result, 2).rz(), samples.get(8).rz());
    }

    /** 多支桿件：依 members 的順序、每支由左到右；共用節點出現兩次，剪力在載重處不連續。 */
    @Test
    void beamSamplesAreGroupedByMemberFromLeftToRight() {
        double p = 12.0;
        double l = 6.0;
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, l / 2, 0), new Node(3, l, 0)),
                // 第二支桿件由右往左定義，取樣仍然由左到右。
                List.of(Member.of(10, 1, 2), Member.of(20, 3, 2)),
                List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.ROLLER_X)),
                List.of(NodalLoad.force(2, 0, -p)));
        AnalysisResult result = Checks.solve(model);

        List<BeamSample> samples = result.beamSamples(model, 3);
        assertEquals(List.of(10, 10, 10, 20, 20, 20), samples.stream().map(BeamSample::member).toList());
        assertEquals(List.of(0.0, 1.5, 3.0, 3.0, 4.5, 6.0), samples.stream().map(BeamSample::x).toList());

        // 簡支梁左半：v(x) = −Px(3L² − 4x²)/48EI、M(x) = Px/2。
        double xq = 1.5;
        assertClose(-p * xq * (3 * l * l - 4 * xq * xq) / (48 * EI), samples.get(1).uy(), "v(L/4)");
        assertClose(p * xq / 2, samples.get(1).moment(), "M(L/4)");
        // 對稱：右半 3L/4 處與 L/4 處撓度相同、轉角反號。
        assertClose(samples.get(1).uy(), samples.get(4).uy(), "v(3L/4)");
        assertClose(-samples.get(1).rz(), samples.get(4).rz(), "θ(3L/4)");
        assertClose(p * xq / 2, samples.get(4).moment(), "M(3L/4)");

        // 中央節點出現兩次：位移、轉角、彎矩連續，剪力由 +P/2 跳到 −P/2。
        BeamSample leftOfLoad = samples.get(2);
        BeamSample rightOfLoad = samples.get(3);
        assertClose(leftOfLoad.uy(), rightOfLoad.uy(), "中央撓度連續");
        assertClose(-p * l * l * l / (48 * EI), leftOfLoad.uy(), "中央撓度");
        assertClose(p * l / 4, leftOfLoad.moment(), "中央彎矩（左）");
        assertClose(p * l / 4, rightOfLoad.moment(), "中央彎矩（右）");
        assertClose(p / 2, leftOfLoad.shear(), "左側剪力");
        assertClose(-p / 2, rightOfLoad.shear(), "右側剪力");
        assertClose(0.0, samples.get(5).moment(), "右端彎矩");

        for (BeamSample sample : samples) {
            for (double value : new double[] {sample.x(), sample.uy(), sample.rz(), sample.moment(), sample.shear()}) {
                Checks.assertCleanNumber(value);
            }
        }
    }

    @Test
    void beamSamplesWithoutLoadsAreAllPositiveZero() {
        StructureModel model = beam(
                List.of(new Node(1, -1, 0), new Node(2, 1, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of());
        AnalysisResult result = Checks.solve(model);

        List<BeamSample> samples = result.beamSamples(model, 3);
        assertEquals(
                List.of(
                        new BeamSample(1, -1.0, 0.0, 0.0, 0.0, 0.0),
                        new BeamSample(1, 0.0, 0.0, 0.0, 0.0, 0.0),
                        new BeamSample(1, 1.0, 0.0, 0.0, 0.0, 0.0)),
                samples);
        assertThrows(UnsupportedOperationException.class, samples::clear);
    }

    @Test
    void beamSamplesRejectBadArguments() {
        StructureModel model = beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0)),
                List.of(Member.of(1, 1, 2)),
                List.of(new Support(1, SupportType.FIXED)),
                List.of(NodalLoad.force(2, 0, -1)));
        AnalysisResult result = Checks.solve(model);

        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(model, 1));
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(model, 0));
        assertThrows(NullPointerException.class, () -> result.beamSamples(null, 5));
        assertEquals(2, result.beamSamples(model, 2).size());

        // 模型與結果對不起來：種類不同、或多了一支結果裡沒有的桿件。
        StructureModel otherKind = new StructureModel(
                StructureKind.TRUSS, model.nodes(), model.members(), model.supports(), model.loads());
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(otherKind, 5));
        assertThrows(IllegalArgumentException.class, () -> result.equilibriumResidual(otherKind));
        StructureModel extraMember = beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                model.supports(),
                model.loads());
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(extraMember, 5));
        assertThrows(NullPointerException.class, () -> result.equilibriumResidual(null));
    }
}
