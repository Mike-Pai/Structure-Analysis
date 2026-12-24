package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import org.junit.jupiter.api.Test;

/** 列舉、record 與規格字串的對應。 */
class ModelTypesTest {

    @Test
    void structureKindNamesAndDofs() {
        assertEquals("truss", StructureKind.TRUSS.jsonName());
        assertEquals("beam", StructureKind.BEAM.jsonName());
        assertEquals(List.of(Dof.UX, Dof.UY), StructureKind.TRUSS.dofs());
        assertEquals(List.of(Dof.UY, Dof.RZ), StructureKind.BEAM.dofs());
        assertEquals(3, StructureKind.TRUSS.minimumRestraints());
        assertEquals(2, StructureKind.BEAM.minimumRestraints());
        assertTrue(StructureKind.TRUSS.uses(Dof.UX));
        assertFalse(StructureKind.TRUSS.uses(Dof.RZ));
        assertFalse(StructureKind.BEAM.uses(Dof.UX));
        assertTrue(StructureKind.BEAM.uses(Dof.RZ));
        assertEquals(StructureKind.TRUSS, StructureKind.fromJsonName("truss"));
        assertEquals(StructureKind.BEAM, StructureKind.fromJsonName("beam"));
        assertThrows(IllegalArgumentException.class, () -> StructureKind.fromJsonName("frame"));
        assertThrows(UnsupportedOperationException.class, () -> StructureKind.TRUSS.dofs().add(Dof.RZ));
    }

    @Test
    void dofAndSeverityNames() {
        assertEquals("ux", Dof.UX.jsonName());
        assertEquals("uy", Dof.UY.jsonName());
        assertEquals("rz", Dof.RZ.jsonName());
        assertEquals("error", Severity.ERROR.jsonName());
        assertEquals("warning", Severity.WARNING.jsonName());
    }

    @Test
    void supportTypeNames() {
        assertEquals("pin", SupportType.PIN.jsonName());
        assertEquals("rollerX", SupportType.ROLLER_X.jsonName());
        assertEquals("rollerY", SupportType.ROLLER_Y.jsonName());
        assertEquals("fixed", SupportType.FIXED.jsonName());
        for (SupportType type : SupportType.values()) {
            assertEquals(type, SupportType.fromJsonName(type.jsonName()));
        }
        assertThrows(IllegalArgumentException.class, () -> SupportType.fromJsonName("roller"));
    }

    /** 規格第 4 節的拘束表：每一種支承 × 每一個自由度 × 兩種結構。 */
    @Test
    void supportRestraintTable() {
        assertRestrains(SupportType.PIN, StructureKind.TRUSS, Dof.UX, Dof.UY);
        assertRestrains(SupportType.ROLLER_X, StructureKind.TRUSS, Dof.UY);
        assertRestrains(SupportType.ROLLER_Y, StructureKind.TRUSS, Dof.UX);
        assertRestrains(SupportType.FIXED, StructureKind.TRUSS, Dof.UX, Dof.UY);

        assertRestrains(SupportType.PIN, StructureKind.BEAM, Dof.UY);
        assertRestrains(SupportType.ROLLER_X, StructureKind.BEAM, Dof.UY);
        assertRestrains(SupportType.ROLLER_Y, StructureKind.BEAM);
        assertRestrains(SupportType.FIXED, StructureKind.BEAM, Dof.UY, Dof.RZ);
    }

    private static void assertRestrains(SupportType type, StructureKind kind, Dof... expected) {
        List<Dof> restrained = new ArrayList<>();
        for (Dof dof : Dof.values()) {
            if (type.restrains(dof, kind)) {
                restrained.add(dof);
            }
        }
        assertEquals(Arrays.asList(expected), restrained, type + " 在 " + kind);
    }

    /** 規格第 5 節的每一個代碼都要有對應的列舉值，字串與嚴重程度都要一致。 */
    @Test
    void issueCodesMatchSpec() {
        List<String> errors = List.of(
                "noNodes", "noMembers", "duplicateNodeID", "duplicateMemberID", "missingNode",
                "zeroLengthMember", "duplicateMember", "coincidentNodes", "nonPositiveProperty",
                "nonFiniteValue", "duplicateSupport", "noSupports", "beamNodeOffAxis",
                "overlappingMembers", "insufficientRestraints");
        List<String> warnings = List.of("unconnectedNode", "noLoads", "ineffectiveSupport");

        for (String code : errors) {
            IssueCode value = IssueCode.fromCode(code).orElseThrow(() -> new AssertionError("缺少 " + code));
            assertEquals(code, value.code());
            assertEquals(Severity.ERROR, value.severity());
        }
        for (String code : warnings) {
            IssueCode value = IssueCode.fromCode(code).orElseThrow(() -> new AssertionError("缺少 " + code));
            assertEquals(code, value.code());
            assertEquals(Severity.WARNING, value.severity());
        }
        assertEquals(errors.size() + warnings.size(), IssueCode.values().length);
        assertEquals(Optional.empty(), IssueCode.fromCode("NO_NODES"));
        assertEquals(Optional.empty(), IssueCode.fromCode(null));
    }

    @Test
    void memberDefaultsAndRigidity() {
        Member member = Member.of(7, 1, 2);
        assertEquals(new Member(7, 1, 2, 200.0, 10.0, 1000.0), member);
        // EA [kN] = E × A × 100；EI [kN·m²] = E × I × 0.01
        assertEquals(200_000.0, member.axialRigidity());
        assertEquals(2_000.0, member.flexuralRigidity());
        Member custom = new Member(1, 1, 2, 70.0, 25.0, 4000.0);
        assertEquals(175_000.0, custom.axialRigidity());
        assertEquals(2_800.0, custom.flexuralRigidity());
    }

    @Test
    void nodalLoadComponents() {
        NodalLoad load = new NodalLoad(3, 1.5, -2.5, 4.0);
        assertEquals(1.5, load.component(Dof.UX));
        assertEquals(-2.5, load.component(Dof.UY));
        assertEquals(4.0, load.component(Dof.RZ));
        assertEquals(new NodalLoad(3, 1.5, -2.5, 0.0), NodalLoad.force(3, 1.5, -2.5));
    }

    @Test
    void structureModelCopiesItsLists() {
        List<Node> nodes = new ArrayList<>(List.of(new Node(1, 0, 0), new Node(2, 1, 0)));
        List<Member> members = new ArrayList<>(List.of(Member.of(1, 1, 2)));
        List<Support> supports = new ArrayList<>(List.of(new Support(1, SupportType.PIN)));
        List<NodalLoad> loads = new ArrayList<>(List.of(NodalLoad.force(2, 1, 0)));
        StructureModel model = new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);

        // 建構之後再改原本的清單，不可以影響模型。
        nodes.clear();
        members.clear();
        supports.clear();
        loads.clear();
        assertEquals(2, model.nodes().size());
        assertEquals(1, model.members().size());
        assertEquals(1, model.supports().size());
        assertEquals(1, model.loads().size());

        assertThrows(UnsupportedOperationException.class, () -> model.nodes().add(new Node(3, 2, 0)));
        assertThrows(UnsupportedOperationException.class, () -> model.members().clear());
        assertThrows(UnsupportedOperationException.class, () -> model.supports().remove(0));
        assertThrows(UnsupportedOperationException.class, () -> model.loads().set(0, NodalLoad.force(2, 0, 0)));
    }

    @Test
    void structureModelRejectsNulls() {
        List<Node> none = List.of();
        assertThrows(NullPointerException.class,
                () -> new StructureModel(null, none, List.of(), List.of(), List.of()));
        assertThrows(NullPointerException.class,
                () -> new StructureModel(StructureKind.BEAM, null, List.of(), List.of(), List.of()));
        assertThrows(NullPointerException.class,
                () -> new StructureModel(StructureKind.BEAM, none, null, List.of(), List.of()));
        assertThrows(NullPointerException.class,
                () -> new StructureModel(StructureKind.BEAM, none, List.of(), null, List.of()));
        assertThrows(NullPointerException.class,
                () -> new StructureModel(StructureKind.BEAM, none, List.of(), List.of(), null));
        List<Node> withNull = new ArrayList<>();
        withNull.add(null);
        assertThrows(NullPointerException.class,
                () -> new StructureModel(StructureKind.BEAM, withNull, List.of(), List.of(), List.of()));
        assertThrows(NullPointerException.class, () -> new Support(1, null));
    }

    @Test
    void validationIssueIsImmutable() {
        List<Integer> nodes = new ArrayList<>(List.of(1, 2));
        ValidationIssue issue = ValidationIssue.of(IssueCode.COINCIDENT_NODES, nodes, List.of());
        nodes.add(3);
        assertEquals(List.of(1, 2), issue.nodes());
        assertEquals(Severity.ERROR, issue.severity());
        assertTrue(issue.isError());
        assertThrows(UnsupportedOperationException.class, () -> issue.nodes().add(9));
        assertThrows(UnsupportedOperationException.class, () -> issue.members().add(9));

        ValidationIssue warning = ValidationIssue.of(IssueCode.NO_LOADS, List.of(), List.of());
        assertEquals(Severity.WARNING, warning.severity());
        assertFalse(warning.isError());
        assertThrows(NullPointerException.class,
                () -> new ValidationIssue(Severity.ERROR, IssueCode.NO_NODES, null, List.of()));
    }

    @Test
    void analysisResultCopiesItsLists() {
        List<NodeDisplacement> displacements = new ArrayList<>(List.of(new NodeDisplacement(1, 0, 0, 0)));
        AnalysisResult result = new AnalysisResult(
                StructureKind.TRUSS, displacements, List.of(), List.of(), List.of());
        displacements.clear();
        assertEquals(1, result.displacements().size());
        assertThrows(UnsupportedOperationException.class, () -> result.displacements().clear());
        assertThrows(UnsupportedOperationException.class, () -> result.reactions().add(new Reaction(1, 0, 0, 0)));
        assertThrows(UnsupportedOperationException.class, () -> result.members().clear());
        assertThrows(UnsupportedOperationException.class, () -> result.warnings().clear());
    }
}
