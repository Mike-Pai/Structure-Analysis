package com.mikepai.structureanalysis.core;

/**
 * 整體平衡的殘差：所有外力加上所有反力之後剩下的不平衡量。正確的解三個值都應該非常接近 0。
 *
 * @param fx x 方向合力 ΣFx（kN）
 * @param fy y 方向合力 ΣFy（kN）
 * @param moment 對原點的合力矩 ΣM（kN·m），逆時針為正
 */
public record EquilibriumResidual(double fx, double fy, double moment) {

    /**
     * 三個殘差中絕對值最大的一個（力與力矩直接比大小，單位分別是 kN 與 kN·m）。
     *
     * @return 最大的絕對值
     */
    public double maxAbs() {
        return Math.max(Math.abs(fx), Math.max(Math.abs(fy), Math.abs(moment)));
    }
}
