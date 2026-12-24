package com.mikepai.structureanalysis.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * 分析結果。
 *
 * <p>單位：位移 m、轉角 rad、力 kN、彎矩 kN·m、應力 MPa。所有數值都是有限數，絕對值小於 1e-12 的
 * 一律是 {@code 0.0}（不會出現 {@code -0.0}）。
 *
 * @param kind 結構種類
 * @param displacements 位移：每個有連到桿件的節點一筆，依模型 {@code nodes} 的順序
 * @param reactions 反力：每個有支承且有連到桿件的節點一筆，依模型 {@code nodes} 的順序
 * @param members 桿件內力：每支桿件一筆，依模型 {@code members} 的順序
 * @param warnings 驗證時產生的警告（不影響求解）
 */
public record AnalysisResult(
        StructureKind kind,
        List<NodeDisplacement> displacements,
        List<Reaction> reactions,
        List<MemberResult> members,
        List<ValidationIssue> warnings) {

    /**
     * 建立結果並對各清單做防禦性複製。一般由 {@link Analysis#solve(StructureModel)} 產生，不需要自行建立。
     *
     * @throws NullPointerException 任何一個參數為 {@code null}，或清單內含 {@code null} 元素
     */
    public AnalysisResult {
        Objects.requireNonNull(kind, "kind");
        displacements = ImmutableLists.copyOf(displacements, "displacements");
        reactions = ImmutableLists.copyOf(reactions, "reactions");
        members = ImmutableLists.copyOf(members, "members");
        warnings = ImmutableLists.copyOf(warnings, "warnings");
    }

    /**
     * 沿著每支梁取樣，得到畫變形曲線、轉角、彎矩圖與剪力圖所需的點。
     *
     * <p>位移用三次 Hermite 形狀函數由節點位移內插（只有節點載重時這就是精確解），轉角是它對 x 的導數；
     * 彎矩為 {@code momentStart + shearStart·x'}、剪力為 {@code shearStart}，其中 x' 是到桿件左端的距離。
     *
     * <p>回傳的點依模型 {@code members} 的順序一支一支排列；每支桿件有 {@code samplesPerMember} 個點，
     * 由左端（x 較小）到右端等距分布，兩端都包含。相鄰桿件共用的節點因此會出現兩次，
     * 剪力在集中載重處的不連續才畫得出來。
     *
     * @param model 產生這份結果的模型（用來取得節點座標與桿件的連接關係）
     * @param samplesPerMember 每支桿件的取樣點數，至少為 2
     * @return 不可變的取樣點清單；結構種類是桁架時為空清單
     * @throws NullPointerException {@code model} 為 {@code null}
     * @throws IllegalArgumentException {@code samplesPerMember} 小於 2，或模型與這份結果對不起來
     * @throws ArithmeticException 取樣值出現非有限數（數值溢位）
     */
    public List<BeamSample> beamSamples(StructureModel model, int samplesPerMember) {
        requireSameKind(model);
        if (samplesPerMember < 2) {
            throw new IllegalArgumentException("samplesPerMember 至少要 2，收到 " + samplesPerMember);
        }
        if (kind != StructureKind.BEAM) {
            return Collections.emptyList();
        }

        Topology topology = Topology.of(model);
        Map<Integer, NodeDisplacement> displacementByNode = new HashMap<>();
        for (NodeDisplacement displacement : displacements) {
            displacementByNode.put(displacement.node(), displacement);
        }
        Map<Integer, MemberResult> resultByMember = new HashMap<>();
        for (MemberResult result : members) {
            resultByMember.put(result.member(), result);
        }

        List<BeamSample> samples = new ArrayList<>();
        for (Member member : model.members()) {
            MemberResult result = resultByMember.get(member.id());
            Node start = topology.node(member.start());
            Node end = topology.node(member.end());
            if (result == null || start == null || end == null) {
                throw new IllegalArgumentException("模型與結果不符：桿件 " + member.id());
            }
            boolean startIsLeft = Element.startIsLeft(start, end);
            Node left = startIsLeft ? start : end;
            Node right = startIsLeft ? end : start;
            NodeDisplacement leftDisplacement = displacementByNode.get(left.id());
            NodeDisplacement rightDisplacement = displacementByNode.get(right.id());
            if (leftDisplacement == null || rightDisplacement == null) {
                throw new IllegalArgumentException("模型與結果不符：桿件 " + member.id());
            }

            double length = result.length();
            double vi = leftDisplacement.uy();
            double ti = leftDisplacement.rz();
            double vj = rightDisplacement.uy();
            double tj = rightDisplacement.rz();
            for (int k = 0; k < samplesPerMember; k++) {
                double xi = (double) k / (samplesPerMember - 1);
                double xi2 = xi * xi;
                double xi3 = xi2 * xi;
                // 三次 Hermite 形狀函數
                double n1 = 1 - 3 * xi2 + 2 * xi3;
                double n2 = length * (xi - 2 * xi2 + xi3);
                double n3 = 3 * xi2 - 2 * xi3;
                double n4 = length * (-xi2 + xi3);
                double uy = n1 * vi + n2 * ti + n3 * vj + n4 * tj;
                // 轉角 = dv/dx = (dv/dξ) / L
                double rz = (6 * (xi2 - xi) * (vi - vj)) / length
                        + (1 - 4 * xi + 3 * xi2) * ti
                        + (3 * xi2 - 2 * xi) * tj;
                double offset = xi * length;
                double moment = result.momentStart() + result.shearStart() * offset;
                samples.add(new BeamSample(
                        member.id(),
                        Numbers.cleanUnchecked((1 - xi) * left.x() + xi * right.x(), "取樣點座標"),
                        Numbers.cleanUnchecked(uy, "取樣點位移"),
                        Numbers.cleanUnchecked(rz, "取樣點轉角"),
                        Numbers.cleanUnchecked(moment, "取樣點彎矩"),
                        Numbers.cleanUnchecked(result.shearStart(), "取樣點剪力")));
            }
        }
        return Collections.unmodifiableList(samples);
    }

    /**
     * 檢查整體平衡：把所有外力與反力加起來，回傳剩下的不平衡量。
     *
     * <p>ΣFx、ΣFy 是外力加反力；ΣM 是它們對原點的力矩和（{@code x·Fy − y·Fx}，梁再加上節點彎矩與反力矩）。
     * 外力的算法與求解時相同：只計入有連到桿件的節點上、這種結構用得到的分量
     * （桁架忽略 {@code m}，梁忽略 {@code fx}），同一節點的多筆載重先相加。
     *
     * @param model 產生這份結果的模型（用來取得節點座標與載重）
     * @return 三個方向的殘差；正確的解應該都非常接近 0
     * @throws NullPointerException {@code model} 為 {@code null}
     * @throws IllegalArgumentException 模型與這份結果對不起來
     * @throws ArithmeticException 殘差出現非有限數（數值溢位）
     */
    public EquilibriumResidual equilibriumResidual(StructureModel model) {
        requireSameKind(model);
        Topology topology = Topology.of(model);
        double sumFx = 0.0;
        double sumFy = 0.0;
        double sumMoment = 0.0;

        // 與求解時相同：同一節點的多筆載重先相加，之後才乘上力臂。
        // 個別極大、合計卻很小的載重如果各自先乘上力臂，會溢位成 ±∞ 再互減成 NaN。
        Map<Integer, double[]> loadByNode = new LinkedHashMap<>();
        for (NodalLoad load : model.loads()) {
            if (!topology.isActive(load.node())) {
                continue;
            }
            double[] total = loadByNode.computeIfAbsent(load.node(), id -> new double[3]);
            total[0] += kind.uses(Dof.UX) ? load.fx() : 0.0;
            total[1] += kind.uses(Dof.UY) ? load.fy() : 0.0;
            total[2] += kind.uses(Dof.RZ) ? load.m() : 0.0;
        }
        for (Map.Entry<Integer, double[]> entry : loadByNode.entrySet()) {
            Node node = topology.node(entry.getKey());
            double fx = entry.getValue()[0];
            double fy = entry.getValue()[1];
            double m = entry.getValue()[2];
            sumFx += fx;
            sumFy += fy;
            sumMoment += node.x() * fy - node.y() * fx + m;
        }
        for (Reaction reaction : reactions) {
            Node node = topology.node(reaction.node());
            if (node == null) {
                throw new IllegalArgumentException("模型與結果不符：節點 " + reaction.node());
            }
            sumFx += reaction.rx();
            sumFy += reaction.ry();
            sumMoment += node.x() * reaction.ry() - node.y() * reaction.rx() + reaction.mz();
        }

        return new EquilibriumResidual(
                Numbers.cleanUnchecked(sumFx, "ΣFx"),
                Numbers.cleanUnchecked(sumFy, "ΣFy"),
                Numbers.cleanUnchecked(sumMoment, "ΣM"));
    }

    private void requireSameKind(StructureModel model) {
        Objects.requireNonNull(model, "model");
        if (model.kind() != kind) {
            throw new IllegalArgumentException(
                    "模型與結果不符：結果是 " + kind.jsonName() + "，模型是 " + model.kind().jsonName());
        }
    }
}
