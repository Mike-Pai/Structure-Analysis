package com.mikepai.structureanalysis.core;

/**
 * 梁上一個取樣點的位移與內力，用來畫變形曲線、彎矩圖與剪力圖。
 *
 * <p>正負號與 {@link MemberResult} 相同：彎矩以下緣受拉為正，剪力以「斷面左側向上」為正。
 *
 * @param member 取樣點所在桿件的 id
 * @param x 取樣點的 x 座標（m，整體座標）
 * @param uy 垂直位移（m），向上為正
 * @param rz 轉角（rad），逆時針為正
 * @param moment 彎矩（kN·m）
 * @param shear 剪力（kN）
 */
public record BeamSample(int member, double x, double uy, double rz, double moment, double shear) {
}
