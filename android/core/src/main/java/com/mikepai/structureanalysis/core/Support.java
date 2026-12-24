package com.mikepai.structureanalysis.core;

import java.util.Objects;

/**
 * 支承。每個節點最多一筆；同一節點有多筆時 {@link ModelValidator} 會回報
 * {@link IssueCode#DUPLICATE_SUPPORT}。
 *
 * @param node 所在節點的 id
 * @param type 支承種類
 */
public record Support(int node, SupportType type) {

    /**
     * 建立支承。
     *
     * @throws NullPointerException {@code type} 為 {@code null}
     */
    public Support {
        Objects.requireNonNull(type, "type");
    }
}
