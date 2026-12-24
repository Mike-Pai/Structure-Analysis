package com.mikepai.structureanalysis.core;

import java.util.Objects;

/**
 * 結構不穩定：支承不足以阻止剛體運動，或結構本身是機構（mechanism），剛度矩陣因此奇異。
 *
 * <p>{@link #node()} 與 {@link #dof()} 指出消去過程中主元為 0 的那個自由度，也就是最可能缺少拘束或
 * 缺少桿件的位置；它是提示，不保證是唯一的原因。
 */
public final class UnstableStructureException extends AnalysisException {

    private static final long serialVersionUID = 1L;

    private final int node;
    private final Dof dof;

    /**
     * 建立例外。
     *
     * @param node 可能缺少拘束的節點 id
     * @param dof 該節點上可能缺少拘束的自由度
     * @throws NullPointerException {@code dof} 為 {@code null}
     */
    public UnstableStructureException(int node, Dof dof) {
        super("結構不穩定：節點 " + node + " 的 " + Objects.requireNonNull(dof, "dof").jsonName() + " 沒有足夠的拘束");
        this.node = node;
        this.dof = dof;
    }

    /**
     * 可能缺少拘束的節點。
     *
     * @return 節點 id
     */
    public int node() {
        return node;
    }

    /**
     * 該節點上可能缺少拘束的自由度。
     *
     * @return 自由度
     */
    public Dof dof() {
        return dof;
    }
}
