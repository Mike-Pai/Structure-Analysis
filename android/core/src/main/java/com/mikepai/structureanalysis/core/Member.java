package com.mikepai.structureanalysis.core;

/**
 * 桿件：連接兩個節點的直線元素。
 *
 * <p>桁架只使用 E、A；梁只使用 E、I（用不到的那一個只要求是有限數）。建構時不做任何檢查，斷面性質是否合理由
 * {@link ModelValidator} 回報。
 *
 * @param id 桿件編號。正整數，在模型內唯一，不必連續
 * @param start 起點的節點 id
 * @param end 終點的節點 id
 * @param elasticModulus 彈性模數 E（GPa）
 * @param area 斷面積 A（cm²）
 * @param inertia 慣性矩 I（cm⁴）
 */
public record Member(int id, int start, int end, double elasticModulus, double area, double inertia) {

    /** 預設彈性模數 E = 200 GPa（結構用鋼）。 */
    public static final double DEFAULT_ELASTIC_MODULUS = 200.0;

    /** 預設斷面積 A = 10 cm²。 */
    public static final double DEFAULT_AREA = 10.0;

    /** 預設慣性矩 I = 1000 cm⁴。 */
    public static final double DEFAULT_INERTIA = 1000.0;

    /**
     * 建立使用預設斷面性質（E = 200 GPa、A = 10 cm²、I = 1000 cm⁴）的桿件。
     *
     * @param id 桿件編號
     * @param start 起點的節點 id
     * @param end 終點的節點 id
     * @return 新的桿件
     */
    public static Member of(int id, int start, int end) {
        return new Member(id, start, end, DEFAULT_ELASTIC_MODULUS, DEFAULT_AREA, DEFAULT_INERTIA);
    }

    /**
     * 軸向剛度 EA。
     *
     * @return EA（kN），等於 E [GPa] × A [cm²] × 100
     */
    public double axialRigidity() {
        return elasticModulus * area * 100.0;
    }

    /**
     * 撓曲剛度 EI。
     *
     * @return EI（kN·m²），等於 E [GPa] × I [cm⁴] × 0.01
     */
    public double flexuralRigidity() {
        return elasticModulus * inertia * 0.01;
    }
}
