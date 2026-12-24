package com.mikepai.structureanalysis.core;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

/**
 * 以直接剛度法（direct stiffness method）分析 2D 桁架與直梁。
 *
 * <p>單位固定，輸入與輸出都不需要換算：座標與位移 m、轉角 rad、力與反力 kN、彎矩 kN·m、
 * E 為 GPa、A 為 cm²、I 為 cm⁴、應力 MPa。內部換算為 EA [kN] = E × A × 100、
 * EI [kN·m²] = E × I × 0.01、σ [MPa] = N [kN] × 10 / A [cm²]。
 */
public final class Analysis {

    /** 桁架（ux、uy）與梁（uy、rz）每個節點都是 2 個自由度。 */
    private static final int DOFS_PER_NODE = 2;

    private Analysis() {
    }

    /**
     * 分析結構。
     *
     * <p>步驟：先以 {@link ModelValidator} 驗證；只對有連到桿件的節點編自由度（依 {@code nodes} 的順序）；
     * 組裝整體剛度矩陣 K 與載重向量 F；把自由度分成自由與受拘束兩組，用 {@link LinearSolver} 解
     * K_ff·D_f = F_f；再算反力 R = K·D − F 與各桿件內力。
     *
     * <p>沒有連到桿件的節點不參與計算，它身上的支承與載重都被忽略。同一節點的多筆載重會相加。
     * 所有自由度都被拘束（K_ff 為 0×0）是合法的，位移全為 0。
     *
     * <p>結果中的數值一定是有限數；絕對值小於 1e-12 的一律是 {@code 0.0}，不會出現 {@code -0.0}。
     *
     * @param model 要分析的模型
     * @return 位移、反力、桿件內力，以及驗證時產生的警告
     * @throws InvalidModelException 模型驗證有錯誤；{@link InvalidModelException#issues()} 列出原因
     * @throws UnstableStructureException 結構不穩定：消去過程中 |主元| ≤ 1e-9 × |該欄原始的對角元素|
     * @throws NumericalException 剛度矩陣、載重或結果出現非有限數
     * @throws NullPointerException {@code model} 為 {@code null}
     */
    public static AnalysisResult solve(StructureModel model)
            throws InvalidModelException, UnstableStructureException, NumericalException {
        Objects.requireNonNull(model, "model");

        List<ValidationIssue> issues = ModelValidator.validate(model);
        for (ValidationIssue issue : issues) {
            if (issue.isError()) {
                throw new InvalidModelException(issues);
            }
        }

        StructureKind kind = model.kind();
        Topology topology = Topology.of(model);

        // 只有連到桿件的節點才有自由度，依 nodes 的順序編號。
        List<Node> activeNodes = new ArrayList<>();
        Map<Integer, Integer> indexByNode = new HashMap<>();
        for (Node node : model.nodes()) {
            if (topology.isConnected(node.id())) {
                indexByNode.put(node.id(), activeNodes.size());
                activeNodes.add(node);
            }
        }
        int size = DOFS_PER_NODE * activeNodes.size();

        // 組裝 K
        double[][] stiffness = new double[size][size];
        List<Element> elements = new ArrayList<>();
        for (Member member : model.members()) {
            Element element = Element.of(kind, member, topology.node(member.start()), topology.node(member.end()));
            elements.add(element);
            int[] map = dofMap(element, indexByNode);
            double[][] k = element.stiffness();
            for (int row = 0; row < map.length; row++) {
                for (int column = 0; column < map.length; column++) {
                    stiffness[map[row]][map[column]] += k[row][column];
                }
            }
        }

        // 組裝 F：只取這種結構用得到的分量，同一節點的多筆載重相加。
        double[] load = new double[size];
        for (NodalLoad nodalLoad : model.loads()) {
            Integer index = indexByNode.get(nodalLoad.node());
            if (index == null) {
                continue;
            }
            for (int k = 0; k < DOFS_PER_NODE; k++) {
                load[DOFS_PER_NODE * index + k] += nodalLoad.component(kind.dofs().get(k));
            }
        }

        // 邊界條件
        boolean[] restrained = new boolean[size];
        Set<Integer> supportedNodes = new HashSet<>();
        for (Support support : model.supports()) {
            Integer index = indexByNode.get(support.node());
            if (index == null) {
                continue;
            }
            supportedNodes.add(support.node());
            for (int k = 0; k < DOFS_PER_NODE; k++) {
                if (support.type().restrains(kind.dofs().get(k), kind)) {
                    restrained[DOFS_PER_NODE * index + k] = true;
                }
            }
        }

        requireFinite(stiffness, load);

        // 解 K_ff · D_f = F_f
        int freeCount = 0;
        for (boolean isRestrained : restrained) {
            if (!isRestrained) {
                freeCount++;
            }
        }
        int[] free = new int[freeCount];
        for (int dof = 0, next = 0; dof < size; dof++) {
            if (!restrained[dof]) {
                free[next++] = dof;
            }
        }
        double[][] freeStiffness = new double[freeCount][freeCount];
        double[] freeLoad = new double[freeCount];
        for (int row = 0; row < freeCount; row++) {
            freeLoad[row] = load[free[row]];
            for (int column = 0; column < freeCount; column++) {
                freeStiffness[row][column] = stiffness[free[row]][free[column]];
            }
        }

        double[] freeDisplacement;
        try {
            freeDisplacement = LinearSolver.solve(freeStiffness, freeLoad);
        } catch (SingularMatrixException e) {
            // 主元所在的欄對應到一個自由度，由它指出可能缺少拘束的位置。
            int dof = free[e.column()];
            throw new UnstableStructureException(
                    activeNodes.get(dof / DOFS_PER_NODE).id(), kind.dofs().get(dof % DOFS_PER_NODE));
        } catch (ArithmeticException e) {
            throw new NumericalException("求解位移時出現非有限數", e);
        }

        double[] displacement = new double[size];
        for (int k = 0; k < freeCount; k++) {
            displacement[free[k]] = freeDisplacement[k];
        }

        // 反力 R = K·D − F（只算受拘束的自由度）
        double[] reaction = new double[size];
        for (int dof = 0; dof < size; dof++) {
            if (!restrained[dof]) {
                continue;
            }
            double sum = 0.0;
            for (int column = 0; column < size; column++) {
                sum += stiffness[dof][column] * displacement[column];
            }
            reaction[dof] = sum - load[dof];
        }

        List<NodeDisplacement> displacements = new ArrayList<>();
        List<Reaction> reactions = new ArrayList<>();
        for (int index = 0; index < activeNodes.size(); index++) {
            int node = activeNodes.get(index).id();
            displacements.add(new NodeDisplacement(
                    node,
                    Numbers.clean(component(displacement, index, kind, Dof.UX), "位移 ux"),
                    Numbers.clean(component(displacement, index, kind, Dof.UY), "位移 uy"),
                    Numbers.clean(component(displacement, index, kind, Dof.RZ), "轉角 rz")));
            if (supportedNodes.contains(node)) {
                reactions.add(new Reaction(
                        node,
                        Numbers.clean(component(reaction, index, kind, Dof.UX), "反力 rx"),
                        Numbers.clean(component(reaction, index, kind, Dof.UY), "反力 ry"),
                        Numbers.clean(component(reaction, index, kind, Dof.RZ), "反力矩 mz")));
            }
        }

        List<MemberResult> members = new ArrayList<>();
        for (Element element : elements) {
            int[] map = dofMap(element, indexByNode);
            double[] local = new double[map.length];
            for (int k = 0; k < map.length; k++) {
                local[k] = displacement[map[k]];
            }
            members.add(kind == StructureKind.TRUSS ? trussResult(element, local) : beamResult(element, local));
        }

        List<ValidationIssue> warnings = new ArrayList<>(issues);
        return new AnalysisResult(kind, displacements, reactions, members, warnings);
    }

    /** 元素的 4 個自由度在整體向量中的位置。 */
    private static int[] dofMap(Element element, Map<Integer, Integer> indexByNode) {
        int i = DOFS_PER_NODE * indexByNode.get(element.first().id());
        int j = DOFS_PER_NODE * indexByNode.get(element.second().id());
        return new int[] {i, i + 1, j, j + 1};
    }

    /** 從整體向量取出某節點在指定自由度上的值；這種結構不使用該自由度時為 0。 */
    private static double component(double[] values, int nodeIndex, StructureKind kind, Dof dof) {
        int position = kind.dofs().indexOf(dof);
        return position < 0 ? 0.0 : values[DOFS_PER_NODE * nodeIndex + position];
    }

    private static MemberResult trussResult(Element element, double[] local) throws NumericalException {
        double axial = element.axialForce(local);
        // σ [MPa] = N [kN] × 10 / A [cm²]
        double stress = axial * 10.0 / element.member().area();
        return new MemberResult(
                element.member().id(),
                Numbers.clean(element.length(), "桿件長度"),
                Numbers.clean(axial, "軸力"),
                Numbers.clean(stress, "應力"),
                0.0,
                0.0,
                0.0,
                0.0);
    }

    private static MemberResult beamResult(Element element, double[] local) throws NumericalException {
        // 端力 [Fyi, Mi, Fyj, Mj] = k·d 換成教科書慣例：
        // V(0) = Fyi、M(0) = −Mi、V(L) = −Fyj、M(L) = Mj。
        double[] end = element.endForces(local);
        return new MemberResult(
                element.member().id(),
                Numbers.clean(element.length(), "桿件長度"),
                0.0,
                0.0,
                Numbers.clean(end[0], "剪力"),
                Numbers.clean(-end[1], "彎矩"),
                Numbers.clean(-end[2], "剪力"),
                Numbers.clean(end[3], "彎矩"));
    }

    private static void requireFinite(double[][] stiffness, double[] load) throws NumericalException {
        for (double[] row : stiffness) {
            for (double value : row) {
                if (!Double.isFinite(value)) {
                    throw new NumericalException("剛度矩陣含有非有限數");
                }
            }
        }
        for (double value : load) {
            if (!Double.isFinite(value)) {
                throw new NumericalException("載重向量含有非有限數");
            }
        }
    }
}
