package com.mikepai.structureanalysis.core;

/** 支承種類。實際拘束哪些自由度會隨結構種類而不同，見 {@link #restrains(Dof, StructureKind)}。 */
public enum SupportType {
    /** 鉸支承：拘束 ux、uy。在梁上只拘束 uy。 */
    PIN("pin"),
    /** 可沿 x 方向滑動的滾支承：拘束 uy。 */
    ROLLER_X("rollerX"),
    /** 可沿 y 方向滑動的滾支承：拘束 ux。梁不使用 ux，所以在梁上沒有作用。 */
    ROLLER_Y("rollerY"),
    /** 固定端：拘束 ux、uy、rz。在桁架上等同鉸支承；在梁上拘束 uy、rz。 */
    FIXED("fixed");

    private final String jsonName;

    SupportType(String jsonName) {
        this.jsonName = jsonName;
    }

    /**
     * 規格與 JSON 中使用的名稱。
     *
     * @return {@code "pin"}、{@code "rollerX"}、{@code "rollerY"} 或 {@code "fixed"}
     */
    public String jsonName() {
        return jsonName;
    }

    /**
     * 這種支承在指定的結構種類中是否拘束指定的自由度。
     *
     * <p>該結構種類不使用的自由度一律回傳 {@code false}（例如桁架的 rz、梁的 ux），
     * 所以回傳值可以直接拿來計算「有效拘束」的數量。
     *
     * @param dof 自由度
     * @param kind 結構種類
     * @return 會拘束時為 {@code true}
     */
    public boolean restrains(Dof dof, StructureKind kind) {
        if (!kind.uses(dof)) {
            return false;
        }
        return switch (this) {
            case PIN -> dof == Dof.UX || dof == Dof.UY;
            case ROLLER_X -> dof == Dof.UY;
            case ROLLER_Y -> dof == Dof.UX;
            case FIXED -> true;
        };
    }

    /**
     * 由規格中的名稱取得支承種類。
     *
     * @param jsonName {@code "pin"}、{@code "rollerX"}、{@code "rollerY"} 或 {@code "fixed"}
     * @return 對應的支承種類
     * @throws IllegalArgumentException 名稱不是上述四者之一
     */
    public static SupportType fromJsonName(String jsonName) {
        for (SupportType type : values()) {
            if (type.jsonName.equals(jsonName)) {
                return type;
            }
        }
        throw new IllegalArgumentException("未知的支承種類：" + jsonName);
    }
}
