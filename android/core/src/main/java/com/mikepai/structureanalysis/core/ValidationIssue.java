package com.mikepai.structureanalysis.core;

import java.io.Serializable;
import java.util.List;
import java.util.Objects;

/**
 * 驗證發現的一個問題。
 *
 * <p>{@code nodes} 與 {@code members} 列出相關的 id，方便畫面標示出問題所在；與特定節點或桿件
 * 無關的問題（例如 {@link IssueCode#NO_LOADS}）兩者都是空清單。
 *
 * <p>可以序列化，因為 {@link InvalidModelException} 會帶著它一起序列化。
 *
 * @param severity 嚴重程度
 * @param code 驗證代碼
 * @param nodes 相關節點的 id（不可變）
 * @param members 相關桿件的 id（不可變）
 */
public record ValidationIssue(Severity severity, IssueCode code, List<Integer> nodes, List<Integer> members)
        implements Serializable {

    /**
     * 建立一個問題並對清單做防禦性複製。
     *
     * @throws NullPointerException 任何一個參數為 {@code null}，或清單內含 {@code null}
     */
    public ValidationIssue {
        Objects.requireNonNull(severity, "severity");
        Objects.requireNonNull(code, "code");
        nodes = ImmutableLists.copyOf(nodes, "nodes");
        members = ImmutableLists.copyOf(members, "members");
    }

    /**
     * 以代碼本身的嚴重程度建立一個問題。
     *
     * @param code 驗證代碼
     * @param nodes 相關節點的 id
     * @param members 相關桿件的 id
     * @return 新的問題
     */
    public static ValidationIssue of(IssueCode code, List<Integer> nodes, List<Integer> members) {
        return new ValidationIssue(code.severity(), code, nodes, members);
    }

    /**
     * 是否為錯誤（會阻止求解）。
     *
     * @return 嚴重程度是 {@link Severity#ERROR} 時為 {@code true}
     */
    public boolean isError() {
        return severity == Severity.ERROR;
    }
}
