package com.mikepai.structureanalysis.core;

/**
 * 一個支承的反力：支承作用在結構上的力，沿座標軸正向為正。未受拘束的分量填 0。
 *
 * <p>已經扣掉直接作用在受拘束自由度上的外力（R = K·D − F）。
 *
 * @param node 節點 id
 * @param rx x 方向反力（kN），向右為正
 * @param ry y 方向反力（kN），向上為正
 * @param mz 反力矩（kN·m），逆時針為正
 */
public record Reaction(int node, double rx, double ry, double mz) {
}
