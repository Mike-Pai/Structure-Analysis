package com.mikepai.structureanalysis.core;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** 模型驗證有錯誤，因此沒有求解。 */
public final class InvalidModelException extends AnalysisException {

    private static final long serialVersionUID = 1L;

    // 例外是 Serializable，驗證結果要跟著一起序列化；否則還原之後 issues() 會是 null。
    // 欄位宣告成 List（介面），但實際的物件一定是 ImmutableLists.copyOf 產生的清單，可以序列化。
    @SuppressWarnings("serial")
    private final List<ValidationIssue> issues;

    /**
     * 以驗證結果建立例外。
     *
     * @param issues {@link ModelValidator#validate(StructureModel)} 回傳的完整清單（錯誤與警告）
     * @throws NullPointerException {@code issues} 為 {@code null} 或內含 {@code null}
     */
    public InvalidModelException(List<ValidationIssue> issues) {
        super(describe(ImmutableLists.copyOf(issues, "issues")));
        this.issues = ImmutableLists.copyOf(issues, "issues");
    }

    /**
     * 驗證發現的所有問題，包含錯誤與警告。
     *
     * @return 不可變的清單，順序與 {@link ModelValidator#validate(StructureModel)} 相同
     */
    public List<ValidationIssue> issues() {
        return issues;
    }

    /**
     * 只取出錯誤（造成無法求解的原因）。
     *
     * @return 不可變的清單
     */
    public List<ValidationIssue> errors() {
        List<ValidationIssue> errors = new ArrayList<>();
        for (ValidationIssue issue : issues) {
            if (issue.isError()) {
                errors.add(issue);
            }
        }
        return Collections.unmodifiableList(errors);
    }

    private static String describe(List<ValidationIssue> issues) {
        StringBuilder message = new StringBuilder("模型驗證有錯誤：");
        boolean first = true;
        for (ValidationIssue issue : issues) {
            if (issue.isError()) {
                if (!first) {
                    message.append("、");
                }
                message.append(issue.code().code());
                first = false;
            }
        }
        return message.toString();
    }
}
