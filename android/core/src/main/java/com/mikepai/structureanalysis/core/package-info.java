/**
 * 結構分析的計算核心：以直接剛度法分析 2D 桁架與直梁。
 *
 * <p>這個套件是純 Java，沒有任何執行期相依，也不依賴 Android，可以單獨測試。典型用法：
 *
 * <pre>{@code
 * StructureModel model = new StructureModel(StructureKind.TRUSS, nodes, members, supports, loads);
 * try {
 *     AnalysisResult result = Analysis.solve(model);
 * } catch (InvalidModelException e) {
 *     // e.issues() 列出模型哪裡有錯
 * } catch (UnstableStructureException e) {
 *     // e.node()、e.dof() 指出可能缺少拘束的位置
 * } catch (NumericalException e) {
 *     // 數值溢位
 * }
 * }</pre>
 *
 * <h2>單位（固定，不可設定）</h2>
 * <ul>
 *   <li>座標、長度、位移：m；轉角：rad</li>
 *   <li>力、反力、軸力、剪力：kN；彎矩：kN·m</li>
 *   <li>彈性模數 E：GPa；斷面積 A：cm²；慣性矩 I：cm⁴；應力：MPa</li>
 * </ul>
 *
 * <h2>座標與正負號</h2>
 * <ul>
 *   <li>x 向右為正、y 向上為正；力與位移同向為正；彎矩與轉角以逆時針為正。</li>
 *   <li>桁架軸力：拉力為正。</li>
 *   <li>反力：支承作用在結構上的力，沿座標軸正向為正。</li>
 *   <li>梁的內力：彎矩以下緣受拉為正；剪力以「斷面左側向上、右側向下」為正。</li>
 * </ul>
 *
 * <p>所有參照都使用 id（正整數、不必連續），不使用陣列索引。
 */
package com.mikepai.structureanalysis.core;
