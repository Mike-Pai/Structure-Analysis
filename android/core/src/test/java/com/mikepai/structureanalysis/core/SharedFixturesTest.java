package com.mikepai.structureanalysis.core;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.DynamicTest.dynamicTest;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.DynamicTest;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.TestFactory;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

/**
 * 三份實作（Python、Swift、Java）共用的測試基準 {@code fixtures/cases.json}（規格第 8 節）。
 *
 * <p>檔案位置由系統屬性 {@code structureanalysis.fixtures} 指定（Gradle 會設定成 repo 根目錄的
 * {@code fixtures/cases.json}）。找不到檔案時 {@link #sharedFixtures()} 會失敗，不會默默略過：
 * 少了這份基準，三份實作之間就沒有任何東西在把關。每個案例是一個獨立的測試，名稱就是案例的 id。
 * 其餘測試用內嵌的 JSON 確認讀取與比對的邏輯本身是對的。
 */
class SharedFixturesTest {

    private static final ObjectMapper MAPPER = new ObjectMapper();

    @TestFactory
    List<DynamicTest> sharedFixtures() {
        // 沒有系統屬性時（例如直接在 IDE 裡執行）退回以 core/ 為工作目錄的相對位置。
        Path path = Path.of(System.getProperty("structureanalysis.fixtures", "../../fixtures/cases.json"))
                .toAbsolutePath()
                .normalize();
        assertTrue(Files.isRegularFile(path), () -> "找不到共用測試基準：" + path);

        JsonNode root = MAPPER.readTree(path);
        assertEquals(1, root.required("version").intValue(), "不支援的測試基準版本");
        JsonNode cases = root.required("cases");
        assertTrue(cases.isArray() && !cases.isEmpty(), "cases 必須是非空的陣列");

        // id 就是測試的名稱；重複的話，失敗時會分不出是哪一個案例。
        Set<String> seen = new HashSet<>();
        List<DynamicTest> tests = new ArrayList<>();
        for (JsonNode fixture : cases) {
            String id = fixture.required("id").stringValue();
            assertFalse(id.isBlank(), "案例的 id 不可以是空的");
            assertTrue(seen.add(id), () -> "案例的 id 重複：" + id);
            tests.add(dynamicTest(id, () -> FixtureCase.check(fixture)));
        }
        return tests;
    }

    // ---- 讀取 ----

    @Test
    void parsesModelAndAppliesDefaults() {
        JsonNode json = MAPPER.readTree("""
                {
                  "kind": "beam",
                  "nodes":    [ { "id": 10, "x": 0, "y": 0 }, { "id": 20, "x": 2.5, "y": 0 } ],
                  "members":  [ { "id": 7, "start": 10, "end": 20 },
                                { "id": 8, "start": 20, "end": 10, "E": 70, "A": 25, "I": 4000 } ],
                  "supports": [ { "node": 10, "type": "fixed" }, { "node": 20, "type": "rollerX" } ],
                  "loads":    [ { "node": 20, "fy": -10 }, { "node": 20, "fx": 1, "m": 3 }, { "node": 10 } ]
                }
                """);
        StructureModel model = FixtureCase.parseModel(json);

        assertEquals(StructureKind.BEAM, model.kind());
        assertEquals(List.of(new Node(10, 0.0, 0.0), new Node(20, 2.5, 0.0)), model.nodes());
        assertEquals(
                List.of(new Member(7, 10, 20, 200.0, 10.0, 1000.0), new Member(8, 20, 10, 70.0, 25.0, 4000.0)),
                model.members());
        assertEquals(
                List.of(new Support(10, SupportType.FIXED), new Support(20, SupportType.ROLLER_X)),
                model.supports());
        assertEquals(
                List.of(new NodalLoad(20, 0.0, -10.0, 0.0), new NodalLoad(20, 1.0, 0.0, 3.0), new NodalLoad(10, 0.0, 0.0, 0.0)),
                model.loads());
    }

    @Test
    void missingArraysAreTreatedAsEmpty() {
        StructureModel model = FixtureCase.parseModel(MAPPER.readTree("{ \"kind\": \"truss\" }"));
        assertEquals(StructureKind.TRUSS, model.kind());
        assertTrue(model.nodes().isEmpty());
        assertTrue(model.members().isEmpty());
        assertTrue(model.supports().isEmpty());
        assertTrue(model.loads().isEmpty());
    }

    // ---- 比對：符合期望的案例要通過 ----

    @Test
    void acceptsCorrectOkCase() {
        FixtureCase.check(MAPPER.readTree("""
                {
                  "id": "truss-3-4-5",
                  "title": "3 m × 4 m 三角桁架，頂點受水平力",
                  "source": "analytic",
                  "model": {
                    "kind": "truss",
                    "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 4, "y": 0 }, { "id": 3, "x": 4, "y": 3 } ],
                    "members":  [ { "id": 1, "start": 1, "end": 2 }, { "id": 2, "start": 2, "end": 3 },
                                  { "id": 3, "start": 1, "end": 3, "E": 200, "A": 10, "I": 1000 } ],
                    "supports": [ { "node": 1, "type": "pin" }, { "node": 2, "type": "rollerX" } ],
                    "loads":    [ { "node": 3, "fx": 8 } ]
                  },
                  "expect": {
                    "status": "ok",
                    "displacements": [ { "node": 3, "ux": 0.00038, "uy": -0.00009 }, { "node": 1, "ux": 0, "uy": 0, "rz": 0 } ],
                    "reactions":     [ { "node": 1, "rx": -8, "ry": -6, "mz": 0 }, { "node": 2, "ry": 6 } ],
                    "members":       [ { "member": 3, "length": 5, "axial": 10, "stress": 10 }, { "member": 2, "axial": -6 } ]
                  }
                }
                """));
    }

    @Test
    void acceptsCorrectBeamCaseWithWarnings() {
        // 懸臂梁（節點 2 的重複載重相加為 −10 kN）加上一個沒有作用的 rollerY。
        FixtureCase.check(MAPPER.readTree("""
                {
                  "id": "beam-cantilever",
                  "model": {
                    "kind": "beam",
                    "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 2, "y": 0 } ],
                    "members":  [ { "id": 1, "start": 1, "end": 2 } ],
                    "supports": [ { "node": 1, "type": "fixed" }, { "node": 2, "type": "rollerY" } ],
                    "loads":    [ { "node": 2, "fy": -4 }, { "node": 2, "fy": -6 } ]
                  },
                  "expect": {
                    "status": "ok",
                    "displacements": [ { "node": 2, "uy": -0.013333333333333334, "rz": -0.01 } ],
                    "reactions":     [ { "node": 1, "ry": 10, "mz": 20 } ],
                    "members":       [ { "member": 1, "shearStart": 10, "momentStart": -20, "shearEnd": 10, "momentEnd": 0 } ],
                    "warnings":      [ "ineffectiveSupport" ]
                  }
                }
                """));
    }

    @Test
    void acceptsNoLoadsWarningAsObject() {
        FixtureCase.check(MAPPER.readTree("""
                {
                  "id": "truss-no-loads",
                  "model": {
                    "kind": "truss",
                    "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 2, "y": 0 } ],
                    "members":  [ { "id": 1, "start": 1, "end": 2 } ],
                    "supports": [ { "node": 1, "type": "pin" }, { "node": 2, "type": "rollerX" } ],
                    "loads":    []
                  },
                  "expect": { "status": "ok", "warnings": [ { "code": "noLoads" } ],
                              "members": [ { "member": 1, "axial": 0, "stress": 0 } ] }
                }
                """));
    }

    @Test
    void acceptsCorrectInvalidAndUnstableCases() {
        FixtureCase.check(MAPPER.readTree("""
                {
                  "id": "beam-node-off-axis",
                  "model": {
                    "kind": "beam",
                    "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 2, "y": 1 } ],
                    "members":  [ { "id": 1, "start": 1, "end": 2 } ],
                    "supports": [ { "node": 1, "type": "fixed" } ],
                    "loads":    [ { "node": 2, "fy": -1 } ]
                  },
                  "expect": { "status": "invalid", "errors": [ "beamNodeOffAxis" ] }
                }
                """));
        FixtureCase.check(MAPPER.readTree("""
                {
                  "id": "truss-mechanism",
                  "model": {
                    "kind": "truss",
                    "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 1, "y": 0 },
                                  { "id": 3, "x": 1, "y": 1 }, { "id": 4, "x": 0, "y": 1 } ],
                    "members":  [ { "id": 1, "start": 1, "end": 2 }, { "id": 2, "start": 2, "end": 3 },
                                  { "id": 3, "start": 3, "end": 4 }, { "id": 4, "start": 4, "end": 1 } ],
                    "supports": [ { "node": 1, "type": "pin" }, { "node": 2, "type": "rollerX" } ],
                    "loads":    [ { "node": 4, "fx": 1 } ]
                  },
                  "expect": { "status": "unstable" }
                }
                """));
    }

    // ---- 比對：不符合期望的案例一定要失敗（確認這套比對不是擺好看的） ----

    private static final String CANTILEVER_MODEL = """
            "model": {
              "kind": "beam",
              "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 2, "y": 0 } ],
              "members":  [ { "id": 1, "start": 1, "end": 2 } ],
              "supports": [ { "node": 1, "type": "fixed" } ],
              "loads":    [ { "node": 2, "fy": -10 } ]
            }
            """;

    private static void assertRejected(String expect) {
        JsonNode fixture = MAPPER.readTree("{ \"id\": \"x\", " + CANTILEVER_MODEL + ", \"expect\": " + expect + " }");
        assertThrows(AssertionError.class, () -> FixtureCase.check(fixture), expect);
    }

    private static void assertAccepted(String expect) {
        FixtureCase.check(MAPPER.readTree("{ \"id\": \"x\", " + CANTILEVER_MODEL + ", \"expect\": " + expect + " }"));
    }

    @Test
    void rejectsWrongExpectations() {
        assertAccepted("{ \"status\": \"ok\", \"reactions\": [ { \"node\": 1, \"ry\": 10, \"mz\": 20 } ] }");

        // 數值不對（差 0.1%，遠大於 1e-6 的相對容許誤差）
        assertRejected("{ \"status\": \"ok\", \"reactions\": [ { \"node\": 1, \"ry\": 10.01 } ] }");
        // 正負號不對
        assertRejected("{ \"status\": \"ok\", \"members\": [ { \"member\": 1, \"momentStart\": 20 } ] }");
        assertRejected("{ \"status\": \"ok\", \"displacements\": [ { \"node\": 2, \"uy\": 0.013333333333333334 } ] }");
        // 期望中的節點、桿件或欄位不存在
        assertRejected("{ \"status\": \"ok\", \"reactions\": [ { \"node\": 2, \"ry\": 0 } ] }");
        assertRejected("{ \"status\": \"ok\", \"members\": [ { \"member\": 9, \"axial\": 0 } ] }");
        assertRejected("{ \"status\": \"ok\", \"members\": [ { \"member\": 1, \"moment\": -20 } ] }");
        // 期望的警告沒有出現、或代碼拼錯
        assertRejected("{ \"status\": \"ok\", \"warnings\": [ \"noLoads\" ] }");
        assertRejected("{ \"status\": \"ok\", \"warnings\": [ \"noLoad\" ] }");
        // 狀態不對
        assertRejected("{ \"status\": \"invalid\", \"errors\": [ \"noSupports\" ] }");
        assertRejected("{ \"status\": \"unstable\" }");
        assertRejected("{ \"status\": \"maybe\" }");
    }

    @Test
    void rejectsMissingErrorCodeButAllowsExtraOnes() {
        String model = """
                "model": {
                  "kind": "truss",
                  "nodes":    [ { "id": 1, "x": 0, "y": 0 }, { "id": 2, "x": 2, "y": 0 } ],
                  "members":  [ { "id": 1, "start": 1, "end": 2 } ],
                  "supports": [],
                  "loads":    [ { "node": 2, "fx": 1 } ]
                }
                """;
        // 實際會得到 noSupports 與 insufficientRestraints；只列其中一個（可以多）要通過。
        FixtureCase.check(MAPPER.readTree(
                "{ \"id\": \"x\", " + model + ", \"expect\": { \"status\": \"invalid\", \"errors\": [ \"noSupports\" ] } }"));
        // 列了實際沒有出現的代碼（不可以少）要失敗。
        JsonNode missing = MAPPER.readTree(
                "{ \"id\": \"x\", " + model + ", \"expect\": { \"status\": \"invalid\", \"errors\": [ \"noSupports\", \"missingNode\" ] } }");
        assertThrows(AssertionError.class, () -> FixtureCase.check(missing));
        // 模型有錯卻期望 ok 也要失敗。
        JsonNode wrongStatus = MAPPER.readTree("{ \"id\": \"x\", " + model + ", \"expect\": { \"status\": \"ok\" } }");
        assertThrows(AssertionError.class, () -> FixtureCase.check(wrongStatus));
    }

    @Test
    void fixtureToleranceMatchesSpec() {
        // |實際 − 期望| ≤ 1e-9 + 1e-6 × |期望|
        FixtureCase.assertWithinFixtureTolerance(1000.0, 1000.0009, "相對誤差內");
        assertThrows(AssertionError.class, () -> FixtureCase.assertWithinFixtureTolerance(1000.0, 1000.0011, "超出"));
        FixtureCase.assertWithinFixtureTolerance(0.0, 9e-10, "絕對誤差內");
        assertThrows(AssertionError.class, () -> FixtureCase.assertWithinFixtureTolerance(0.0, 1.1e-9, "超出"));
        assertThrows(AssertionError.class, () -> FixtureCase.assertWithinFixtureTolerance(1.0, Double.NaN, "NaN"));
    }
}
