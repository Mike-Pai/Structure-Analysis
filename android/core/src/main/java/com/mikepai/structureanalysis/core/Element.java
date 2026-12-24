package com.mikepai.structureanalysis.core;

/**
 * 一支桿件在求解時使用的元素：兩個端點、長度，以及 4×4 的元素剛度矩陣。
 *
 * <p>自由度順序固定是 [i 端的兩個自由度, j 端的兩個自由度]：桁架為 [uxi, uyi, uxj, uyj]，
 * 梁為 [vi, θi, vj, θj]。內部單位一律是 kN、m。
 */
final class Element {

    private final Member member;
    private final Node first;
    private final Node second;
    private final double length;
    private final double[][] stiffness;

    private Element(Member member, Node first, Node second, double length, double[][] stiffness) {
        this.member = member;
        this.first = first;
        this.second = second;
        this.length = length;
        this.stiffness = stiffness;
    }

    static Element of(StructureKind kind, Member member, Node start, Node end) {
        return kind == StructureKind.TRUSS ? truss(member, start, end) : beam(member, start, end);
    }

    /** 桁架元素：i 端是 {@code start}、j 端是 {@code end}。 */
    private static Element truss(Member member, Node start, Node end) {
        double length = Numbers.distance(start, end);
        double c = (end.x() - start.x()) / length;
        double s = (end.y() - start.y()) / length;
        double k = member.axialRigidity() / length;
        double cc = k * c * c;
        double cs = k * c * s;
        double ss = k * s * s;
        double[][] stiffness = {
            {cc, cs, -cc, -cs},
            {cs, ss, -cs, -ss},
            {-cc, -cs, cc, cs},
            {-cs, -ss, cs, ss},
        };
        return new Element(member, start, end, length, stiffness);
    }

    /** 梁元素：一律以 x 較小的節點為 i 端（左端），與 {@code start}、{@code end} 的先後無關。 */
    private static Element beam(Member member, Node start, Node end) {
        boolean startIsLeft = startIsLeft(start, end);
        Node left = startIsLeft ? start : end;
        Node right = startIsLeft ? end : start;
        double length = Numbers.distance(left, right);
        double k = member.flexuralRigidity() / (length * length * length);
        double l = length;
        double[][] stiffness = {
            {12 * k, 6 * l * k, -12 * k, 6 * l * k},
            {6 * l * k, 4 * l * l * k, -6 * l * k, 2 * l * l * k},
            {-12 * k, -6 * l * k, 12 * k, -6 * l * k},
            {6 * l * k, 2 * l * l * k, -6 * l * k, 4 * l * l * k},
        };
        return new Element(member, left, right, length, stiffness);
    }

    /** 梁元素判斷左端的規則：x 較小者為左；x 相同時以 {@code start} 為左。 */
    static boolean startIsLeft(Node start, Node end) {
        return start.x() <= end.x();
    }

    Member member() {
        return member;
    }

    /** i 端節點（桁架的起點、梁的左端）。 */
    Node first() {
        return first;
    }

    /** j 端節點（桁架的終點、梁的右端）。 */
    Node second() {
        return second;
    }

    /** 桿件長度（m）。 */
    double length() {
        return length;
    }

    /** 元素剛度矩陣 k（4×4）。 */
    double[][] stiffness() {
        return stiffness;
    }

    /** 節點對元素的端力 k·d，沿各自由度的正向為正。 */
    double[] endForces(double[] displacements) {
        double[] forces = new double[4];
        for (int row = 0; row < 4; row++) {
            double sum = 0.0;
            for (int column = 0; column < 4; column++) {
                sum += stiffness[row][column] * displacements[column];
            }
            forces[row] = sum;
        }
        return forces;
    }

    /** 桁架軸力 N = (EA/L) × [−c, −s, c, s] · d（kN），拉力為正。 */
    double axialForce(double[] displacements) {
        double c = (second.x() - first.x()) / length;
        double s = (second.y() - first.y()) / length;
        double k = member.axialRigidity() / length;
        return k * (-c * displacements[0] - s * displacements[1] + c * displacements[2] + s * displacements[3]);
    }
}
