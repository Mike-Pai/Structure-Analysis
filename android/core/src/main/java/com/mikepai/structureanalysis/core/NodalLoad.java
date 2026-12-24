package com.mikepai.structureanalysis.core;

/**
 * 作用在節點上的集中載重。
 *
 * <p>桁架忽略 {@code m}；梁忽略 {@code fx}。同一節點有多筆載重時，計算時會相加。
 *
 * @param node 作用節點的 id
 * @param fx x 方向的力（kN），向右為正
 * @param fy y 方向的力（kN），向上為正（向下的載重要填負值）
 * @param m 彎矩（kN·m），逆時針為正
 */
public record NodalLoad(int node, double fx, double fy, double m) {

    /**
     * 建立只有力、沒有彎矩的載重。
     *
     * @param node 作用節點的 id
     * @param fx x 方向的力（kN），向右為正
     * @param fy y 方向的力（kN），向上為正
     * @return 新的載重
     */
    public static NodalLoad force(int node, double fx, double fy) {
        return new NodalLoad(node, fx, fy, 0.0);
    }

    /**
     * 這筆載重在指定自由度方向上的分量。
     *
     * @param dof 自由度
     * @return ux 對應 {@code fx}（kN）、uy 對應 {@code fy}（kN）、rz 對應 {@code m}（kN·m）
     */
    public double component(Dof dof) {
        return switch (dof) {
            case UX -> fx;
            case UY -> fy;
            case RZ -> m;
        };
    }
}
