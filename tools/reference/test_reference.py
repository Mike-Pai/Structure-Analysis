#!/usr/bin/env python3
"""參考解與共用測試基準的自我檢查（只用標準函式庫的 unittest）。

執行方式（在任何目錄都可以）::

    python3 -B tools/reference/test_reference.py

檢查內容：
- fixtures/cases.json 與 generate_fixtures.py 重新產生的結果逐位元組相同
  （重新產生的過程會再跑一次所有封閉解與獨立檢核）；
- 每個案例用參考解重新求解後符合自己的 expect（比對規則照規格第 8 節）；
- 每個 ok 案例的整體平衡；
- 參考解在基準檔無法表達的情況（非有限數、資料形狀錯誤）下的行為，以及命令列介面。
"""

from __future__ import annotations

import json
import math
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

# 不在 tools/reference/ 底下留下 __pycache__。
sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import generate_fixtures  # noqa: E402
import structure_ref  # noqa: E402

CASES_PATH = generate_fixtures.OUTPUT_PATH
SCRIPT_PATH = HERE / "structure_ref.py"

# 規格第 8 節的數值比對：|實際 − 期望| ≤ 1e-9 + 1e-6 × |期望|。
ABSOLUTE_TOLERANCE = 1e-9
RELATIVE_TOLERANCE = 1e-6
# 規格第 8 節的整體平衡：殘差 ≤ 1e-6 × max(1, 最大外力絕對值)。
EQUILIBRIUM_TOLERANCE = 1e-6

ERROR_CODES_IN_FIXTURES = {
    "noNodes",
    "noMembers",
    "duplicateNodeID",
    "duplicateMemberID",
    "missingNode",
    "zeroLengthMember",
    "duplicateMember",
    "coincidentNodes",
    "nonPositiveProperty",
    "duplicateSupport",
    "noSupports",
    "beamNodeOffAxis",
    "overlappingMembers",
    "insufficientRestraints",
}
WARNING_CODES = {"unconnectedNode", "noLoads", "ineffectiveSupport"}

RESULT_GROUPS = (("displacements", "node"), ("reactions", "node"), ("members", "member"))


def load_document() -> dict:
    with open(CASES_PATH, encoding="utf-8") as handle:
        return json.load(handle)


def mismatches(expect: dict, result: dict) -> list[str]:
    """依規格第 8 節比對一個案例，回傳不符之處的說明（空清單表示通過）。"""
    problems = []
    if result["status"] != expect["status"]:
        return [f"status 為 {result['status']}，預期 {expect['status']}"]

    if expect["status"] == "invalid":
        missing = [code for code in expect["errors"] if code not in result["errors"]]
        if missing:
            problems.append(f"缺少錯誤代碼 {missing}（實際為 {result['errors']}）")
        return problems
    if expect["status"] != "ok":
        return problems

    for group, key in RESULT_GROUPS:
        actual_by_id = {entry[key]: entry for entry in result[group]}
        for entry in expect.get(group, []):
            identifier = entry[key]
            if identifier not in actual_by_id:
                problems.append(f"{group} 缺少 {key} {identifier}")
                continue
            for field, expected in entry.items():
                if field == key:
                    continue
                actual = actual_by_id[identifier][field]
                tolerance = ABSOLUTE_TOLERANCE + RELATIVE_TOLERANCE * abs(expected)
                if not abs(actual - expected) <= tolerance:
                    problems.append(
                        f"{group}[{identifier}].{field} = {actual!r}，預期 {expected!r}"
                    )

    actual_warnings = {warning["code"] for warning in result["warnings"]}
    for code in expect.get("warnings", []):
        if code not in actual_warnings:
            problems.append(f"缺少警告 {code}")
    return problems


def equilibrium_residuals(model: dict, result: dict) -> tuple[float, float, float, float]:
    """回傳 (ΣFx, ΣFy, 對原點的 ΣM, 最大外力絕對值)，外力只算實際進入計算的部分。

    未連接節點上的載重不算；桁架不算載重的 m，梁不算載重的 fx。
    """
    kind = model["kind"]
    coordinates = {item["id"]: (item["x"], item["y"]) for item in model["nodes"]}
    connected = {end for item in model["members"] for end in (item["start"], item["end"])}
    sum_fx = sum_fy = sum_m = largest = 0.0
    for item in model["loads"]:
        if item["node"] not in connected:
            continue
        x, y = coordinates[item["node"]]
        fx = item.get("fx", 0) if kind == "truss" else 0
        fy = item.get("fy", 0)
        m = item.get("m", 0) if kind == "beam" else 0
        sum_fx += fx
        sum_fy += fy
        sum_m += x * fy - y * fx + m
        largest = max(largest, abs(fx), abs(fy), abs(m))
    for entry in result["reactions"]:
        x, y = coordinates[entry["node"]]
        sum_fx += entry["rx"]
        sum_fy += entry["ry"]
        sum_m += x * entry["ry"] - y * entry["rx"] + entry["mz"]
    return sum_fx, sum_fy, sum_m, largest


def valid_truss() -> dict:
    """一個可求解的三角桁架，給不走基準檔的測試使用。"""
    return {
        "kind": "truss",
        "nodes": [
            {"id": 1, "x": 0, "y": 0},
            {"id": 2, "x": 6, "y": 0},
            {"id": 3, "x": 3, "y": 4},
        ],
        "members": [
            {"id": 1, "start": 1, "end": 2},
            {"id": 2, "start": 1, "end": 3},
            {"id": 3, "start": 2, "end": 3},
        ],
        "supports": [{"node": 1, "type": "pin"}, {"node": 2, "type": "rollerX"}],
        "loads": [{"node": 3, "fx": 6, "fy": -12}],
    }


class FixtureFileTests(unittest.TestCase):
    """cases.json 本身：可重現、形狀正確、涵蓋規格列出的代碼。"""

    @classmethod
    def setUpClass(cls):
        cls.document = load_document()
        cls.cases = cls.document["cases"]

    def test_file_matches_generator(self):
        regenerated = generate_fixtures.render().encode("utf-8")
        self.assertEqual(
            CASES_PATH.read_bytes(),
            regenerated,
            "fixtures/cases.json 與重新產生的結果不同；請執行 generate_fixtures.py",
        )

    def test_generation_is_deterministic(self):
        self.assertEqual(generate_fixtures.render(), generate_fixtures.render())

    def test_document_shape(self):
        self.assertEqual(list(self.document), ["version", "units", "cases"])
        self.assertEqual(self.document["version"], 1)
        self.assertEqual(self.document["units"], generate_fixtures.UNITS)
        self.assertGreaterEqual(len(self.cases), 45)
        identifiers = [case["id"] for case in self.cases]
        self.assertEqual(len(identifiers), len(set(identifiers)), "案例 id 重複")
        for case in self.cases:
            with self.subTest(case=case["id"]):
                self.assertEqual(list(case), ["id", "title", "source", "model", "expect"])
                self.assertRegex(case["id"], r"^[a-z0-9]+(-[a-z0-9]+)*$")
                self.assertTrue(case["title"].strip())
                self.assertIn(case["source"], ("analytic", "reference"))
                self.assertEqual(
                    list(case["model"]), ["kind", "nodes", "members", "supports", "loads"]
                )
                self.assertIn(case["model"]["kind"], ("truss", "beam"))
                self.assertIn(case["expect"]["status"], ("ok", "invalid", "unstable"))

    def test_ok_cases_list_complete_results(self):
        for case in self.cases:
            if case["expect"]["status"] != "ok":
                continue
            with self.subTest(case=case["id"]):
                model, expect = case["model"], case["expect"]
                connected = {
                    end for item in model["members"] for end in (item["start"], item["end"])
                }
                supported = {item["node"] for item in model["supports"]} & connected
                self.assertEqual({entry["node"] for entry in expect["displacements"]}, connected)
                self.assertEqual({entry["node"] for entry in expect["reactions"]}, supported)
                self.assertEqual(
                    [entry["member"] for entry in expect["members"]],
                    [item["id"] for item in model["members"]],
                )
                for entry in expect["displacements"]:
                    self.assertEqual(list(entry), ["node", "ux", "uy", "rz"])
                for entry in expect["reactions"]:
                    self.assertEqual(list(entry), ["node", "rx", "ry", "mz"])
                for entry in expect["members"]:
                    self.assertEqual(
                        list(entry),
                        ["member", *generate_fixtures.MEMBER_FIELDS],
                    )

    def test_text_has_no_negative_zero_or_non_finite_numbers(self):
        text = CASES_PATH.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"-0(\.0+)?(e[+-]?\d+)?\s*[,\n}\]]", text), "出現 -0")
        self.assertNotIn("NaN", text)
        self.assertNotIn("Infinity", text)

    def test_required_coverage(self):
        statuses = {(case["model"]["kind"], case["expect"]["status"]) for case in self.cases}
        for kind in ("truss", "beam"):
            for status in ("ok", "invalid", "unstable"):
                self.assertIn((kind, status), statuses)
        error_codes = {
            code for case in self.cases for code in case["expect"].get("errors", [])
        }
        self.assertEqual(error_codes, ERROR_CODES_IN_FIXTURES)
        warning_codes = {
            code for case in self.cases for code in case["expect"].get("warnings", [])
        }
        self.assertEqual(warning_codes, WARNING_CODES)
        sources = {case["source"] for case in self.cases}
        self.assertEqual(sources, {"analytic", "reference"})


class CaseTests(unittest.TestCase):
    """每個案例用參考解重新求解。"""

    @classmethod
    def setUpClass(cls):
        cls.cases = load_document()["cases"]

    def test_cases_match_expectations(self):
        for case in self.cases:
            with self.subTest(case=case["id"]):
                result = structure_ref.solve(case["model"])
                self.assertEqual(mismatches(case["expect"], result), [])

    def test_global_equilibrium(self):
        for case in self.cases:
            if case["expect"]["status"] != "ok":
                continue
            with self.subTest(case=case["id"]):
                result = structure_ref.solve(case["model"])
                sum_fx, sum_fy, sum_m, largest = equilibrium_residuals(case["model"], result)
                limit = EQUILIBRIUM_TOLERANCE * max(1.0, largest)
                self.assertLessEqual(abs(sum_fx), limit)
                self.assertLessEqual(abs(sum_fy), limit)
                self.assertLessEqual(abs(sum_m), limit)

    def test_expected_values_are_in_equilibrium(self):
        # 同樣的檢查改用檔案裡的期望值做一次，確認基準本身（不只是參考解）是平衡的。
        for case in self.cases:
            if case["expect"]["status"] != "ok":
                continue
            with self.subTest(case=case["id"]):
                sum_fx, sum_fy, sum_m, largest = equilibrium_residuals(
                    case["model"], case["expect"]
                )
                limit = EQUILIBRIUM_TOLERANCE * max(1.0, largest)
                self.assertLessEqual(abs(sum_fx), limit)
                self.assertLessEqual(abs(sum_fy), limit)
                self.assertLessEqual(abs(sum_m), limit)

    def test_results_are_finite_and_have_no_negative_zero(self):
        for case in self.cases:
            result = structure_ref.solve(case["model"])
            if result["status"] != "ok":
                continue
            with self.subTest(case=case["id"]):
                for group, key in RESULT_GROUPS:
                    for entry in result[group]:
                        for field, value in entry.items():
                            if field == key:
                                continue
                            self.assertIsInstance(value, float)
                            self.assertTrue(math.isfinite(value))
                            self.assertFalse(
                                value == 0.0 and math.copysign(1.0, value) < 0,
                                f"{group}.{field} 是 -0.0",
                            )
                            self.assertTrue(value == 0.0 or abs(value) >= 1e-12)

    def test_result_order_follows_model_arrays(self):
        for case in self.cases:
            result = structure_ref.solve(case["model"])
            if result["status"] != "ok":
                continue
            with self.subTest(case=case["id"]):
                model = case["model"]
                connected = {
                    end for item in model["members"] for end in (item["start"], item["end"])
                }
                supported = {item["node"] for item in model["supports"]}
                node_order = [item["id"] for item in model["nodes"] if item["id"] in connected]
                self.assertEqual([entry["node"] for entry in result["displacements"]], node_order)
                self.assertEqual(
                    [entry["node"] for entry in result["reactions"]],
                    [node_id for node_id in node_order if node_id in supported],
                )
                self.assertEqual(
                    [entry["member"] for entry in result["members"]],
                    [item["id"] for item in model["members"]],
                )


class SolverTests(unittest.TestCase):
    """基準檔無法表達或沒有涵蓋的行為。"""

    def test_linear_solver_swaps_rows_when_the_leading_entry_is_zero(self):
        solution = structure_ref._solve_linear([[0.0, 1.0], [1.0, 0.0]], [2.0, 3.0])
        self.assertEqual(solution, [3.0, 2.0])

    def test_linear_solver_picks_the_largest_pivot(self):
        # 不選主元時第一個主元是 1e-20，消去後第二列的資訊會被完全洗掉。
        solution = structure_ref._solve_linear([[1e-20, 1.0], [1.0, 1.0]], [1.0, 2.0])
        self.assertAlmostEqual(solution[0], 1.0, places=12)
        self.assertAlmostEqual(solution[1], 1.0, places=12)

    def test_linear_solver_reports_the_singular_column(self):
        with self.assertRaises(structure_ref._SingularMatrix) as caught:
            structure_ref._solve_linear([[1.0, 2.0], [2.0, 4.0]], [1.0, 2.0])
        self.assertEqual(caught.exception.column, 1)

    def test_linear_solver_accepts_badly_scaled_columns(self):
        solution = structure_ref._solve_linear([[1e9, 0.0], [0.0, 1e-9]], [1e9, 1e-9])
        self.assertAlmostEqual(solution[0], 1.0, places=12)
        self.assertAlmostEqual(solution[1], 1.0, places=12)

    def test_very_short_beam_segment_is_solved(self):
        # 懸臂梁自由端位移 PL³/3EI、固定端彎矩 PL；和第一段多短無關。
        for first in (0.05, 0.005, 0.001, 0.0001):
            result = structure_ref.solve(
                {
                    "kind": "beam",
                    "nodes": [{"id": 1, "x": 0, "y": 0}, {"id": 2, "x": first, "y": 0}, {"id": 3, "x": 10, "y": 0}],
                    "members": [{"id": 1, "start": 1, "end": 2}, {"id": 2, "start": 2, "end": 3}],
                    "supports": [{"node": 1, "type": "fixed"}],
                    "loads": [{"node": 3, "fy": -1}],
                }
            )
            self.assertEqual(result["status"], "ok")
            self.assertAlmostEqual(result["displacements"][2]["uy"], -1000 / (3 * 2000), places=6)
            self.assertAlmostEqual(result["reactions"][0]["mz"], 10, places=5)

    def test_2019_prototype_case(self):
        # legacy/app/truss.java 寫死的題目（EA = 1，一次靜不定），是舊程式中少數答案正確的案例。
        ends = [(1, 2), (1, 3), (1, 4), (4, 3), (4, 2), (2, 3)]
        result = structure_ref.solve(
            {
                "kind": "truss",
                "nodes": [{"id": i + 1, "x": x, "y": y} for i, (x, y) in enumerate([(0, 0), (2, 0), (2, 2), (0, 2)])],
                "members": [
                    {"id": i + 1, "start": a, "end": b, "E": 0.1, "A": 0.1} for i, (a, b) in enumerate(ends)
                ],
                "supports": [{"node": 2, "type": "rollerY"}, {"node": 3, "type": "pin"}],
                "loads": [{"node": 4, "fx": 2, "fy": -4}],
            }
        )
        self.assertEqual(result["status"], "ok")
        for value, expected in zip(result["members"], [-1.7929, 2.5355, -1.7929, 0.2071, -3.1213, 2.2071]):
            self.assertAlmostEqual(value["axial"], expected, places=4)

    def test_linear_solver_accepts_an_empty_system(self):
        self.assertEqual(structure_ref._solve_linear([], []), [])

    def test_unstable_result_names_the_node_and_dof(self):
        model = valid_truss()
        model["nodes"] = [
            {"id": 1, "x": 0, "y": 0},
            {"id": 2, "x": 2, "y": 0},
            {"id": 3, "x": 4, "y": 0},
        ]
        model["members"] = [{"id": 1, "start": 1, "end": 2}, {"id": 2, "start": 2, "end": 3}]
        model["supports"] = [{"node": 1, "type": "pin"}, {"node": 3, "type": "pin"}]
        model["loads"] = [{"node": 2, "fy": -10}]
        result = structure_ref.solve(model)
        self.assertEqual(result["status"], "unstable")
        self.assertEqual((result["node"], result["dof"]), (2, "uy"))

    def test_non_finite_coordinate_and_load(self):
        model = valid_truss()
        model["nodes"][2]["y"] = math.inf
        self.assertIn("nonFiniteValue", structure_ref.solve(model)["errors"])
        model = valid_truss()
        model["loads"][0]["fy"] = math.nan
        self.assertIn("nonFiniteValue", structure_ref.solve(model)["errors"])

    def test_non_finite_property(self):
        for key in ("E", "A", "I"):
            with self.subTest(key=key):
                model = valid_truss()
                model["members"][0][key] = math.nan
                self.assertIn("nonPositiveProperty", structure_ref.solve(model)["errors"])

    def test_validate_lists_related_identifiers(self):
        model = valid_truss()
        model["members"].append({"id": 4, "start": 2, "end": 1, "A": 0})
        model["nodes"].append({"id": 9, "x": 20, "y": 0})
        issues = structure_ref.validate(model)
        by_code = {issue["code"]: issue for issue in issues}
        self.assertEqual(by_code["duplicateMember"]["members"], [1, 4])
        self.assertEqual(by_code["nonPositiveProperty"]["members"], [4])
        self.assertEqual(by_code["unconnectedNode"]["severity"], "warning")
        self.assertEqual(by_code["unconnectedNode"]["nodes"], [9])
        severities = [issue["severity"] for issue in issues]
        self.assertEqual(severities, sorted(severities), "error 應排在 warning 前面")

    def test_invalid_result_lists_each_code_once(self):
        model = valid_truss()
        model["members"][0]["A"] = 0
        model["members"][1]["A"] = -1
        result = structure_ref.solve(model)
        self.assertEqual(result["status"], "invalid")
        self.assertEqual(result["errors"], ["nonPositiveProperty"])
        self.assertEqual(len(result["issues"]), 2)

    def test_solving_does_not_modify_the_model(self):
        model = valid_truss()
        snapshot = json.dumps(model, sort_keys=True)
        structure_ref.solve(model)
        self.assertEqual(json.dumps(model, sort_keys=True), snapshot)

    def test_malformed_models_raise(self):
        broken = []
        model = valid_truss()
        model["kind"] = "frame"
        broken.append(model)
        model = valid_truss()
        del model["nodes"][0]["x"]
        broken.append(model)
        model = valid_truss()
        model["supports"][0]["type"] = "hinge"
        broken.append(model)
        model = valid_truss()
        model["members"][0]["E"] = "200"
        broken.append(model)
        model = valid_truss()
        model["nodes"][0]["id"] = 1.5
        broken.append(model)
        broken.append([1, 2, 3])
        for index, candidate in enumerate(broken):
            with self.subTest(index=index):
                with self.assertRaises(structure_ref.ModelFormatError):
                    structure_ref.solve(candidate)


class CommandLineTests(unittest.TestCase):
    """python structure_ref.py < model.json"""

    def run_script(self, *arguments, text=None):
        return subprocess.run(
            [sys.executable, "-B", str(SCRIPT_PATH), *arguments],
            input=text,
            capture_output=True,
            text=True,
            encoding="utf-8",
            check=False,
        )

    def test_reads_model_from_stdin(self):
        for model in (valid_truss(), {**valid_truss(), "supports": []}):
            completed = self.run_script(text=json.dumps(model))
            self.assertEqual(completed.returncode, 0, completed.stderr)
            self.assertEqual(completed.stderr, "")
            self.assertEqual(json.loads(completed.stdout), structure_ref.solve(model))

    def test_reads_model_from_file_argument(self):
        model = valid_truss()
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "model.json"
            path.write_text(json.dumps(model), encoding="utf-8")
            completed = self.run_script(str(path))
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertEqual(json.loads(completed.stdout), structure_ref.solve(model))

    def test_rejects_missing_file_and_extra_arguments(self):
        with tempfile.TemporaryDirectory() as directory:
            missing = str(Path(directory) / "missing.json")
            for arguments in ((missing,), (missing, missing)):
                completed = self.run_script(*arguments)
                self.assertEqual(completed.returncode, 2)
                self.assertEqual(completed.stdout, "")
                self.assertNotEqual(completed.stderr, "")

    def test_rejects_unreadable_input(self):
        for text in ("not json", json.dumps({"kind": "frame"})):
            completed = self.run_script(text=text)
            self.assertEqual(completed.returncode, 2)
            self.assertEqual(completed.stdout, "")
            self.assertNotEqual(completed.stderr, "")


if __name__ == "__main__":
    unittest.main()
