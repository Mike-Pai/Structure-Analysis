package com.mikepai.structureanalysis.core;

import java.util.List;
import java.util.Objects;

/**
 * 一個完整的結構模型：計算核心的輸入。
 *
 * <p>單位固定：座標 m、力 kN、彎矩 kN·m、E 為 GPa、A 為 cm²、I 為 cm⁴。
 *
 * <p>建構時會把四個清單複製成不可變的 {@link List}，之後修改原本傳入的清單不會影響這個模型。
 * 建構時只檢查 {@code null}；模型內容是否合理（id 重複、參照不存在的節點等）由
 * {@link ModelValidator#validate(StructureModel)} 回報。
 *
 * @param kind 結構種類
 * @param nodes 節點。自由度依這個清單的順序編號，結果也依這個順序輸出
 * @param members 桿件。結果依這個清單的順序輸出
 * @param supports 支承
 * @param loads 節點載重
 */
public record StructureModel(
        StructureKind kind,
        List<Node> nodes,
        List<Member> members,
        List<Support> supports,
        List<NodalLoad> loads) {

    /**
     * 建立模型並對各清單做防禦性複製。
     *
     * @throws NullPointerException 任何一個參數為 {@code null}，或清單內含 {@code null} 元素
     */
    public StructureModel {
        Objects.requireNonNull(kind, "kind");
        nodes = ImmutableLists.copyOf(nodes, "nodes");
        members = ImmutableLists.copyOf(members, "members");
        supports = ImmutableLists.copyOf(supports, "supports");
        loads = ImmutableLists.copyOf(loads, "loads");
    }
}
