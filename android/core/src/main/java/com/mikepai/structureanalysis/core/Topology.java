package com.mikepai.structureanalysis.core;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * 模型的查找表：由 id 找節點，以及哪些節點有連到桿件。
 *
 * <p>驗證、求解與結果的衍生計算都用同一份邏輯，確保「有連到桿件的節點」的定義一致。
 */
final class Topology {

    private final Map<Integer, Node> nodeById = new HashMap<>();
    private final Set<Integer> connected = new HashSet<>();

    private Topology() {
    }

    static Topology of(StructureModel model) {
        Topology topology = new Topology();
        for (Node node : model.nodes()) {
            // id 重複時以先出現的為準；重複本身由驗證回報。
            topology.nodeById.putIfAbsent(node.id(), node);
        }
        for (Member member : model.members()) {
            topology.connected.add(member.start());
            topology.connected.add(member.end());
        }
        return topology;
    }

    /** 由 id 取得節點；不存在時回傳 {@code null}。 */
    Node node(int id) {
        return nodeById.get(id);
    }

    /** 這個 id 的節點是否存在。 */
    boolean exists(int id) {
        return nodeById.containsKey(id);
    }

    /** 這個 id 是否被任何桿件當成端點。 */
    boolean isConnected(int id) {
        return connected.contains(id);
    }

    /** 節點存在且有連到桿件：只有這種節點參與計算。 */
    boolean isActive(int id) {
        return exists(id) && isConnected(id);
    }
}
