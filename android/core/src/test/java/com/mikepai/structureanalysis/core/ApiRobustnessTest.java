package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.assertReaction;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.ObjectInputStream;
import java.io.ObjectOutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import org.junit.jupiter.api.Test;

/**
 * 公開 API 的強健性：呼叫端拿得到的每一個物件，在不尋常的輸入或用法下都要有明確、文件上寫得出來的行為，
 * 不可以丟出預期之外的例外讓 App 當掉。
 */
class ApiRobustnessTest {

    private static final List<Node> TRIANGLE_NODES =
            List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3));
    private static final List<Member> TRIANGLE_MEMBERS =
            List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3));
    private static final List<Support> TRIANGLE_SUPPORTS =
            List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X));

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    private static <T> T roundTrip(T value, Class<T> type) throws IOException, ClassNotFoundException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject(value);
        }
        try (ObjectInputStream in = new ObjectInputStream(new ByteArrayInputStream(bytes.toByteArray()))) {
            return type.cast(in.readObject());
        }
    }

    // ---- 例外 ----

    /**
     * 例外都是 {@link java.io.Serializable}，可能被序列化之後再還原（例如放進 Android 的 Bundle、
     * 或跨行程傳遞）。還原之後驗證結果必須還在，不可以變成 {@code null} 而讓 {@code errors()} 當掉。
     */
    @Test
    void invalidModelExceptionSurvivesSerialization() throws Exception {
        StructureModel model = truss(
                TRIANGLE_NODES, List.of(Member.of(1, 1, 2), Member.of(2, 2, 99)), List.of(), List.of());
        InvalidModelException original = assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        assertFalse(original.errors().isEmpty());

        InvalidModelException copy = roundTrip(original, InvalidModelException.class);

        assertEquals(original.getMessage(), copy.getMessage());
        assertEquals(original.issues(), copy.issues());
        assertEquals(original.errors(), copy.errors());
        assertThrows(UnsupportedOperationException.class, () -> copy.issues().clear());
    }

    @Test
    void otherAnalysisExceptionsSurviveSerialization() throws Exception {
        UnstableStructureException unstable =
                roundTrip(new UnstableStructureException(42, Dof.RZ), UnstableStructureException.class);
        assertEquals(42, unstable.node());
        assertEquals(Dof.RZ, unstable.dof());

        NumericalException numerical = roundTrip(
                new NumericalException("位移不是有限數", new ArithmeticException("溢位")), NumericalException.class);
        assertEquals("位移不是有限數", numerical.getMessage());
        assertEquals("溢位", numerical.getCause().getMessage());
    }

    /** 訊息依序列出每一個錯誤的代碼，以頓號分隔；警告不列。 */
    @Test
    void invalidModelMessageListsErrorCodesInOrder() {
        StructureModel empty = truss(List.of(), List.of(), List.of(), List.of());
        InvalidModelException e = assertThrows(InvalidModelException.class, () -> Analysis.solve(empty));
        assertEquals("模型驗證有錯誤：noNodes、noMembers、noSupports、insufficientRestraints", e.getMessage());

        // 只有一個錯誤時沒有分隔符號；noLoads 是警告，不出現在訊息裡。
        StructureModel oneError =
                truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, List.of(new Support(1, SupportType.PIN)), List.of());
        InvalidModelException single = assertThrows(InvalidModelException.class, () -> Analysis.solve(oneError));
        assertEquals("模型驗證有錯誤：insufficientRestraints", single.getMessage());
    }

    // ---- 整體平衡 ----

    /**
     * 同一節點的多筆載重在求解時先相加（規格第 4 節）；平衡檢查也必須先相加。
     * 否則兩筆個別極大、合計卻很小的載重，會在乘上力臂時溢位成 ±∞，相減之後變成 NaN。
     */
    @Test
    void equilibriumResidualMergesLoadsOnTheSameNodeFirst() {
        StructureModel model = truss(
                TRIANGLE_NODES,
                TRIANGLE_MEMBERS,
                TRIANGLE_SUPPORTS,
                List.of(NodalLoad.force(3, 1e308, 0), NodalLoad.force(3, -1e308, 0), NodalLoad.force(3, 8, 0)));

        // 三筆相加後就是 3-4-5 桁架的 8 kN 水平力。
        AnalysisResult result = Checks.solve(model);
        assertReaction(result, 1, -8, -6, 0);
        assertReaction(result, 2, 0, 6, 0);

        EquilibriumResidual residual = result.equilibriumResidual(model);
        assertTrue(residual.maxAbs() <= 1e-9, residual::toString);
    }

    /**
     * 文件載明的行為：載重與座標極端到力矩和本身就溢位時，丟出 {@link ArithmeticException}，
     * 不回傳 NaN 或 Infinity。呼叫端（畫面）要自行攔截，或事先限制輸入的範圍。
     */
    @Test
    void equilibriumResidualReportsOverflowAsDocumented() throws AnalysisException {
        double far = 1e10;
        StructureModel model = truss(
                List.of(new Node(1, far, 0), new Node(2, far + 4, 0), new Node(3, far + 4, 3)),
                TRIANGLE_MEMBERS,
                TRIANGLE_SUPPORTS,
                List.of(NodalLoad.force(3, 0, 1e300)));

        // 求解只用到節點之間的相對位置，所以結果仍然是有限數。
        AnalysisResult result = Analysis.solve(model);
        Checks.assertClean(result);

        // 但對原點取力矩時 x·Fy = 1e10 × 1e300 會溢位。
        assertThrows(ArithmeticException.class, () -> result.equilibriumResidual(model));
    }

    @Test
    void equilibriumResidualRejectsAModelWithoutTheSupportedNode() {
        StructureModel model = truss(
                TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, List.of(NodalLoad.force(3, 8, 0)));
        AnalysisResult result = Checks.solve(model);

        StructureModel withoutNode1 = truss(
                List.of(new Node(2, 4, 0), new Node(3, 4, 3)),
                List.of(Member.of(2, 2, 3)),
                List.of(new Support(2, SupportType.PIN)),
                model.loads());
        assertThrows(IllegalArgumentException.class, () -> result.equilibriumResidual(withoutNode1));
        assertThrows(NullPointerException.class, () -> result.equilibriumResidual(null));
    }

    /** 三個分量都要取絕對值之後再比大小。 */
    @Test
    void maxAbsUsesTheMagnitudeOfEveryComponent() {
        assertEquals(5.0, new EquilibriumResidual(-5, 2, 1).maxAbs());
        assertEquals(7.0, new EquilibriumResidual(3, -7, 1).maxAbs());
        assertEquals(9.0, new EquilibriumResidual(3, 2, -9).maxAbs());
        assertEquals(0.0, new EquilibriumResidual(0, 0, 0).maxAbs());
    }

    // ---- 梁的取樣 ----

    /** 傳進來的模型與結果對不起來時，一律是 IllegalArgumentException，不可以是 NullPointerException。 */
    @Test
    void beamSamplesRejectsAModelThatDoesNotMatchTheResult() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0));
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3));
        List<Support> supports = List.of(new Support(1, SupportType.FIXED));
        List<NodalLoad> loads = List.of(NodalLoad.force(3, 0, -1));
        AnalysisResult result = Checks.solve(beam(nodes, members, supports, loads));

        // 模型多了一支結果裡沒有的桿件（兩端的節點都存在）。
        StructureModel extraMember =
                beam(nodes, List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(9, 1, 3)), supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(extraMember, 2));

        // 桿件的終點不在模型的節點清單裡。
        StructureModel missingEnd = beam(List.of(new Node(1, 0, 0), new Node(2, 2, 0)), members, supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(missingEnd, 2));

        // 桿件的起點不在模型的節點清單裡。
        StructureModel missingStart = beam(List.of(new Node(2, 2, 0), new Node(3, 4, 0)), members, supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(missingStart, 2));

        // 節點在模型裡，但結果沒有它的位移（右端）。
        List<Node> fourNodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0), new Node(4, 6, 0));
        StructureModel otherRightEnd =
                beam(fourNodes, List.of(Member.of(1, 1, 2), Member.of(2, 2, 4)), supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(otherRightEnd, 2));

        // 節點在模型裡，但結果沒有它的位移（左端）。
        List<Node> withLeftNode =
                List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0), new Node(4, -3, 0));
        StructureModel otherLeftEnd =
                beam(withLeftNode, List.of(Member.of(1, 4, 2), Member.of(2, 2, 3)), supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(otherLeftEnd, 2));

        // 結構種類不同。
        StructureModel trussModel = truss(nodes, members, supports, loads);
        assertThrows(IllegalArgumentException.class, () -> result.beamSamples(trussModel, 2));
    }

    /** 沒有任何桿件的結果：取樣是空清單、殘差全為 0，不會出錯。 */
    @Test
    void derivedValuesOfAnEmptyResultAreEmpty() {
        AnalysisResult empty = new AnalysisResult(StructureKind.BEAM, List.of(), List.of(), List.of(), List.of());
        StructureModel model = beam(List.of(), List.of(), List.of(), List.of());
        assertEquals(List.of(), empty.beamSamples(model, 2));
        assertEquals(new EquilibriumResidual(0.0, 0.0, 0.0), empty.equilibriumResidual(model));
    }

    // ---- 不可變 ----

    /** 四個清單都要複製：建立之後再改原本的清單不影響結果，結果本身也改不動。 */
    @Test
    void analysisResultCopiesEveryList() {
        List<NodeDisplacement> displacements = new ArrayList<>(List.of(new NodeDisplacement(1, 0, 0, 0)));
        List<Reaction> reactions = new ArrayList<>(List.of(new Reaction(1, 0, 0, 0)));
        List<MemberResult> members = new ArrayList<>(List.of(new MemberResult(1, 1, 0, 0, 0, 0, 0, 0)));
        List<ValidationIssue> warnings =
                new ArrayList<>(List.of(ValidationIssue.of(IssueCode.NO_LOADS, List.of(), List.of())));
        AnalysisResult result = new AnalysisResult(StructureKind.TRUSS, displacements, reactions, members, warnings);

        displacements.clear();
        reactions.clear();
        members.clear();
        warnings.clear();

        assertEquals(1, result.displacements().size());
        assertEquals(1, result.reactions().size());
        assertEquals(1, result.members().size());
        assertEquals(1, result.warnings().size());
        assertThrows(UnsupportedOperationException.class, () -> result.displacements().clear());
        assertThrows(UnsupportedOperationException.class, () -> result.reactions().clear());
        assertThrows(UnsupportedOperationException.class, () -> result.members().clear());
        assertThrows(UnsupportedOperationException.class, () -> result.warnings().clear());
    }

    @Test
    void validationIssueCopiesBothLists() {
        List<Integer> nodes = new ArrayList<>(List.of(1, 2));
        List<Integer> members = new ArrayList<>(List.of(7));
        ValidationIssue issue = ValidationIssue.of(IssueCode.MISSING_NODE, nodes, members);

        nodes.clear();
        members.clear();

        assertEquals(List.of(1, 2), issue.nodes());
        assertEquals(List.of(7), issue.members());
        assertThrows(UnsupportedOperationException.class, () -> issue.nodes().add(3));
        assertThrows(UnsupportedOperationException.class, () -> issue.members().add(3));
    }

    // ---- 由字串轉換 ----

    /** 讀檔時遇到不認得（或缺少）的名稱：有明確的例外或空值，不是 NullPointerException。 */
    @Test
    void lookupsByNameHandleUnknownAndNull() {
        assertThrows(IllegalArgumentException.class, () -> SupportType.fromJsonName(null));
        assertThrows(IllegalArgumentException.class, () -> SupportType.fromJsonName("Pin"));
        assertThrows(IllegalArgumentException.class, () -> StructureKind.fromJsonName(null));
        assertThrows(IllegalArgumentException.class, () -> StructureKind.fromJsonName("frame"));
        assertEquals(Optional.empty(), IssueCode.fromCode(null));
        assertEquals(Optional.empty(), IssueCode.fromCode("NoLoads"));
    }
}
