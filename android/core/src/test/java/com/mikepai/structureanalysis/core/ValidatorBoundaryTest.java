package com.mikepai.structureanalysis.core;

import static com.mikepai.structureanalysis.core.Checks.codes;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;

/**
 * 驗證的邊界：容許誤差剛好在 1e-9 的那一側、正負號、回報的 id，以及輸入殘缺時不可以當掉。
 *
 * <p>規格的寫法：距離「&lt; 1e-9」才算零長度或重合，{@code |y|}「&gt; 1e-9」才算偏離軸線，
 * 重疊「有正長度」（實作為 &gt; 1e-9）才算重疊。剛好等於 1e-9 的都不算。
 */
class ValidatorBoundaryTest {

    private static final double TOLERANCE = 1e-9;

    private static final List<Node> TRIANGLE_NODES =
            List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3));
    private static final List<Member> TRIANGLE_MEMBERS =
            List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3));
    private static final List<Support> TRIANGLE_SUPPORTS =
            List.of(new Support(1, SupportType.PIN), new Support(2, SupportType.ROLLER_X));
    private static final List<NodalLoad> TRIANGLE_LOADS = List.of(NodalLoad.force(3, 8, 0));

    private static final List<Support> BEAM_SUPPORTS = List.of(new Support(1, SupportType.FIXED));
    private static final List<NodalLoad> BEAM_LOADS = List.of(NodalLoad.force(2, 0, -10));

    private static StructureModel truss(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
    }

    private static StructureModel beam(
            List<Node> nodes, List<Member> members, List<Support> supports, List<NodalLoad> loads) {
        return new StructureModel(StructureKind.BEAM, nodes, members, supports, loads);
    }

    private static List<ValidationIssue> issues(StructureModel model, IssueCode code) {
        List<ValidationIssue> matching = new ArrayList<>();
        for (ValidationIssue issue : ModelValidator.validate(model)) {
            if (issue.code() == code) {
                matching.add(issue);
            }
        }
        return matching;
    }

    // ---- 回報的 id ----

    /** 桿件兩端都不存在時兩個 id 都要列出（起點在前）；兩端是同一個不存在的 id 時只列一次。 */
    @Test
    void missingNodesOfAMemberAreListedStartFirst() {
        List<Member> members = List.of(
                Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3),
                Member.of(4, 98, 2), Member.of(5, 97, 96), Member.of(6, 95, 95));
        List<ValidationIssue> missing =
                issues(truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.MISSING_NODE);

        assertEquals(3, missing.size());
        assertEquals(List.of(98), missing.get(0).nodes());
        assertEquals(List.of(4), missing.get(0).members());
        assertEquals(List.of(97, 96), missing.get(1).nodes());
        assertEquals(List.of(5), missing.get(1).members());
        assertEquals(List.of(95), missing.get(2).nodes());
        assertEquals(List.of(6), missing.get(2).members());
    }

    /** 三支桿件連接同一對節點：每一筆都指向最先出現的那一支。 */
    @Test
    void duplicateMembersReferToTheFirstMemberOfThePair() {
        List<Member> members = List.of(
                Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3), Member.of(4, 2, 1), Member.of(5, 1, 2));
        List<ValidationIssue> duplicates =
                issues(truss(TRIANGLE_NODES, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS), IssueCode.DUPLICATE_MEMBER);

        assertEquals(2, duplicates.size());
        assertEquals(List.of(1, 4), duplicates.get(0).members());
        assertEquals(List.of(1, 5), duplicates.get(1).members());
    }

    /** 節點 id 重複時，其他檢查以先出現的那一筆座標為準。 */
    @Test
    void duplicateNodeIdUsesTheFirstOccurrence() {
        // 節點 1 先是 (0, 0)、後是 (5, 5)；節點 2 也在 (0, 0)。以先出現的為準，桿件 1–2 就是零長度。
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(1, 5, 5), new Node(2, 0, 0), new Node(3, 4, 3));
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3));
        StructureModel model = truss(nodes, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS);

        assertEquals(List.of(1), issues(model, IssueCode.DUPLICATE_NODE_ID).get(0).nodes());
        assertEquals(1, issues(model, IssueCode.ZERO_LENGTH_MEMBER).size());
        assertEquals(List.of(1), issues(model, IssueCode.ZERO_LENGTH_MEMBER).get(0).members());
    }

    // ---- 長度的容許誤差 ----

    /** 兩端相距剛好 1e-9 m：不算零長度，兩個節點也不算重合；再近一點點就都算。 */
    @Test
    void distanceOfExactlyTheToleranceIsNotZeroLength() {
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 2, 3), Member.of(3, 1, 3), Member.of(4, 1, 4));

        List<Node> atTolerance =
                List.of(new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, TOLERANCE, 0));
        Set<IssueCode> valid = codes(ModelValidator.validate(truss(atTolerance, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS)));
        assertFalse(valid.contains(IssueCode.ZERO_LENGTH_MEMBER), valid::toString);
        assertFalse(valid.contains(IssueCode.COINCIDENT_NODES), valid::toString);

        List<Node> justBelow = List.of(
                new Node(1, 0, 0), new Node(2, 4, 0), new Node(3, 4, 3), new Node(4, Math.nextDown(TOLERANCE), 0));
        StructureModel tooClose = truss(justBelow, members, TRIANGLE_SUPPORTS, TRIANGLE_LOADS);
        assertEquals(List.of(4), issues(tooClose, IssueCode.ZERO_LENGTH_MEMBER).get(0).members());
        assertEquals(List.of(1, 4), issues(tooClose, IssueCode.COINCIDENT_NODES).get(0).nodes());
    }

    // ---- 梁 ----

    private static StructureModel beamWithMiddleNodeAt(double y) {
        return beam(
                List.of(new Node(1, 0, 0), new Node(2, 2, y), new Node(3, 4, 0)),
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                BEAM_SUPPORTS,
                BEAM_LOADS);
    }

    /** |y| 剛好 1e-9 不算偏離；超過一點點就算，而且正負兩側都要抓到。 */
    @Test
    void beamNodeOffAxisUsesTheMagnitudeOfYAndAStrictComparison() {
        assertEquals(List.of(), issues(beamWithMiddleNodeAt(TOLERANCE), IssueCode.BEAM_NODE_OFF_AXIS));
        assertEquals(List.of(), issues(beamWithMiddleNodeAt(-TOLERANCE), IssueCode.BEAM_NODE_OFF_AXIS));
        assertEquals(List.of(), issues(beamWithMiddleNodeAt(-0.0), IssueCode.BEAM_NODE_OFF_AXIS));

        for (double y : new double[] {Math.nextUp(TOLERANCE), -Math.nextUp(TOLERANCE), 0.5, -0.5}) {
            List<ValidationIssue> offAxis = issues(beamWithMiddleNodeAt(y), IssueCode.BEAM_NODE_OFF_AXIS);
            assertEquals(1, offAxis.size(), () -> "y = " + y);
            assertEquals(List.of(2), offAxis.get(0).nodes());
        }
    }

    /** 兩支桿件在 x 軸上重疊剛好 1e-9 m：不算重疊；再多一點點就算。 */
    @Test
    void overlapOfExactlyTheToleranceIsNotAnOverlap() {
        // 桿件 1 佔 [−1, a]、桿件 2 佔 [0, 1]，重疊長度就是 a。
        List<Member> members = List.of(Member.of(1, 1, 2), Member.of(2, 3, 4));
        List<Support> supports = List.of(new Support(1, SupportType.FIXED), new Support(4, SupportType.FIXED));

        List<Node> atTolerance =
                List.of(new Node(1, -1, 0), new Node(2, TOLERANCE, 0), new Node(3, 0, 0), new Node(4, 1, 0));
        Set<IssueCode> valid = codes(ModelValidator.validate(beam(atTolerance, members, supports, BEAM_LOADS)));
        assertFalse(valid.contains(IssueCode.OVERLAPPING_MEMBERS), valid::toString);
        assertFalse(valid.contains(IssueCode.COINCIDENT_NODES), valid::toString);

        List<Node> justAbove = List.of(
                new Node(1, -1, 0), new Node(2, Math.nextUp(TOLERANCE), 0), new Node(3, 0, 0), new Node(4, 1, 0));
        List<ValidationIssue> overlapping =
                issues(beam(justAbove, members, supports, BEAM_LOADS), IssueCode.OVERLAPPING_MEMBERS);
        assertEquals(1, overlapping.size());
        assertEquals(List.of(1, 2), overlapping.get(0).members());
    }

    /** 梁的桿件參照不存在的節點：回報 missingNode，重疊檢查要跳過這支桿件而不是當掉。 */
    @Test
    void beamMemberWithAMissingNodeDoesNotBreakTheOverlapCheck() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, 4, 0));
        List<List<Member>> variants = List.of(
                // 缺的是終點／起點；有問題的桿件排在前面／後面。
                List.of(Member.of(1, 1, 99), Member.of(2, 2, 3)),
                List.of(Member.of(1, 99, 1), Member.of(2, 2, 3)),
                List.of(Member.of(2, 2, 3), Member.of(1, 1, 99)),
                List.of(Member.of(2, 2, 3), Member.of(1, 99, 1)),
                List.of(Member.of(1, 98, 99), Member.of(2, 2, 3)));
        for (List<Member> members : variants) {
            StructureModel model = beam(nodes, members, BEAM_SUPPORTS, BEAM_LOADS);
            Set<IssueCode> found = codes(ModelValidator.validate(model));
            assertTrue(found.contains(IssueCode.MISSING_NODE), () -> members + " → " + found);
            assertFalse(found.contains(IssueCode.OVERLAPPING_MEMBERS), () -> members + " → " + found);
            assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        }
    }

    /**
     * 節點的 x 是 NaN 時，這支桿件在 x 軸上沒有可以比較的區間：只回報 nonFiniteValue，
     * 不可以因為 NaN 的比較結果而多報 overlappingMembers，結果也不可以隨桿件的順序改變。
     */
    @Test
    void nanCoordinateIsNotReportedAsAnOverlap() {
        List<Node> nodes = List.of(new Node(1, 0, 0), new Node(2, 2, 0), new Node(3, Double.NaN, 0));
        List<List<Member>> variants = List.of(
                List.of(Member.of(1, 1, 2), Member.of(2, 2, 3)),
                List.of(Member.of(1, 1, 2), Member.of(2, 3, 2)),
                List.of(Member.of(2, 2, 3), Member.of(1, 1, 2)),
                List.of(Member.of(2, 3, 2), Member.of(1, 1, 2)));
        for (List<Member> members : variants) {
            StructureModel model = beam(nodes, members, BEAM_SUPPORTS, BEAM_LOADS);
            Set<IssueCode> found = codes(ModelValidator.validate(model));
            assertTrue(found.contains(IssueCode.NON_FINITE_VALUE), () -> members + " → " + found);
            assertFalse(found.contains(IssueCode.OVERLAPPING_MEMBERS), () -> members + " → " + found);
        }
    }
}
