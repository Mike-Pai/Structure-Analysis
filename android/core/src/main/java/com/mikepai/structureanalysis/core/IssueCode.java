package com.mikepai.structureanalysis.core;

import java.util.Optional;

/**
 * 驗證代碼。每個代碼對應規格中的一個字串（見 {@link #code()}），並有固定的嚴重程度。
 *
 * <p>長度與座標的容許誤差一律是 1e-9 m。
 */
public enum IssueCode {
    /** 沒有節點。 */
    NO_NODES("noNodes", Severity.ERROR),
    /** 沒有桿件。 */
    NO_MEMBERS("noMembers", Severity.ERROR),
    /** 節點 id 重複。 */
    DUPLICATE_NODE_ID("duplicateNodeID", Severity.ERROR),
    /** 桿件 id 重複。 */
    DUPLICATE_MEMBER_ID("duplicateMemberID", Severity.ERROR),
    /** 桿件、支承或載重參照了不存在的節點。 */
    MISSING_NODE("missingNode", Severity.ERROR),
    /** 桿件兩端是同一個節點，或兩端座標距離小於 1e-9 m。 */
    ZERO_LENGTH_MEMBER("zeroLengthMember", Severity.ERROR),
    /** 兩支桿件連接同一對節點（不分先後）。 */
    DUPLICATE_MEMBER("duplicateMember", Severity.ERROR),
    /** 兩個不同節點的座標距離小於 1e-9 m。 */
    COINCIDENT_NODES("coincidentNodes", Severity.ERROR),
    /** 桁架桿件的 E 或 A ≤ 0；梁桿件的 E 或 I ≤ 0；或 E、A、I 其中任何一個不是有限數。 */
    NON_POSITIVE_PROPERTY("nonPositiveProperty", Severity.ERROR),
    /** 節點座標或載重不是有限數。 */
    NON_FINITE_VALUE("nonFiniteValue", Severity.ERROR),
    /** 同一節點有多筆支承。 */
    DUPLICATE_SUPPORT("duplicateSupport", Severity.ERROR),
    /** 沒有任何有效的支承（只計算有連到桿件的節點上、對該結構種類有效的拘束）。 */
    NO_SUPPORTS("noSupports", Severity.ERROR),
    /** 結構種類是梁，但有節點不在 x 軸上（|y| 大於 1e-9 m）。 */
    BEAM_NODE_OFF_AXIS("beamNodeOffAxis", Severity.ERROR),
    /** 結構種類是梁，且兩支桿件在 x 軸上的區間有正長度的重疊。 */
    OVERLAPPING_MEMBERS("overlappingMembers", Severity.ERROR),
    /** 受拘束的自由度數不足：桁架少於 3，梁少於 2。 */
    INSUFFICIENT_RESTRAINTS("insufficientRestraints", Severity.ERROR),
    /** 節點沒有連到任何桿件。這種節點不參與計算，它身上的支承與載重都被忽略。 */
    UNCONNECTED_NODE("unconnectedNode", Severity.WARNING),
    /** 沒有任何會產生作用的非零載重；照樣求解，結果全為 0。 */
    NO_LOADS("noLoads", Severity.WARNING),
    /** 梁上的 {@link SupportType#ROLLER_Y}：梁不使用 ux，這個支承沒有作用。 */
    INEFFECTIVE_SUPPORT("ineffectiveSupport", Severity.WARNING);

    private final String code;
    private final Severity severity;

    IssueCode(String code, Severity severity) {
        this.code = code;
        this.severity = severity;
    }

    /**
     * 規格中的字串代碼，三份實作（Python、Swift、Java）與測試基準共用。
     *
     * @return 例如 {@code "duplicateNodeID"}
     */
    public String code() {
        return code;
    }

    /**
     * 這個代碼的嚴重程度。
     *
     * @return {@link Severity#ERROR} 或 {@link Severity#WARNING}
     */
    public Severity severity() {
        return severity;
    }

    /**
     * 由規格中的字串代碼找出對應的列舉值。
     *
     * @param code 字串代碼，例如 {@code "noLoads"}
     * @return 對應的列舉值；沒有這個代碼時為空
     */
    public static Optional<IssueCode> fromCode(String code) {
        for (IssueCode value : values()) {
            if (value.code.equals(code)) {
                return Optional.of(value);
            }
        }
        return Optional.empty();
    }
}
