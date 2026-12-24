package com.mikepai.structureanalysis.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * 模型驗證：求解前檢查模型是否完整、合理。
 *
 * <p>每一項條件都獨立判斷，成立就回報，所以同一個原因可能同時得到多個代碼
 * （例如完全沒有支承時會同時得到 {@link IssueCode#NO_SUPPORTS} 與
 * {@link IssueCode#INSUFFICIENT_RESTRAINTS}）。
 */
public final class ModelValidator {

    private ModelValidator() {
    }

    /**
     * 驗證模型。
     *
     * <p>回傳的清單先列錯誤、再列警告，各自依 {@link IssueCode} 的宣告順序排列；同一個代碼則依
     * 模型中出現的順序。只要其中有任何 {@link Severity#ERROR}，{@link Analysis#solve(StructureModel)}
     * 就不會求解。
     *
     * <p>長度與座標的容許誤差是 1e-9 m。{@link IssueCode#NO_SUPPORTS} 與
     * {@link IssueCode#INSUFFICIENT_RESTRAINTS} 只計算「有連到桿件的節點」上、對該結構種類有效的拘束；
     * {@link IssueCode#NO_LOADS} 也只看這些節點上、該結構種類會用到的載重分量。
     *
     * <p>同一節點的多筆載重在計算時會相加，驗證時也把它們當成相加後的一筆：載重造成的
     * {@link IssueCode#MISSING_NODE}、{@link IssueCode#NON_FINITE_VALUE} 每個節點最多回報一次，
     * {@link IssueCode#NO_LOADS} 以加總後是否為 0 判斷。
     *
     * @param model 要驗證的模型
     * @return 不可變的問題清單；沒有問題時為空清單
     * @throws NullPointerException {@code model} 為 {@code null}
     */
    public static List<ValidationIssue> validate(StructureModel model) {
        Objects.requireNonNull(model, "model");
        Topology topology = Topology.of(model);
        List<NodalLoad> loads = mergeLoads(model.loads());
        List<ValidationIssue> issues = new ArrayList<>();

        checkNotEmpty(model, issues);
        checkDuplicateIds(model, issues);
        checkMissingNodes(model, loads, topology, issues);
        checkZeroLengthMembers(model, topology, issues);
        checkDuplicateMembers(model, issues);
        checkCoincidentNodes(model, issues);
        checkMemberProperties(model, issues);
        checkFiniteValues(model, loads, issues);
        checkDuplicateSupports(model, issues);

        int restraints = countEffectiveRestraints(model, topology);
        if (restraints == 0) {
            issues.add(issue(IssueCode.NO_SUPPORTS));
        }
        if (model.kind() == StructureKind.BEAM) {
            checkBeamNodesOnAxis(model, issues);
            checkOverlappingMembers(model, topology, issues);
        }
        if (restraints < model.kind().minimumRestraints()) {
            issues.add(issue(IssueCode.INSUFFICIENT_RESTRAINTS));
        }

        warnUnconnectedNodes(model, topology, issues);
        warnNoLoads(model.kind(), loads, topology, issues);
        warnIneffectiveSupports(model, issues);

        return Collections.unmodifiableList(issues);
    }

    // ---- 錯誤 ----

    private static void checkNotEmpty(StructureModel model, List<ValidationIssue> issues) {
        if (model.nodes().isEmpty()) {
            issues.add(issue(IssueCode.NO_NODES));
        }
        if (model.members().isEmpty()) {
            issues.add(issue(IssueCode.NO_MEMBERS));
        }
    }

    private static void checkDuplicateIds(StructureModel model, List<ValidationIssue> issues) {
        List<Integer> nodeIds = new ArrayList<>();
        for (Node node : model.nodes()) {
            nodeIds.add(node.id());
        }
        for (int id : repeated(nodeIds)) {
            issues.add(nodeIssue(IssueCode.DUPLICATE_NODE_ID, id));
        }

        List<Integer> memberIds = new ArrayList<>();
        for (Member member : model.members()) {
            memberIds.add(member.id());
        }
        for (int id : repeated(memberIds)) {
            issues.add(memberIssue(IssueCode.DUPLICATE_MEMBER_ID, id));
        }
    }

    private static void checkMissingNodes(
            StructureModel model, List<NodalLoad> loads, Topology topology, List<ValidationIssue> issues) {
        for (Member member : model.members()) {
            Set<Integer> missing = new LinkedHashSet<>();
            if (!topology.exists(member.start())) {
                missing.add(member.start());
            }
            if (!topology.exists(member.end())) {
                missing.add(member.end());
            }
            if (!missing.isEmpty()) {
                issues.add(ValidationIssue.of(
                        IssueCode.MISSING_NODE, new ArrayList<>(missing), ImmutableLists.of(member.id())));
            }
        }
        for (Support support : model.supports()) {
            if (!topology.exists(support.node())) {
                issues.add(nodeIssue(IssueCode.MISSING_NODE, support.node()));
            }
        }
        for (NodalLoad load : loads) {
            if (!topology.exists(load.node())) {
                issues.add(nodeIssue(IssueCode.MISSING_NODE, load.node()));
            }
        }
    }

    private static void checkZeroLengthMembers(
            StructureModel model, Topology topology, List<ValidationIssue> issues) {
        for (Member member : model.members()) {
            if (member.start() == member.end()) {
                issues.add(memberIssue(IssueCode.ZERO_LENGTH_MEMBER, member.id()));
                continue;
            }
            Node start = topology.node(member.start());
            Node end = topology.node(member.end());
            if (start != null && end != null && Numbers.distance(start, end) < Numbers.LENGTH_TOLERANCE) {
                issues.add(memberIssue(IssueCode.ZERO_LENGTH_MEMBER, member.id()));
            }
        }
    }

    private static void checkDuplicateMembers(StructureModel model, List<ValidationIssue> issues) {
        // 以「較小 id、較大 id」當鍵，連接同一對節點的桿件不分先後都會對到同一筆。
        Map<List<Integer>, Integer> firstMemberByPair = new HashMap<>();
        for (Member member : model.members()) {
            List<Integer> pair = ImmutableLists.of(
                    Math.min(member.start(), member.end()), Math.max(member.start(), member.end()));
            Integer first = firstMemberByPair.putIfAbsent(pair, member.id());
            if (first != null) {
                issues.add(ValidationIssue.of(
                        IssueCode.DUPLICATE_MEMBER, Collections.emptyList(), ImmutableLists.of(first, member.id())));
            }
        }
    }

    private static void checkCoincidentNodes(StructureModel model, List<ValidationIssue> issues) {
        List<Node> nodes = model.nodes();
        for (int i = 0; i < nodes.size(); i++) {
            for (int j = i + 1; j < nodes.size(); j++) {
                Node a = nodes.get(i);
                Node b = nodes.get(j);
                // id 相同屬於 duplicateNodeID，不在這裡重複回報。
                if (a.id() != b.id() && Numbers.distance(a, b) < Numbers.LENGTH_TOLERANCE) {
                    issues.add(ValidationIssue.of(
                            IssueCode.COINCIDENT_NODES,
                            ImmutableLists.of(a.id(), b.id()),
                            Collections.emptyList()));
                }
            }
        }
    }

    private static void checkMemberProperties(StructureModel model, List<ValidationIssue> issues) {
        boolean truss = model.kind() == StructureKind.TRUSS;
        for (Member member : model.members()) {
            // 桁架只用到 E、A，梁只用到 E、I：只有用得到的才要求大於 0；
            // 但三個值都必須是有限數，用不到的那一個也一樣。
            double sectionProperty = truss ? member.area() : member.inertia();
            boolean allFinite = Double.isFinite(member.elasticModulus())
                    && Double.isFinite(member.area())
                    && Double.isFinite(member.inertia());
            if (!allFinite || member.elasticModulus() <= 0.0 || sectionProperty <= 0.0) {
                issues.add(memberIssue(IssueCode.NON_POSITIVE_PROPERTY, member.id()));
            }
        }
    }

    private static void checkFiniteValues(
            StructureModel model, List<NodalLoad> loads, List<ValidationIssue> issues) {
        for (Node node : model.nodes()) {
            if (!Double.isFinite(node.x()) || !Double.isFinite(node.y())) {
                issues.add(nodeIssue(IssueCode.NON_FINITE_VALUE, node.id()));
            }
        }
        for (NodalLoad load : loads) {
            if (!Double.isFinite(load.fx()) || !Double.isFinite(load.fy()) || !Double.isFinite(load.m())) {
                issues.add(nodeIssue(IssueCode.NON_FINITE_VALUE, load.node()));
            }
        }
    }

    private static void checkDuplicateSupports(StructureModel model, List<ValidationIssue> issues) {
        List<Integer> supportedNodes = new ArrayList<>();
        for (Support support : model.supports()) {
            supportedNodes.add(support.node());
        }
        for (int node : repeated(supportedNodes)) {
            issues.add(nodeIssue(IssueCode.DUPLICATE_SUPPORT, node));
        }
    }

    /** 有連到桿件的節點上，對這種結構有效的受拘束自由度數（同一個自由度只算一次）。 */
    private static int countEffectiveRestraints(StructureModel model, Topology topology) {
        StructureKind kind = model.kind();
        Map<Integer, Set<Dof>> restrainedByNode = new HashMap<>();
        for (Support support : model.supports()) {
            if (!topology.isActive(support.node())) {
                continue;
            }
            Set<Dof> restrained = restrainedByNode.computeIfAbsent(support.node(), id -> EnumSet.noneOf(Dof.class));
            for (Dof dof : kind.dofs()) {
                if (support.type().restrains(dof, kind)) {
                    restrained.add(dof);
                }
            }
        }
        int count = 0;
        for (Set<Dof> restrained : restrainedByNode.values()) {
            count += restrained.size();
        }
        return count;
    }

    private static void checkBeamNodesOnAxis(StructureModel model, List<ValidationIssue> issues) {
        for (Node node : model.nodes()) {
            if (Math.abs(node.y()) > Numbers.LENGTH_TOLERANCE) {
                issues.add(nodeIssue(IssueCode.BEAM_NODE_OFF_AXIS, node.id()));
            }
        }
    }

    private static void checkOverlappingMembers(
            StructureModel model, Topology topology, List<ValidationIssue> issues) {
        List<Member> members = model.members();
        for (int i = 0; i < members.size(); i++) {
            double[] a = spanAlongX(members.get(i), topology);
            if (a == null) {
                continue;
            }
            for (int j = i + 1; j < members.size(); j++) {
                double[] b = spanAlongX(members.get(j), topology);
                if (b == null) {
                    continue;
                }
                double overlap = Math.min(a[1], b[1]) - Math.max(a[0], b[0]);
                if (overlap > Numbers.LENGTH_TOLERANCE) {
                    issues.add(ValidationIssue.of(
                            IssueCode.OVERLAPPING_MEMBERS,
                            Collections.emptyList(),
                            ImmutableLists.of(members.get(i).id(), members.get(j).id())));
                }
            }
        }
    }

    /** 桿件在 x 軸上佔的區間 [左, 右]；端點不存在時回傳 {@code null}。 */
    private static double[] spanAlongX(Member member, Topology topology) {
        Node start = topology.node(member.start());
        Node end = topology.node(member.end());
        if (start == null || end == null) {
            return null;
        }
        return new double[] {Math.min(start.x(), end.x()), Math.max(start.x(), end.x())};
    }

    // ---- 警告 ----

    private static void warnUnconnectedNodes(StructureModel model, Topology topology, List<ValidationIssue> issues) {
        Set<Integer> reported = new HashSet<>();
        for (Node node : model.nodes()) {
            if (!topology.isConnected(node.id()) && reported.add(node.id())) {
                issues.add(nodeIssue(IssueCode.UNCONNECTED_NODE, node.id()));
            }
        }
    }

    private static void warnNoLoads(
            StructureKind kind, List<NodalLoad> loads, Topology topology, List<ValidationIssue> issues) {
        // 只看真正會進入載重向量的分量：沒有連到桿件的節點上的載重、桁架的 m、梁的 fx 都不算。
        for (NodalLoad load : loads) {
            if (!topology.isActive(load.node())) {
                continue;
            }
            for (Dof dof : kind.dofs()) {
                if (load.component(dof) != 0.0) {
                    return;
                }
            }
        }
        issues.add(issue(IssueCode.NO_LOADS));
    }

    private static void warnIneffectiveSupports(StructureModel model, List<ValidationIssue> issues) {
        StructureKind kind = model.kind();
        for (Support support : model.supports()) {
            boolean effective = false;
            for (Dof dof : kind.dofs()) {
                effective |= support.type().restrains(dof, kind);
            }
            // 目前只有梁上的 rollerY 會落在這裡。
            if (!effective) {
                issues.add(nodeIssue(IssueCode.INEFFECTIVE_SUPPORT, support.node()));
            }
        }
    }

    // ---- 共用 ----

    /** 把同一節點的多筆載重加總成一筆，依節點第一次出現的順序排列（計算時也是這樣相加）。 */
    private static List<NodalLoad> mergeLoads(List<NodalLoad> loads) {
        Map<Integer, double[]> totals = new LinkedHashMap<>();
        for (NodalLoad load : loads) {
            double[] total = totals.computeIfAbsent(load.node(), id -> new double[3]);
            total[0] += load.fx();
            total[1] += load.fy();
            total[2] += load.m();
        }
        List<NodalLoad> merged = new ArrayList<>();
        for (Map.Entry<Integer, double[]> entry : totals.entrySet()) {
            double[] total = entry.getValue();
            merged.add(new NodalLoad(entry.getKey(), total[0], total[1], total[2]));
        }
        return merged;
    }

    /** 找出出現超過一次的值，依第一次重複出現的順序，每個值只列一次。 */
    private static List<Integer> repeated(List<Integer> values) {
        Set<Integer> seen = new HashSet<>();
        Set<Integer> repeated = new LinkedHashSet<>();
        for (Integer value : values) {
            if (!seen.add(value)) {
                repeated.add(value);
            }
        }
        return new ArrayList<>(repeated);
    }

    private static ValidationIssue issue(IssueCode code) {
        return ValidationIssue.of(code, Collections.emptyList(), Collections.emptyList());
    }

    private static ValidationIssue nodeIssue(IssueCode code, int node) {
        return ValidationIssue.of(code, ImmutableLists.of(node), Collections.emptyList());
    }

    private static ValidationIssue memberIssue(IssueCode code, int member) {
        return ValidationIssue.of(code, Collections.emptyList(), ImmutableLists.of(member));
    }
}
