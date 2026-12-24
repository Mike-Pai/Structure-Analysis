package com.mikepai.structureanalysis.core;

/**
 * 一個節點的位移結果。該結構種類不使用的自由度填 0（桁架的 {@code rz}、梁的 {@code ux}）。
 *
 * @param node 節點 id
 * @param ux x 方向位移（m），向右為正
 * @param uy y 方向位移（m），向上為正
 * @param rz 轉角（rad），逆時針為正
 */
public record NodeDisplacement(int node, double ux, double uy, double rz) {
}
