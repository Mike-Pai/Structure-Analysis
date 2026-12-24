package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.fail;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.function.ToDoubleFunction;
import tools.jackson.databind.JsonNode;

/**
 * 規格第 8 節的共用測試基準：把 JSON 的一個案例讀成模型、求解，並依 {@code expect} 比對。
 *
 * <p>JSON 的讀取只存在於測試中；計算核心本身沒有任何相依，不負責 JSON。
 */
final class FixtureCase {

    private static final Map<String, ToDoubleFunction<NodeDisplacement>> DISPLACEMENT_FIELDS = Map.of(
            "ux", NodeDisplacement::ux,
            "uy", NodeDisplacement::uy,
            "rz", NodeDisplacement::rz);

    private static final Map<String, ToDoubleFunction<Reaction>> REACTION_FIELDS = Map.of(
            "rx", Reaction::rx,
            "ry", Reaction::ry,
            "mz", Reaction::mz);

    private static final Map<String, ToDoubleFunction<MemberResult>> MEMBER_FIELDS = Map.of(
            "length", MemberResult::length,
            "axial", MemberResult::axial,
            "stress", MemberResult::stress,
            "shearStart", MemberResult::shearStart,
            "momentStart", MemberResult::momentStart,
            "shearEnd", MemberResult::shearEnd,
            "momentEnd", MemberResult::momentEnd);

    private FixtureCase() {
    }

    // ---- 讀取模型（規格第 4 節的形狀） ----

    /** 把 JSON 讀成模型。E、A、I、fx、fy、m 缺少時用預設值；缺少的陣列視為空陣列。 */
    static StructureModel parseModel(JsonNode json) {
        assertNotNull(json, "案例缺少 model");
        StructureKind kind = StructureKind.fromJsonName(json.required("kind").stringValue());

        List<Node> nodes = new ArrayList<>();
        for (JsonNode node : array(json, "nodes")) {
            nodes.add(new Node(
                    node.required("id").intValue(),
                    node.required("x").doubleValue(),
                    node.required("y").doubleValue()));
        }
        List<Member> members = new ArrayList<>();
        for (JsonNode member : array(json, "members")) {
            members.add(new Member(
                    member.required("id").intValue(),
                    member.required("start").intValue(),
                    member.required("end").intValue(),
                    number(member, "E", Member.DEFAULT_ELASTIC_MODULUS),
                    number(member, "A", Member.DEFAULT_AREA),
                    number(member, "I", Member.DEFAULT_INERTIA)));
        }
        List<Support> supports = new ArrayList<>();
        for (JsonNode support : array(json, "supports")) {
            supports.add(new Support(
                    support.required("node").intValue(),
                    SupportType.fromJsonName(support.required("type").stringValue())));
        }
        List<NodalLoad> loads = new ArrayList<>();
        for (JsonNode load : array(json, "loads")) {
            // 同一節點的多筆載重原樣保留，由核心在計算時相加。
            loads.add(new NodalLoad(
                    load.required("node").intValue(),
                    number(load, "fx", 0.0),
                    number(load, "fy", 0.0),
                    number(load, "m", 0.0)));
        }
        return new StructureModel(kind, nodes, members, supports, loads);
    }

    private static Iterable<JsonNode> array(JsonNode parent, String name) {
        JsonNode value = parent.get(name);
        if (value == null) {
            return List.of();
        }
        assertTrue(value.isArray(), () -> name + " 必須是陣列");
        return value;
    }

    private static double number(JsonNode parent, String name, double defaultValue) {
        JsonNode value = parent.get(name);
        return value == null ? defaultValue : value.doubleValue();
    }

    // ---- 依 expect 比對 ----

    /** 執行一個案例；不符合期望時丟出 {@link AssertionError}。 */
    static void check(JsonNode fixture) {
        StructureModel model = parseModel(fixture.get("model"));
        JsonNode expect = fixture.required("expect");
        String status = expect.required("status").stringValue();
        switch (status) {
            case "ok" -> checkOk(model, expect);
            case "invalid" -> checkInvalid(model, expect);
            case "unstable" -> assertThrows(UnstableStructureException.class, () -> Analysis.solve(model));
            default -> fail("未知的 expect.status：" + status);
        }
    }

    private static void checkOk(StructureModel model, JsonNode expect) {
        AnalysisResult result;
        try {
            result = Analysis.solve(model);
        } catch (AnalysisException e) {
            fail("期望 ok，卻得到 " + e, e);
            return;
        }

        compare(expect, "displacements", "node", DISPLACEMENT_FIELDS,
                id -> find(result.displacements(), NodeDisplacement::node, id));
        compare(expect, "reactions", "node", REACTION_FIELDS,
                id -> find(result.reactions(), Reaction::node, id));
        compare(expect, "members", "member", MEMBER_FIELDS,
                id -> find(result.members(), MemberResult::member, id));

        Set<IssueCode> actualWarnings = Checks.codes(result.warnings());
        for (JsonNode warning : array(expect, "warnings")) {
            // 規格的例子是字串陣列；也接受第 7 節那種 { "code": ... } 的物件。
            String code = warning.isObject() ? warning.required("code").stringValue() : warning.stringValue();
            IssueCode expected = IssueCode.fromCode(code).orElseThrow(() -> new AssertionError("未知的代碼：" + code));
            assertTrue(actualWarnings.contains(expected), () -> "缺少警告 " + code + "，實際：" + actualWarnings);
        }

        // 每一個 ok 的案例都要另外檢查整體平衡，以及結果中沒有 −0.0 或非有限數。
        Checks.assertInEquilibrium(model, result);
        Checks.assertClean(result);
    }

    private static void checkInvalid(StructureModel model, JsonNode expect) {
        InvalidModelException e = assertThrows(InvalidModelException.class, () -> Analysis.solve(model));
        Set<IssueCode> actualErrors = Checks.codes(e.errors());
        // errors 列出必須出現的代碼：可以多，不可以少。
        for (JsonNode error : array(expect, "errors")) {
            String code = error.stringValue();
            IssueCode expected = IssueCode.fromCode(code).orElseThrow(() -> new AssertionError("未知的代碼：" + code));
            assertTrue(actualErrors.contains(expected), () -> "缺少錯誤 " + code + "，實際：" + actualErrors);
        }
    }

    /** 比對 expect 中某一個陣列：每一筆用 id 找到實際結果，列出的每個數值欄位都要比對。 */
    private static <T> void compare(
            JsonNode expect,
            String arrayName,
            String idField,
            Map<String, ToDoubleFunction<T>> fields,
            Function<Integer, T> lookup) {
        for (JsonNode expected : array(expect, arrayName)) {
            int id = expected.required(idField).intValue();
            T actual = lookup.apply(id);
            assertNotNull(actual, () -> arrayName + " 中沒有 " + idField + " " + id);
            for (Map.Entry<String, JsonNode> property : expected.properties()) {
                String name = property.getKey();
                if (name.equals(idField)) {
                    continue;
                }
                ToDoubleFunction<T> getter = fields.get(name);
                assertNotNull(getter, () -> arrayName + " 有不認得的欄位：" + name);
                assertWithinFixtureTolerance(
                        property.getValue().doubleValue(),
                        getter.applyAsDouble(actual),
                        arrayName + " " + idField + " " + id + " 的 " + name);
            }
        }
    }

    private static <T> T find(List<T> items, Function<T, Integer> id, int wanted) {
        for (T item : items) {
            if (id.apply(item) == wanted) {
                return item;
            }
        }
        return null;
    }

    /** 規格第 8 節的數值比對：|實際 − 期望| ≤ 1e-9 + 1e-6 × |期望|。 */
    static void assertWithinFixtureTolerance(double expected, double actual, String what) {
        double tolerance = 1e-9 + 1e-6 * Math.abs(expected);
        assertTrue(
                Math.abs(actual - expected) <= tolerance,
                () -> what + "：期望 " + expected + "，實際 " + actual);
    }
}
