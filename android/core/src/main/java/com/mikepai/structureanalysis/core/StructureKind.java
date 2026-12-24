package com.mikepai.structureanalysis.core;

import java.util.List;

/** 結構種類。決定每個節點使用哪些自由度，以及桿件用哪一種元素計算。 */
public enum StructureKind {
    /** 2D 桁架：每節點使用 {@link Dof#UX}、{@link Dof#UY}，桿件只受軸力。 */
    TRUSS("truss", 3, Dof.UX, Dof.UY),
    /** 沿 x 軸的直梁：每節點使用 {@link Dof#UY}、{@link Dof#RZ}，Euler–Bernoulli 梁元素。 */
    BEAM("beam", 2, Dof.UY, Dof.RZ);

    private final String jsonName;
    private final int minimumRestraints;
    private final List<Dof> dofs;

    StructureKind(String jsonName, int minimumRestraints, Dof... dofs) {
        this.jsonName = jsonName;
        this.minimumRestraints = minimumRestraints;
        this.dofs = ImmutableLists.of(dofs);
    }

    /**
     * 規格與 JSON 中使用的名稱。
     *
     * @return {@code "truss"} 或 {@code "beam"}
     */
    public String jsonName() {
        return jsonName;
    }

    /**
     * 這種結構每個節點實際使用的自由度，順序就是節點內自由度的編號順序。
     *
     * @return 不可變的自由度清單（桁架為 ux、uy；梁為 uy、rz）
     */
    public List<Dof> dofs() {
        return dofs;
    }

    /**
     * 這種結構是否使用指定的自由度。
     *
     * @param dof 自由度
     * @return 有使用時為 {@code true}
     */
    public boolean uses(Dof dof) {
        return dofs.contains(dof);
    }

    /**
     * 要成為穩定結構至少需要拘束的自由度數（剛體運動的數量）。
     *
     * @return 桁架為 3，梁為 2
     */
    public int minimumRestraints() {
        return minimumRestraints;
    }

    /**
     * 由規格中的名稱取得結構種類。
     *
     * @param jsonName {@code "truss"} 或 {@code "beam"}
     * @return 對應的結構種類
     * @throws IllegalArgumentException 名稱不是上述兩者之一
     */
    public static StructureKind fromJsonName(String jsonName) {
        for (StructureKind kind : values()) {
            if (kind.jsonName.equals(jsonName)) {
                return kind;
            }
        }
        throw new IllegalArgumentException("未知的結構種類：" + jsonName);
    }
}
