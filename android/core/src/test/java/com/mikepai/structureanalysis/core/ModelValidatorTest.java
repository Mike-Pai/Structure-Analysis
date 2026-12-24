package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.codes;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.EnumSet;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;

/** 規格第 5 節：每一個驗證代碼至少有一個會觸發與一個不會觸發的案例。 */
class ModelValidatorTest {

    // ---- 建立模型的小工具 ----

    private static final List<Node> TRIANGLE_NODES =
            List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3));
    private static final List<Member> TRIANGLE_MEMBERS =
            List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3));
    private static final List<Support> TRIANGLE_SUPPORTS =
            List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X));
    private static final List<NodalLoad> TRIANGLE_LOADS = List.of(NodalLoad.force(3, 8, 0));

    private static final List<Node> BEAM_NODES = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0));
    private static final List<Member> BEAM_MEMBERS = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3));
    private static final List<Support> BEAM_SUPPORTS =
            List.of(new Support(1, SupportType.PIN), new Support(3, SupportType.ROLLER_X));
    private static final List<NodalLoad> BEAM_LOADS = List.of(NodalLoad.force(2, 0, -10));

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    private static Set<IssueCode> validate(StructureModel model) {
        return codes(ModelValidator.validate(model));
    }

    private static ValidationIssue only(StructureModel model, IssueCode code) {
        List<ValidationIssue> matching = ModelValidator.validate(model).stream()
                .filter(issue -> issue.code() == code)
                .toList();
        assertEquals(1, matching.size(), () -> "預期剛好一筆 " + code + "，實際：" + matching);
        return matching.get(0);
    }

    // ---- 沒有問題的模型 ----

    @Test
    void validTrussHasNoIssues() {
        assertEquals(List.of(),
                ModelValidator.validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS)));
    }

    @Test
    void validBeamHasNoIssues() {
        assertEquals(List.of(), ModelValidator.validate(beam(BEAM_NODES, BEAM_MEMBERS, BEAM_SUPPORTS, BEAM_LOADS)));
    }

    @Test
    void rejectsNullModel() {
        assertThrows(NullPointerException.class, () -> ModelValidator.validate(null));
    }

    @Test
    void resultIsImmutable() {
        List<ValidationIssue> issues =
                ModelValidator.validate(truss(List.of(), List.of(), List.of(), List.of()));
        assertThrows(UnsupportedOperationException.class, issues::clear);
    }

    // ---- 錯誤 ----

    @Test
    void noNodesAndNoMembers() {
        Set<IssueCode> empty = validate(truss(List.of(), List.of(), List.of(), List.of()));
        assertTrue(empty.contains(IssueCode.NO_NODES));
        assertTrue(empty.contains(IssueCode.NO_MEMBERS));

        Set<IssueCode> nodesOnly = validate(truss(TRIANGLE_NODES, List.of(), TRIANGLE_SUPPORTS, List.of()));
        assertFalse(nodesOnly.contains(IssueCode.NO_NODES));
        assertTrue(nodesOnly.contains(IssueCode.NO_MEMBERS));
    }

    @Test
    void duplicateNodeId() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(2, 9, 9));
        StructureModel model = truss(nodes, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS);
        assertEquals(List.of(2), only(model, IssueCode.DUPLICATE_NODE_ID).nodes());
    }

    @Test
    void duplicateMemberId() {
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(1, 1, 3));
        StructureModel model = truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS);
        assertEquals(List.of(1), only(model, IssueCode.DUPLICATE_MEMBER_ID).members());
    }

    @Test
    void missingNodeReferencedByMember() {
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 99));
        ValidationIssue issue =
                only(truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.MISSING_NODE);
        assertEquals(List.of(99), issue.nodes());
        assertEquals(List.of(3), issue.members());
    }

    @Test
    void missingNodeReferencedBySupport() {
        List<Support> supports = List.of(
                new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X), new Support(77, SupportType.PIN));
        ValidationIssue issue =
                only(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, supports, TRIANGLE_LOADS), IssueCode.MISSING_NODE);
        assertEquals(List.of(77), issue.nodes());
    }

    @Test
    void missingNodeReferencedByLoad() {
        List<NodalLoad> loads = List.of(NodalLoad.force(3, 8, 0), NodalLoad.force(55, 1, 1));
        ValidationIssue issue =
                only(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, loads), IssueCode.MISSING_NODE);
        assertEquals(List.of(55), issue.nodes());

        // 同一節點的多筆載重視為相加後的一筆：只回報一次。
        List<NodalLoad> twice = List.of(NodalLoad.force(55, 1, 1), NodalLoad.force(3, 8, 0), NodalLoad.force(55, 2, 2));
        assertEquals(List.of(55),
                only(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, twice), IssueCode.MISSING_NODE).nodes());
    }

    @Test
    void zeroLengthMemberWithSameNodeAtBothEnds() {
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3), Member.of(4, 3, 3));
        ValidationIssue issue = only(
                truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.ZERO_LENGTH_MEMBER);
        assertEquals(List.of(4), issue.members());
    }

    @Test
    void zeroLengthMemberBetweenCoincidentNodes() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 4, 3 + 5e-10));
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3), Member.of(4, 3, 4));
        StructureModel model = truss(nodes, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS);
        assertEquals(List.of(4), only(model, IssueCode.ZERO_LENGTH_MEMBER).members());
        assertEquals(List.of(3, 4), only(model, IssueCode.COINCIDENT_NODES).nodes());
    }

    @Test
    void duplicateMemberRegardlessOfDirection() {
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3), Member.of(4, 3, 2));
        ValidationIssue issue =
                only(truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.DUPLICATE_MEMBER);
        assertEquals(List.of(2, 4), issue.members());
    }

    @Test
    void coincidentNodesUseOneNanometreTolerance() {
        List<Node> tooClose = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 0, 9e-10));
        assertTrue(validate(truss(tooClose, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS))
                .contains(IssueCode.COINCIDENT_NODES));

        List<Node> farEnough = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 0, 2e-9));
        assertFalse(validate(truss(farEnough, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS))
                .contains(IssueCode.COINCIDENT_NODES));
    }

    @Test
    void nonPositivePropertyOnTruss() {
        for (Member bad : List.of(
                new Member(3, 1, 3, 0.0, 10.0, 1000.0),
                new Member(3, 1, 3, -200.0, 10.0, 1000.0),
                new Member(3, 1, 3, 200.0, 0.0, 1000.0),
                new Member(3, 1, 3, 200.0, -1.0, 1000.0),
                new Member(3, 1, 3, Double.NaN, 10.0, 1000.0),
                new Member(3, 1, 3, 200.0, Double.POSITIVE_INFINITY, 1000.0),
                // 桁架用不到 I，但它仍然必須是有限數。
                new Member(3, 1, 3, 200.0, 10.0, Double.NaN))) {
            List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), bad);
            ValidationIssue issue = only(
                    truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.NON_POSITIVE_PROPERTY);
            assertEquals(List.of(3), issue.members(), () -> "桿件 " + bad);
        }
        // 桁架用不到 I，I ≤ 0 不算錯。
        for (double inertia : new double[] {0.0, -1000.0}) {
            List<Member> unusedInertia =
                    List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), new Member(3, 1, 3, 200.0, 10.0, inertia));
            assertEquals(List.of(),
                    ModelValidator.validate(truss(TRIANGLE_NODES, unusedInertia, TRIANGLE_SUPPORTS, TRIANGLE_LOADS)));
        }
    }

    @Test
    void nonPositivePropertyOnBeam() {
        for (Member bad : List.of(
                new Member(2, 2, 3, 0.0, 10.0, 1000.0),
                new Member(2, 2, 3, 200.0, 10.0, 0.0),
                new Member(2, 2, 3, 200.0, 10.0, -5.0),
                new Member(2, 2, 3, 200.0, 10.0, Double.NaN),
                // 梁用不到 A，但它仍然必須是有限數。
                new Member(2, 2, 3, 200.0, Double.NEGATIVE_INFINITY, 1000.0))) {
            List<Member> members = List.of(Member.of(1, 1, 2), bad);
            ValidationIssue issue =
                    only(beam(BEAM_NODES, members, BEAM_SUPPORTS, BEAM_LOADS), IssueCode.NON_POSITIVE_PROPERTY);
            assertEquals(List.of(2), issue.members(), () -> "桿件 " + bad);
        }
        // 梁用不到 A，A ≤ 0 不算錯。
        for (double area : new double[] {0.0, -10.0}) {
            List<Member> unusedArea = List.of(Member.of(1, 1, 2), new Member(2, 2, 3, 200.0, area, 1000.0));
            assertEquals(List.of(), ModelValidator.validate(beam(BEAM_NODES, unusedArea, BEAM_SUPPORTS, BEAM_LOADS)));
        }
    }

    @Test
    void nonFiniteCoordinate() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, Double.NaN, 3));
        ValidationIssue issue =
                only(truss(nodes, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.NON_FINITE_VALUE);
        assertEquals(List.of(3), issue.nodes());
    }

    @Test
    void nonFiniteLoad() {
        for (NodalLoad bad : List.of(
                new NodalLoad(3, Double.NaN, 0, 0),
                new NodalLoad(3, 0, Double.NEGATIVE_INFINITY, 0),
                new NodalLoad(3, 0, 0, Double.POSITIVE_INFINITY))) {
            ValidationIssue issue = only(
                    truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, List.of(bad)), IssueCode.NON_FINITE_VALUE);
            assertEquals(List.of(3), issue.nodes(), () -> "載重 " + bad);
        }

        // 各自是有限數、但相加會溢位的兩筆載重：計算時會相加，所以一樣要擋下來。
        List<NodalLoad> overflowing = List.of(NodalLoad.force(3, 1e308, 0), NodalLoad.force(3, 1e308, 0));
        assertEquals(List.of(3), only(
                truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, overflowing), IssueCode.NON_FINITE_VALUE).nodes());
    }

    @Test
    void duplicateSupport() {
        List<Support> supports = List.of(
                new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X), new Support(1, SupportType.ROLLER_Y));
        ValidationIssue issue =
                only(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, supports, TRIANGLE_LOADS), IssueCode.DUPLICATE_SUPPORT);
        assertEquals(List.of(1), issue.nodes());
    }

    @Test
    void noSupports() {
        Set<IssueCode> none = validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, List.of(), TRIANGLE_LOADS));
        assertTrue(none.contains(IssueCode.NO_SUPPORTS));
        // 完全沒有拘束時，「拘束不足」的條件字面上也成立，兩個代碼都會回報。
        assertTrue(none.contains(IssueCode.INSUFFICIENT_RESTRAINTS));
    }

    @Test
    void supportsOnUnconnectedNodesDoNotCount() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 9, 9));
        List<Support> supports = List.of(new Support(4, SupportType.FIXED));
        Set<IssueCode> codes = validate(truss(nodes, TRIANGLE_MEMBERS, supports, TRIANGLE_LOADS));
        assertTrue(codes.contains(IssueCode.NO_SUPPORTS));
        assertTrue(codes.contains(IssueCode.UNCONNECTED_NODE));
    }

    @Test
    void rollerYAloneIsNoSupportForBeam() {
        List<Support> supports = List.of(new Support(1, SupportType.ROLLER_Y), new Support(3, SupportType.ROLLER_Y));
        Set<IssueCode> codes = validate(beam(BEAM_NODES, BEAM_MEMBERS, supports, BEAM_LOADS));
        assertTrue(codes.contains(IssueCode.NO_SUPPORTS));
        assertTrue(codes.contains(IssueCode.INEFFECTIVE_SUPPORT));
    }

    @Test
    void beamNodeOffAxis() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0.5), new Node(3, 4, 0));
        assertEquals(List.of(2),
                only(beam(nodes, BEAM_MEMBERS, BEAM_SUPPORTS, BEAM_LOADS), IssueCode.BEAM_NODE_OFF_AXIS).nodes());

        // 容許誤差內不算；桁架也沒有這個限制。
        List<Node> withinTolerance = List.of(new Node(1, 0, 0), new Node(2, 2, -5e-10), new Node(3, 4, 0));
        assertFalse(validate(beam(withinTolerance, BEAM_MEMBERS, BEAM_SUPPORTS, BEAM_LOADS))
                .contains(IssueCode.BEAM_NODE_OFF_AXIS));
        assertFalse(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS))
                .contains(IssueCode.BEAM_NODE_OFF_AXIS));
    }

    @Test
    void overlappingBeamMembers() {
        // 桿件 3 由 x = 0 跨到 x = 4，與桿件 1（0–2）、桿件 2（2–4）都重疊。
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 3, 1));
        List<ValidationIssue> overlaps = ModelValidator.validate(beam(BEAM_NODES, members, BEAM_SUPPORTS, BEAM_LOADS))
                .stream()
                .filter(issue -> issue.code() == IssueCode.OVERLAPPING_MEMBERS)
                .toList();
        assertEquals(2, overlaps.size());
        assertEquals(List.of(1, 3), overlaps.get(0).members());
        assertEquals(List.of(2, 3), overlaps.get(1).members());

        // 只在節點相接不算重疊；桁架沒有這個檢查。
        assertFalse(validate(beam(BEAM_NODES, BEAM_MEMBERS, BEAM_SUPPORTS, BEAM_LOADS))
                .contains(IssueCode.OVERLAPPING_MEMBERS));
        List<Node> collinear = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0));
        assertFalse(validate(truss(collinear, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS))
                .contains(IssueCode.OVERLAPPING_MEMBERS));
    }

    @Test
    void insufficientRestraintsOnTruss() {
        assertTrue(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS,
                List.of(new Support(1, SupportType.PIN)), TRIANGLE_LOADS))
                .contains(IssueCode.INSUFFICIENT_RESTRAINTS));
        assertTrue(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS,
                List.of(new Support(1, SupportType.ROLLER_X), new Support(2, SupportType.ROLLER_Y)), TRIANGLE_LOADS))
                .contains(IssueCode.INSUFFICIENT_RESTRAINTS));
        // fixed 在桁架上等同 pin，只算 2 個拘束。
        assertTrue(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS,
                List.of(new Support(1, SupportType.FIXED)), TRIANGLE_LOADS))
                .contains(IssueCode.INSUFFICIENT_RESTRAINTS));
        assertFalse(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS,
                List.of(new Support(1, SupportType.FIXED), new Support(2, SupportType.ROLLER_Y)), TRIANGLE_LOADS))
                .contains(IssueCode.INSUFFICIENT_RESTRAINTS));
    }

    @Test
    void insufficientRestraintsOnBeam() {
        Set<IssueCode> onePin =
                validate(beam(BEAM_NODES, BEAM_MEMBERS, List.of(new Support(1, SupportType.PIN)), BEAM_LOADS));
        assertTrue(onePin.contains(IssueCode.INSUFFICIENT_RESTRAINTS));
        assertFalse(onePin.contains(IssueCode.NO_SUPPORTS));

        // 一個固定端就有 uy、rz 兩個拘束。
        assertFalse(validate(beam(BEAM_NODES, BEAM_MEMBERS, List.of(new Support(1, SupportType.FIXED)), BEAM_LOADS))
                .contains(IssueCode.INSUFFICIENT_RESTRAINTS));
    }

    @Test
    void duplicateSupportsDoNotCountTheSameDofTwice() {
        List<Support> supports = List.of(new Support(1, SupportType.PIN), new Support(1, SupportType.ROLLER_X));
        Set<IssueCode> codes = validate(beam(BEAM_NODES, BEAM_MEMBERS, supports, BEAM_LOADS));
        assertTrue(codes.contains(IssueCode.DUPLICATE_SUPPORT));
        assertTrue(codes.contains(IssueCode.INSUFFICIENT_RESTRAINTS));
    }

    // ---- 警告 ----

    @Test
    void unconnectedNodeIsOnlyAWarning() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(40, 9, 9));
        List<ValidationIssue> issues =
                ModelValidator.validate(truss(nodes, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, TRIANGLE_LOADS));
        assertEquals(1, issues.size());
        assertEquals(IssueCode.UNCONNECTED_NODE, issues.get(0).code());
        assertEquals(Severity.WARNING, issues.get(0).severity());
        assertEquals(List.of(40), issues.get(0).nodes());
    }

    @Test
    void noLoads() {
        assertEquals(EnumSet.of(IssueCode.NO_LOADS),
                validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, List.of())));
        assertEquals(EnumSet.of(IssueCode.NO_LOADS),
                validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS, List.of(NodalLoad.force(3, 0, 0)))));
        assertEquals(EnumSet.of(IssueCode.NO_LOADS),
                validate(beam(BEAM_NODES, BEAM_MEMBERS, BEAM_SUPPORTS, List.of())));
    }

    @Test
    void loadsThatHaveNoEffectCountAsNoLoads() {
        // 桁架忽略彎矩。
        assertTrue(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS,
                List.of(new NodalLoad(3, 0, 0, 5)))).contains(IssueCode.NO_LOADS));
        // 梁忽略 fx。
        assertTrue(validate(beam(BEAM_NODES, BEAM_MEMBERS, BEAM_SUPPORTS,
                List.of(new NodalLoad(2, 5, 0, 0)))).contains(IssueCode.NO_LOADS));
        // 沒有連到桿件的節點上的載重被忽略。
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 9, 9));
        assertTrue(validate(truss(nodes, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS,
                List.of(NodalLoad.force(4, 5, 5)))).contains(IssueCode.NO_LOADS));
        // 同一節點的多筆載重相加後剛好抵銷。
        assertTrue(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, TRIANGLE_SUPPORTS,
                List.of(NodalLoad.force(3, 5, -2), NodalLoad.force(3, -5, 2)))).contains(IssueCode.NO_LOADS));
        // 梁上的彎矩是有效的載重。
        assertFalse(validate(beam(BEAM_NODES, BEAM_MEMBERS, BEAM_SUPPORTS,
                List.of(new NodalLoad(2, 0, 0, 5)))).contains(IssueCode.NO_LOADS));
    }

    @Test
    void ineffectiveSupportOnBeam() {
        List<Support> supports = List.of(
                new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_Y), new Support(3, SupportType.ROLLER_X));
        List<ValidationIssue> issues = ModelValidator.validate(beam(BEAM_NODES, BEAM_MEMBERS, supports, BEAM_LOADS));
        assertEquals(1, issues.size());
        assertEquals(IssueCode.INEFFECTIVE_SUPPORT, issues.get(0).code());
        assertEquals(Severity.WARNING, issues.get(0).severity());
        assertEquals(List.of(2), issues.get(0).nodes());

        // rollerY 在桁架上是有效的。
        List<Support> trussSupports = List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_Y));
        assertFalse(validate(truss(TRIANGLE_NODES, TRIANGLE_MEMBERS, trussSupports, TRIANGLE_LOADS))
                .contains(IssueCode.INEFFECTIVE_SUPPORT));
    }

    // ---- 整體行為 ----

    @Test
    void errorsComeBeforeWarnings() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, 9, 9));
        List<ValidationIssue> issues =
                ModelValidator.validate(truss(nodes, TRIANGLE_MEMBERS, List.of(), List.of()));
        assertEquals(
                List.of(IssueCode.NO_SUPPORTS, IssueCode.INSUFFICIENT_RESTRAINTS,
                        IssueCode.UNCONNECTED_NODE, IssueCode.NO_LOADS),
                issues.stream().map(ValidationIssue::code).toList());
    }

    @Test
    void referencesUseIdsNotArrayPositions() {
        // id 不連續、不從 1 開始、順序打亂，仍然是合法的模型。
        List<Node> nodes = List.of(new Node(300, 4, 3), new Node(7, 0, 0), new Node(42, 4, 0));
        List<Member> members = List.of(Member.of(90, 7, 42), Member.of(5, 42, 300), Member.of(61, 300, 7));
        List<Support> supports = List.of(new Support(42, SupportType.ROLLER_X), new Support(7, SupportType.PIN));
        List<NodalLoad> loads = List.of(NodalLoad.force(300, 8, 0));
        assertEquals(List.of(), ModelValidator.validate(truss(nodes, members, supports, loads)));
    }

    @Test
    void emptyModelReportsEveryConditionThatHolds() {
        assertEquals(
                EnumSet.of(IssueCode.NO_NODES, IssueCode.NO_MEMBERS, IssueCode.NO_SUPPORTS,
                        IssueCode.INSUFFICIENT_RESTRAINTS, IssueCode.NO_LOADS),
                validate(beam(List.of(), List.of(), List.of(), List.of())));
    }
}
