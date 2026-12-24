package com.mikepai.structureanalysis.core;

/**
 * 節點。
 *
 * <p>建構時不做任何檢查；id 是否重複、座標是否為有限數等由 {@link ModelValidator} 回報。
 *
 * @param id 節點編號。正整數，在模型內唯一，不必連續；所有參照都用它，不用陣列索引
 * @param x x 座標（m），向右為正
 * @param y y 座標（m），向上為正。梁的節點必須在 x 軸上（y = 0）
 */
public record Node(int id, double x, double y) {
}
