package com.mikepai.structureanalysis.core;

/**
 * 一支桿件的內力結果。
 *
 * <p>桁架只有 {@code axial}、{@code stress} 有值，四個梁的欄位填 0；梁則相反。
 *
 * <p>梁的內力採教科書慣例：彎矩以下緣受拉（sagging）為正；剪力以「斷面左側向上、右側向下」為正。
 * 「Start」一律指 x 較小的那一端、「End」指 x 較大的那一端，與模型中 {@code start}、{@code end}
 * 的先後無關。只有節點載重時，剪力在桿件內為常數，彎矩為直線。
 *
 * @param member 桿件 id
 * @param length 桿件長度（m）
 * @param axial 桁架軸力（kN），拉力為正、壓力為負
 * @param stress 桁架軸向應力（MPa），拉應力為正
 * @param shearStart 梁左端的剪力（kN）
 * @param momentStart 梁左端的彎矩（kN·m）
 * @param shearEnd 梁右端的剪力（kN）
 * @param momentEnd 梁右端的彎矩（kN·m）
 */
public record MemberResult(
        int member,
        double length,
        double axial,
        double stress,
        double shearStart,
        double momentStart,
        double shearEnd,
        double momentEnd) {
}
