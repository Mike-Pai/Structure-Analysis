package com.mikepai.structureanalysis.core;

/**
 * 節點自由度。
 *
 * <p>座標系：x 向右為正、y 向上為正、轉角以逆時針為正。
 */
public enum Dof {
    /** x 方向位移（m）。只有桁架使用。 */
    UX("ux"),
    /** y 方向位移（m）。桁架與梁都使用。 */
    UY("uy"),
    /** 繞 z 軸的轉角（rad，逆時針為正）。只有梁使用。 */
    RZ("rz");

    private final String jsonName;

    Dof(String jsonName) {
        this.jsonName = jsonName;
    }

    /**
     * 規格與 JSON 中使用的名稱。
     *
     * @return {@code "ux"}、{@code "uy"} 或 {@code "rz"}
     */
    public String jsonName() {
        return jsonName;
    }
}
