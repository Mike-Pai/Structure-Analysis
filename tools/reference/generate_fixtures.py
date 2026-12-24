#!/usr/bin/env python3
"""產生共用測試基準 fixtures/cases.json（規格第 8 節的形狀）。

用法::

    python3 generate_fixtures.py            # 重新產生 fixtures/cases.json
    python3 generate_fixtures.py --check    # 只比對，不寫檔；與現有檔案不同時結束代碼為 1

期望值的來源分兩種，寫在每個案例的 ``source``：

- ``analytic``：期望值來自這個檔案裡另外寫的封閉解或手算（一律用分數做精確運算）：
  靜定桁架用節點法手算軸力與反力，位移由桿件伸長量 N·L/EA 反推；梁用教科書的撓度公式、
  三彎矩方程式。寫入前會確認 (1) 這組數字「精確地」滿足平衡與變形諧和條件，
  (2) 參考解 structure_ref.py 與它的相對誤差在 1e-9 以內。
- ``reference``：靜不定或較複雜的案例，期望值取自參考解，但寫入前同樣要通過下面的獨立檢核。

獨立檢核（check_equations）只用寫進檔案的結果與模型本身，不經過剛度矩陣與線性求解：
整體平衡（ΣFx、ΣFy、ΣM）、每個節點的節點平衡、每支桿件的平衡、變形諧和
（桁架：伸長量 = N·L/EA；梁：彎矩面積法的兩條定理）以及支承邊界條件。
穩定的線彈性結構只有唯一解，全部滿足就代表這組數字是正確解。
"""

from __future__ import annotations

import json
import math
import re
import sys
from fractions import Fraction
from pathlib import Path

# 不在 tools/reference/ 底下留下 __pycache__。
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))

import structure_ref  # noqa: E402

OUTPUT_PATH = Path(__file__).resolve().parents[2] / "fixtures" / "cases.json"

VERSION = 1
UNITS = "m, kN, kN·m, GPa, cm², cm⁴; displacements in m, rotations in rad"

# 期望值寫入時保留的有效位數；比對容許值是 1e-9 + 1e-6×|期望|，12 位綽綽有餘，
# 也讓檔案內容不受浮點運算最後一兩個位元的影響。
SIGNIFICANT_DIGITS = 12
# 參考解與封閉解之間允許的相對誤差。
ANALYTIC_TOLERANCE = 1e-9
# 以四捨五入後的數字做獨立檢核時允許的相對殘差。
CHECK_TOLERANCE = 1e-9
# 規格第 6 節：絕對值小於此值的數輸出為 0.0。
ZERO_TOLERANCE = 1e-12
# 非零期望值的絕對值下限；再小的話 1e-9 的絕對容許值會讓比對失去鑑別力。
MINIMUM_MAGNITUDE = 1e-6
MINIMUM_CASE_COUNT = 45

# 規格第 2 節的預設斷面性質（這裡刻意重寫一次，不引用參考解的常數）。
DEFAULT_PROPERTIES = {"E": 200, "A": 10, "I": 1000}

# 規格第 4 節：各 kind 下每種支承拘束的自由度（同樣獨立重寫）。
RESTRAINTS = {
    "truss": {
        "pin": ("ux", "uy"),
        "rollerX": ("uy",),
        "rollerY": ("ux",),
        "fixed": ("ux", "uy"),
    },
    "beam": {
        "pin": ("uy",),
        "rollerX": ("uy",),
        "rollerY": (),
        "fixed": ("uy", "rz"),
    },
}
USED_DOFS = {"truss": ("ux", "uy"), "beam": ("uy", "rz")}
REACTION_FIELD = {"ux": "rx", "uy": "ry", "rz": "mz"}

DISPLACEMENT_FIELDS = ("ux", "uy", "rz")
REACTION_FIELDS = ("rx", "ry", "mz")
MEMBER_FIELDS = (
    "length",
    "axial",
    "stress",
    "shearStart",
    "momentStart",
    "shearEnd",
    "momentEnd",
)

# 比對參考解與封閉解時，期望值為 0 的欄位改用同類物理量的最大值當尺度。
FIELD_CATEGORY = {
    "ux": "displacement",
    "uy": "displacement",
    "rz": "rotation",
    "rx": "force",
    "ry": "force",
    "mz": "moment",
    "length": "length",
    "axial": "force",
    "stress": "stress",
    "shearStart": "force",
    "shearEnd": "force",
    "momentStart": "moment",
    "momentEnd": "moment",
}

CASE_ID_PATTERN = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")


class FixtureError(Exception):
    """案例的期望值沒有通過檢核；發生時不會寫出任何檔案。"""


def require(condition: bool, message: str) -> None:
    if not condition:
        raise FixtureError(message)


# ---------------------------------------------------------------------------
# 建立模型的小工具（鍵的順序固定）
# ---------------------------------------------------------------------------


def node(node_id, x, y=0):
    return {"id": node_id, "x": x, "y": y}


def member(member_id, start, end, E=200, A=10, I=1000):
    return {"id": member_id, "start": start, "end": end, "E": E, "A": A, "I": I}


def support(node_id, support_type):
    return {"node": node_id, "type": support_type}


def load(node_id, fx=0, fy=0, m=0):
    return {"node": node_id, "fx": fx, "fy": fy, "m": m}


def make_model(kind, nodes, members, supports, loads):
    return {
        "kind": kind,
        "nodes": nodes,
        "members": members,
        "supports": supports,
        "loads": loads,
    }


# ---------------------------------------------------------------------------
# 精確運算
# ---------------------------------------------------------------------------


def to_fraction(value) -> Fraction:
    """把模型裡的數字轉成分數；浮點數依十進位字面值轉換（2.5 → 5/2）。"""
    if isinstance(value, Fraction):
        return value
    if isinstance(value, int):
        return Fraction(value)
    return Fraction(str(value))


def exact_sqrt(value: Fraction) -> Fraction:
    """有理數的精確平方根；不是完全平方時丟出 FixtureError。"""
    numerator = math.isqrt(value.numerator)
    denominator = math.isqrt(value.denominator)
    require(
        numerator * numerator == value.numerator
        and denominator * denominator == value.denominator,
        f"{value} 的平方根不是有理數；analytic 桁架案例請用 3-4-5 這類幾何",
    )
    return Fraction(numerator, denominator)


def solve_exact(matrix: list[list[Fraction]], rhs: list[Fraction]) -> list[Fraction]:
    """以分數做高斯－喬丹消去，回傳方陣系統的唯一解。"""
    size = len(rhs)
    rows = [[Fraction(value) for value in row] + [Fraction(rhs[index])]
            for index, row in enumerate(matrix)]
    for column in range(size):
        pivot_row = next(
            (row for row in range(column, size) if rows[row][column] != 0), None
        )
        require(pivot_row is not None, "封閉解的聯立方程式沒有唯一解")
        rows[column], rows[pivot_row] = rows[pivot_row], rows[column]
        pivot = rows[column][column]
        rows[column] = [value / pivot for value in rows[column]]
        for row in range(size):
            if row != column and rows[row][column] != 0:
                factor = rows[row][column]
                rows[row] = [a - factor * b for a, b in zip(rows[row], rows[column])]
    return [rows[index][size] for index in range(size)]


def rounded(value) -> float:
    """寫入檔案的數字：保留 12 位有效數字，極小值寫成 0.0。"""
    number = float(value)
    if abs(number) < ZERO_TOLERANCE:
        return 0.0
    return float(f"{number:.{SIGNIFICANT_DIGITS}g}")


# ---------------------------------------------------------------------------
# 模型的讀取（獨立於參考解）
# ---------------------------------------------------------------------------


def member_property(item: dict, key: str):
    return item.get(key, DEFAULT_PROPERTIES[key])


def connected_nodes(model: dict) -> set:
    return {end for item in model["members"] for end in (item["start"], item["end"])}


def effective_supports(model: dict) -> dict:
    """有連到桿件的節點上的支承：{節點 id: 支承型式}。"""
    connected = connected_nodes(model)
    return {
        item["node"]: item["type"]
        for item in model["supports"]
        if item["node"] in connected
    }


# ---------------------------------------------------------------------------
# 獨立檢核
# ---------------------------------------------------------------------------


def check_equations(case_id: str, model: dict, solution: tuple, exact: bool) -> None:
    """確認一組完整的結果滿足平衡、變形諧和與邊界條件。

    ``solution`` 是 (displacements, reactions, members) 三個以 id 為鍵的 dict。
    ``exact`` 為真時全部用分數運算，殘差必須剛好為 0；否則用浮點數，殘差不得超過
    CHECK_TOLERANCE ×（各項絕對值之和 + 同類物理量在這個案例中的最大值）。
    加上後者是為了零力桿這類「各項本身只剩捨入雜訊」的情況。
    """
    displacements, reactions, members = solution
    convert = to_fraction if exact else float
    kind = model["kind"]

    def fail(message: str) -> None:
        raise FixtureError(f"{case_id}：{message}")

    def balanced(*terms, floor=0) -> bool:
        residual = sum(terms)
        if exact:
            return residual == 0
        scale = sum(abs(term) for term in terms) + floor
        return abs(residual) <= CHECK_TOLERANCE * scale

    coordinates = {
        item["id"]: (convert(item["x"]), convert(item["y"])) for item in model["nodes"]
    }
    connected = connected_nodes(model)
    supports = effective_supports(model)
    used = USED_DOFS[kind]

    # 有效載重：只算有連到桿件的節點；桁架忽略 m，梁忽略 fx；同一節點多筆相加。
    loads = {node_id: [0, 0, 0] for node_id in connected}
    for item in model["loads"]:
        if item["node"] not in connected:
            continue
        entry = loads[item["node"]]
        if kind == "truss":
            entry[0] += convert(item.get("fx", 0))
        entry[1] += convert(item.get("fy", 0))
        if kind == "beam":
            entry[2] += convert(item.get("m", 0))

    # 浮點檢核用的尺度：這個案例中力、力矩、位移、轉角各自的最大絕對值。
    def largest(values) -> float:
        return max((abs(float(value)) for value in values), default=0.0)

    def largest_field(group, fields) -> float:
        return largest(entry[field] for entry in group.values() for field in fields)

    reach = largest(value for pair in coordinates.values() for value in pair)
    force_floor = max(
        largest_field(reactions, ("rx", "ry")),
        largest_field(members, ("axial", "shearStart", "shearEnd")),
        largest(value for entry in loads.values() for value in entry[:2]),
    )
    moment_floor = max(
        largest_field(reactions, ("mz",)),
        largest_field(members, ("momentStart", "momentEnd")),
        largest(entry[2] for entry in loads.values()),
        force_floor * reach,
    )
    displacement_floor = largest_field(displacements, ("ux", "uy"))
    rotation_floor = largest_field(displacements, ("rz",))

    def vector(start_id, end_id):
        (x1, y1), (x2, y2) = coordinates[start_id], coordinates[end_id]
        dx, dy = x2 - x1, y2 - y1
        length = exact_sqrt(dx * dx + dy * dy) if exact else math.hypot(dx, dy)
        return dx, dy, length

    def same_length(reported, actual) -> bool:
        if exact:
            return reported == actual
        return abs(reported - actual) <= CHECK_TOLERANCE * actual

    # 完整性：每個有連接的節點、每個有效支承、每支桿件都要有結果。
    if set(displacements) != connected:
        fail("displacements 必須剛好涵蓋所有連到桿件的節點")
    if set(reactions) != set(supports):
        fail("reactions 必須剛好涵蓋所有連到桿件且有支承的節點")
    if set(members) != {item["id"] for item in model["members"]}:
        fail("members 必須剛好涵蓋所有桿件")

    # 邊界條件：受拘束或該 kind 不使用的自由度位移為 0；未受拘束的反力分量為 0。
    for node_id in connected:
        restrained = RESTRAINTS[kind][supports[node_id]] if node_id in supports else ()
        for dof in DISPLACEMENT_FIELDS:
            if (dof not in used or dof in restrained) and displacements[node_id][dof] != 0:
                fail(f"節點 {node_id} 的 {dof} 應為 0")
            if node_id in supports and dof not in restrained:
                if reactions[node_id][REACTION_FIELD[dof]] != 0:
                    fail(f"節點 {node_id} 的 {REACTION_FIELD[dof]} 應為 0")

    def reaction_of(node_id):
        if node_id in reactions:
            entry = reactions[node_id]
            return entry["rx"], entry["ry"], entry["mz"]
        return 0, 0, 0

    # 整體平衡：外力加反力，力矩對原點取。
    fx_terms, fy_terms, moment_terms = [], [], []
    for node_id in connected:
        x, y = coordinates[node_id]
        fx, fy, m = loads[node_id]
        rx, ry, mz = reaction_of(node_id)
        fx_terms += [fx, rx]
        fy_terms += [fy, ry]
        moment_terms += [x * fy, -y * fx, m, x * ry, -y * rx, mz]
    if not balanced(*fx_terms, floor=force_floor):
        fail("整體 ΣFx ≠ 0")
    if not balanced(*fy_terms, floor=force_floor):
        fail("整體 ΣFy ≠ 0")
    if not balanced(*moment_terms, floor=moment_floor):
        fail("整體 ΣM ≠ 0")

    if kind == "truss":
        # 節點平衡：外力 + 反力 + Σ 軸力 × 指向桿件另一端的單位向量 = 0。
        for node_id in connected:
            fx, fy, _ = loads[node_id]
            rx, ry, _ = reaction_of(node_id)
            x_terms, y_terms = [fx, rx], [fy, ry]
            for item in model["members"]:
                if node_id not in (item["start"], item["end"]):
                    continue
                other = item["end"] if node_id == item["start"] else item["start"]
                dx, dy, length = vector(node_id, other)
                axial = members[item["id"]]["axial"]
                x_terms.append(axial * dx / length)
                y_terms.append(axial * dy / length)
            if not (
                balanced(*x_terms, floor=force_floor) and balanced(*y_terms, floor=force_floor)
            ):
                fail(f"節點 {node_id} 不平衡")

        for item in model["members"]:
            result = members[item["id"]]
            dx, dy, length = vector(item["start"], item["end"])
            modulus = convert(member_property(item, "E"))
            area = convert(member_property(item, "A"))
            axial = result["axial"]
            if not same_length(result["length"], length):
                fail(f"桿件 {item['id']} 的長度不對")
            if not balanced(result["stress"], -axial * 10 / area, floor=force_floor * 10 / area):
                fail(f"桿件 {item['id']} 的應力 ≠ N × 10 / A")
            for field in ("shearStart", "momentStart", "shearEnd", "momentEnd"):
                if result[field] != 0:
                    fail(f"桁架桿件 {item['id']} 的 {field} 應為 0")
            # 變形諧和：伸長量 N·L/EA 等於兩端位移差在桿軸方向的分量。
            start, end = displacements[item["start"]], displacements[item["end"]]
            c, s = dx / length, dy / length
            if not balanced(
                axial * length / (modulus * area * 100),
                -end["ux"] * c,
                start["ux"] * c,
                -end["uy"] * s,
                start["uy"] * s,
                floor=displacement_floor,
            ):
                fail(f"桿件 {item['id']} 的伸長量與節點位移不一致")
        return

    def ordered_ends(item):
        """梁元素的 (左端 id, 右端 id)：以 x 較小者為左端。"""
        if coordinates[item["start"]][0] <= coordinates[item["end"]][0]:
            return item["start"], item["end"]
        return item["end"], item["start"]

    # 節點平衡（梁）：元素對節點的力為 −(節點對元素的端力)。
    for node_id in connected:
        _, fy, m = loads[node_id]
        _, ry, mz = reaction_of(node_id)
        force_terms, moment_terms = [fy, ry], [m, mz]
        for item in model["members"]:
            left, right = ordered_ends(item)
            result = members[item["id"]]
            if node_id == left:
                force_terms.append(-result["shearStart"])
                moment_terms.append(result["momentStart"])
            elif node_id == right:
                force_terms.append(result["shearEnd"])
                moment_terms.append(-result["momentEnd"])
        if not (
            balanced(*force_terms, floor=force_floor)
            and balanced(*moment_terms, floor=moment_floor)
        ):
            fail(f"節點 {node_id} 不平衡")

    for item in model["members"]:
        result = members[item["id"]]
        left, right = ordered_ends(item)
        length = coordinates[right][0] - coordinates[left][0]
        rigidity = (
            convert(member_property(item, "E")) * convert(member_property(item, "I")) / 100
        )
        shear, moment_start, moment_end = (
            result["shearStart"],
            result["momentStart"],
            result["momentEnd"],
        )
        if not same_length(result["length"], length):
            fail(f"桿件 {item['id']} 的長度不對")
        if result["axial"] != 0 or result["stress"] != 0:
            fail(f"梁桿件 {item['id']} 的 axial、stress 應為 0")
        # 桿件平衡：元素內沒有載重，剪力為常數、彎矩線性變化。
        if not balanced(result["shearEnd"], -shear, floor=force_floor):
            fail(f"桿件 {item['id']} 兩端剪力不相等")
        if not balanced(moment_end, -moment_start, -shear * length, floor=moment_floor):
            fail(f"桿件 {item['id']} 的 M(L) ≠ M(0) + V·L")
        # 變形諧和（彎矩面積法）：
        #   θ右 − θ左 = ∫M/EI dx = (M(0) + M(L))·L / 2EI
        #   v右 − v左 = θ左·L + (M(0)·L²/2 + V·L³/6) / EI
        first, second = displacements[left], displacements[right]
        if not balanced(
            second["rz"],
            -first["rz"],
            -moment_start * length / (2 * rigidity),
            -moment_end * length / (2 * rigidity),
            floor=rotation_floor,
        ):
            fail(f"桿件 {item['id']} 兩端轉角差與彎矩圖面積不一致")
        if not balanced(
            second["uy"],
            -first["uy"],
            -first["rz"] * length,
            -moment_start * length * length / (2 * rigidity),
            -shear * length * length * length / (6 * rigidity),
            floor=displacement_floor + rotation_floor * length,
        ):
            fail(f"桿件 {item['id']} 兩端位移差與彎矩圖一次矩不一致")


def reference_solution(case_id: str, model: dict) -> tuple:
    """用參考解求解，回傳 ((displacements, reactions, members), 警告代碼清單)。"""
    result = structure_ref.solve(model)
    require(
        result["status"] == "ok",
        f"{case_id}：參考解的 status 是 {result['status']}，預期為 ok",
    )
    displacements = {
        entry["node"]: {field: entry[field] for field in DISPLACEMENT_FIELDS}
        for entry in result["displacements"]
    }
    reactions = {
        entry["node"]: {field: entry[field] for field in REACTION_FIELDS}
        for entry in result["reactions"]
    }
    members = {
        entry["member"]: {field: entry[field] for field in MEMBER_FIELDS}
        for entry in result["members"]
    }
    warnings = [warning["code"] for warning in result["warnings"]]
    return (displacements, reactions, members), warnings


def compare_with_reference(case_id: str, exact_solution: tuple, reference: tuple) -> None:
    """確認參考解與封閉解的相對誤差在 ANALYTIC_TOLERANCE 以內。

    封閉解為 0 的欄位沒有相對誤差可言，改以同類物理量在這個案例中的最大值當尺度。
    """
    scales: dict[str, float] = {}
    for group in exact_solution:
        for entry in group.values():
            for field, value in entry.items():
                category = FIELD_CATEGORY[field]
                scales[category] = max(scales.get(category, 0.0), abs(float(value)))

    names = ("displacements", "reactions", "members")
    for name, exact_group, reference_group in zip(names, exact_solution, reference):
        require(
            set(exact_group) == set(reference_group),
            f"{case_id}：參考解的 {name} 涵蓋的 id 與封閉解不同",
        )
        for identifier, entry in exact_group.items():
            for field, value in entry.items():
                expected = float(value)
                actual = reference_group[identifier][field]
                scale = abs(expected) if expected != 0 else scales[FIELD_CATEGORY[field]]
                require(
                    abs(actual - expected) <= ANALYTIC_TOLERANCE * scale,
                    f"{case_id}：{name}[{identifier}].{field} 參考解 {actual!r} "
                    f"與封閉解 {expected!r} 不一致",
                )


# ---------------------------------------------------------------------------
# 組出案例
# ---------------------------------------------------------------------------


def expect_from_solution(model: dict, solution: tuple, warnings) -> dict:
    """依規格第 8 節的形狀寫出 expect；順序跟著 nodes、members 陣列。"""
    displacements, reactions, members = solution
    expect = {"status": "ok", "displacements": [], "reactions": [], "members": []}
    for item in model["nodes"]:
        node_id = item["id"]
        if node_id in displacements:
            entry = {"node": node_id}
            for field in DISPLACEMENT_FIELDS:
                entry[field] = rounded(displacements[node_id][field])
            expect["displacements"].append(entry)
        if node_id in reactions:
            entry = {"node": node_id}
            for field in REACTION_FIELDS:
                entry[field] = rounded(reactions[node_id][field])
            expect["reactions"].append(entry)
    for item in model["members"]:
        entry = {"member": item["id"]}
        for field in MEMBER_FIELDS:
            entry[field] = rounded(members[item["id"]][field])
        expect["members"].append(entry)
    if warnings:
        expect["warnings"] = list(warnings)
    return expect


def solution_from_expect(expect: dict) -> tuple:
    """把寫進檔案的 expect 轉回 (displacements, reactions, members)，供最後一次檢核。"""
    displacements = {
        entry["node"]: {field: entry[field] for field in DISPLACEMENT_FIELDS}
        for entry in expect["displacements"]
    }
    reactions = {
        entry["node"]: {field: entry[field] for field in REACTION_FIELDS}
        for entry in expect["reactions"]
    }
    members = {
        entry["member"]: {field: entry[field] for field in MEMBER_FIELDS}
        for entry in expect["members"]
    }
    return displacements, reactions, members


def ok_case(case_id, title, model, solution=None, warnings=()):
    """可求解的案例。

    ``solution`` 是分數表示的封閉解時標成 analytic：先確認它精確滿足所有方程式，
    再確認參考解與它一致，期望值寫入封閉解的數字。沒給時採用參考解的數字並標成
    reference。兩種來源在寫入前都要以四捨五入後的數字再通過一次獨立檢核。
    """
    reference, reference_warnings = reference_solution(case_id, model)
    if solution is not None:
        source = "analytic"
        check_equations(case_id, model, solution, exact=True)
        compare_with_reference(case_id, solution, reference)
    else:
        source = "reference"
        solution = reference
    require(
        sorted(set(reference_warnings)) == sorted(warnings),
        f"{case_id}：參考解的警告 {reference_warnings} 與預期的 {list(warnings)} 不同",
    )

    expect = expect_from_solution(model, solution, warnings)
    check_equations(case_id, model, solution_from_expect(expect), exact=False)
    for group in ("displacements", "reactions", "members"):
        for entry in expect[group]:
            for field, value in entry.items():
                if field in ("node", "member"):
                    continue
                require(
                    value == 0.0 or abs(value) >= MINIMUM_MAGNITUDE,
                    f"{case_id}：{group} 的 {field} = {value!r} 太小，比對會失去鑑別力",
                )
    return {"id": case_id, "title": title, "source": source, "model": model, "expect": expect}


def unstable_case(case_id, title, model):
    """通過驗證、但 K_ff 奇異的案例。"""
    status = structure_ref.solve(model)["status"]
    require(status == "unstable", f"{case_id}：參考解的 status 是 {status}，預期為 unstable")
    return {
        "id": case_id,
        "title": title,
        "source": "analytic",
        "model": model,
        "expect": {"status": "unstable"},
    }


def invalid_case(case_id, title, model, errors, also=()):
    """驗證就該擋下來的案例。

    ``errors`` 寫進檔案，是各實作「至少」要回報的代碼；``also`` 是參考解逐條獨立判斷時
    會一併回報的代碼，只在這裡用來確認案例沒有意外觸發別的錯誤，不寫進檔案。
    """
    result = structure_ref.solve(model)
    require(
        result["status"] == "invalid",
        f"{case_id}：參考解的 status 是 {result['status']}，預期為 invalid",
    )
    require(
        set(result["errors"]) == set(errors) | set(also),
        f"{case_id}：參考解回報 {result['errors']}，預期為 {sorted(set(errors) | set(also))}",
    )
    return {
        "id": case_id,
        "title": title,
        "source": "analytic",
        "model": model,
        "expect": {"status": "invalid", "errors": list(errors)},
    }


def require_values(case_id: str, label: str, actual: dict, expected: dict) -> None:
    """確認公式算出的數字與直接寫下的手算數字相同（防止公式抄錯）。"""
    for key, value in expected.items():
        got = actual[key]
        want = tuple(to_fraction(v) for v in value) if isinstance(value, tuple) else to_fraction(value)
        require(got == want, f"{case_id}：{label}[{key}] 公式得到 {got}，手算為 {want}")


# ---------------------------------------------------------------------------
# 桁架的封閉解工具
# ---------------------------------------------------------------------------


def truss_displacements_from_elongations(model: dict, axial: dict) -> dict:
    """靜定桁架：由各桿伸長量 N·L/EA 精確反推節點位移。

    每支桿件一條幾何方程式「兩端位移差在桿軸方向的分量 = 伸長量」，未知數是未受
    拘束的自由度；靜定且穩定時恰為方陣。回傳 {節點 id: (ux, uy)}。
    """
    coordinates = {
        item["id"]: (to_fraction(item["x"]), to_fraction(item["y"])) for item in model["nodes"]
    }
    connected = connected_nodes(model)
    supports = effective_supports(model)
    unknowns = []
    for item in model["nodes"]:
        if item["id"] not in connected:
            continue
        restrained = RESTRAINTS["truss"][supports[item["id"]]] if item["id"] in supports else ()
        for dof in ("ux", "uy"):
            if dof not in restrained:
                unknowns.append((item["id"], dof))
    column = {key: index for index, key in enumerate(unknowns)}
    require(
        len(model["members"]) == len(unknowns),
        "由伸長量反推位移只適用於靜定桁架（桿件數須等於自由的自由度數）",
    )

    matrix, rhs = [], []
    for item in model["members"]:
        (x1, y1), (x2, y2) = coordinates[item["start"]], coordinates[item["end"]]
        dx, dy = x2 - x1, y2 - y1
        length = exact_sqrt(dx * dx + dy * dy)
        direction = {"ux": dx / length, "uy": dy / length}
        row = [Fraction(0)] * len(unknowns)
        for dof in ("ux", "uy"):
            if (item["end"], dof) in column:
                row[column[(item["end"], dof)]] += direction[dof]
            if (item["start"], dof) in column:
                row[column[(item["start"], dof)]] -= direction[dof]
        rigidity = to_fraction(member_property(item, "E")) * to_fraction(member_property(item, "A")) * 100
        matrix.append(row)
        rhs.append(to_fraction(axial[item["id"]]) * length / rigidity)

    values = solve_exact(matrix, rhs)
    result = {node_id: [Fraction(0), Fraction(0)] for node_id in connected}
    for (node_id, dof), value in zip(unknowns, values):
        result[node_id][0 if dof == "ux" else 1] = value
    return {node_id: tuple(pair) for node_id, pair in result.items()}


def truss_solution(model: dict, axial: dict, reactions: dict, displacements=None) -> tuple:
    """把手算的軸力 {桿件: N} 與反力 {節點: (rx, ry)} 整理成完整的解（全為分數）。

    ``displacements``（{節點: (ux, uy)}）沒給時，由伸長量反推（僅限靜定桁架）。
    """
    if displacements is None:
        displacements = truss_displacements_from_elongations(model, axial)
    coordinates = {
        item["id"]: (to_fraction(item["x"]), to_fraction(item["y"])) for item in model["nodes"]
    }
    zero = Fraction(0)
    displacement_out = {}
    for node_id in connected_nodes(model):
        ux, uy = displacements.get(node_id, (zero, zero))
        displacement_out[node_id] = {"ux": to_fraction(ux), "uy": to_fraction(uy), "rz": zero}
    reaction_out = {
        node_id: {"rx": to_fraction(rx), "ry": to_fraction(ry), "mz": zero}
        for node_id, (rx, ry) in reactions.items()
    }
    member_out = {}
    for item in model["members"]:
        (x1, y1), (x2, y2) = coordinates[item["start"]], coordinates[item["end"]]
        force = to_fraction(axial[item["id"]])
        member_out[item["id"]] = {
            "length": exact_sqrt((x2 - x1) ** 2 + (y2 - y1) ** 2),
            "axial": force,
            "stress": force * 10 / to_fraction(member_property(item, "A")),
            "shearStart": zero,
            "momentStart": zero,
            "shearEnd": zero,
            "momentEnd": zero,
        }
    return displacement_out, reaction_out, member_out


def poster_truss(support_type="pin", loads=None, members=None):
    """海報範例的幾何：A(3,0)、B(3,4) 為支承，C(0,0) 受力；桿件 1 = C–A、桿件 2 = C–B。"""
    return make_model(
        "truss",
        [node(1, 3, 0), node(2, 3, 4), node(3, 0, 0)],
        members if members is not None else [member(1, 3, 1), member(2, 3, 2)],
        [support(1, support_type), support(2, support_type)],
        loads if loads is not None else [load(3, fy=-10)],
    )


def poster_truss_by_joints(fx, fy):
    """海報桁架以節點法手算：C 點受 (fx, fy)。

    C–B 的方向餘弦為 (3/5, 4/5)，C–A 為 (1, 0)。
      ΣFy(C)：4/5·N_CB + fy = 0
      ΣFx(C)：N_CA + 3/5·N_CB + fx = 0
    支承反力等於桿件軸力沿「C 指向支承」方向的分量。
    """
    fx, fy = to_fraction(fx), to_fraction(fy)
    n_cb = -fy * Fraction(5, 4)
    n_ca = -fx - Fraction(3, 5) * n_cb
    axial = {1: n_ca, 2: n_cb}
    reactions = {1: (n_ca, Fraction(0)), 2: (Fraction(3, 5) * n_cb, Fraction(4, 5) * n_cb)}
    return axial, reactions


def triangle_truss(loads, members=None, supports=None, extra_nodes=()):
    """底 6 m、高 4 m 的三角桁架：節點 1(0,0) pin、節點 2(6,0) rollerX、節點 3(3,4) 頂點。

    桿件 1 = 1–2（下弦）、桿件 2 = 1–3、桿件 3 = 2–3（斜桿長度都是 5 m）。
    """
    return make_model(
        "truss",
        [node(1, 0, 0), node(2, 6, 0), node(3, 3, 4), *extra_nodes],
        members if members is not None else [member(1, 1, 2), member(2, 1, 3), member(3, 2, 3)],
        supports if supports is not None else [support(1, "pin"), support(2, "rollerX")],
        loads,
    )


def triangle_truss_by_joints(load_1=(0, 0), load_2=(0, 0), load_3=(0, 0)):
    """三角桁架以整體平衡加節點法手算；三個參數是節點 1、2、3 上的 (fx, fy)。

    整體：ΣFx = 0 得 R1x；對節點 1 取矩得 R2y；ΣFy = 0 得 R1y。
    節點 2：4/5·N23 + R2y + f2y = 0；−N12 − 3/5·N23 + f2x = 0
    節點 1：4/5·N13 + R1y + f1y = 0
    """
    (f1x, f1y), (f2x, f2y), (f3x, f3y) = (
        tuple(to_fraction(value) for value in pair) for pair in (load_1, load_2, load_3)
    )
    r1x = -(f1x + f2x + f3x)
    r2y = -(6 * f2y + 3 * f3y - 4 * f3x) / 6
    r1y = -(f1y + f2y + f3y) - r2y
    n23 = -(r2y + f2y) * Fraction(5, 4)
    n12 = f2x - Fraction(3, 5) * n23
    n13 = -(r1y + f1y) * Fraction(5, 4)
    axial = {1: n12, 2: n13, 3: n23}
    reactions = {1: (r1x, r1y), 2: (Fraction(0), r2y)}
    return axial, reactions


# ---------------------------------------------------------------------------
# 桁架案例
# ---------------------------------------------------------------------------


def truss_ok_cases() -> list[dict]:
    cases = []

    # --- 海報範例 ---------------------------------------------------------
    case_id = "truss-poster-3-4-5"
    axial, reactions = poster_truss_by_joints(0, -10)
    require_values(case_id, "axial", axial, {1: -7.5, 2: 12.5})
    require_values(case_id, "reactions", reactions, {1: (-7.5, 0), 2: (7.5, 10)})
    model = poster_truss()
    cases.append(ok_case(
        case_id,
        "海報範例：3 m × 4 m 三角桁架，C 點受 10 kN 向下（CB 拉力 12.5、CA 壓力 7.5）",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 簡單三角桁架 -----------------------------------------------------
    case_id = "truss-triangle-pin-roller"
    axial, reactions = triangle_truss_by_joints(load_3=(6, -12))
    require_values(case_id, "axial", axial, {1: 7.5, 2: -2.5, 3: -12.5})
    require_values(case_id, "reactions", reactions, {1: (-6, 2), 2: (0, 10)})
    triangle_axial, triangle_reactions = axial, reactions
    model = triangle_truss([load(3, fx=6, fy=-12)])
    cases.append(ok_case(
        case_id,
        "簡單三角桁架：pin 加 rollerX，頂點同時受垂直與水平力",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 對稱 Warren 桁架 -------------------------------------------------
    # 下弦節點 1(0,0)、2(6,0)、3(12,0)，上弦節點 4(3,4)、5(9,4)；斜桿都是 3-4-5。
    # 上弦兩節點各受 W 向下，下弦中點受 Q 向下。
    #   反力：R1y = R3y = W + Q/2
    #   節點 1：N14 = −5/4·R，N12 = 3/4·R
    #   節點 4：N42 = 5/8·Q，N45 = −3/4·(W + Q)；其餘由對稱得到
    case_id = "truss-warren-symmetric"
    w, q = Fraction(20), Fraction(30)
    r = w + q / 2
    axial = {
        1: Fraction(3, 4) * r,
        2: Fraction(3, 4) * r,
        3: -Fraction(3, 4) * (w + q),
        4: -Fraction(5, 4) * r,
        5: Fraction(5, 8) * q,
        6: Fraction(5, 8) * q,
        7: -Fraction(5, 4) * r,
    }
    reactions = {1: (0, r), 3: (0, r)}
    require_values(case_id, "axial", axial, {
        1: 26.25, 2: 26.25, 3: -37.5, 4: -43.75, 5: 18.75, 6: 18.75, 7: -43.75,
    })
    require_values(case_id, "reactions", reactions, {1: (0, 35), 3: (0, 35)})
    model = make_model(
        "truss",
        [node(1, 0, 0), node(2, 6, 0), node(3, 12, 0), node(4, 3, 4), node(5, 9, 4)],
        [
            member(1, 1, 2), member(2, 2, 3), member(3, 4, 5),
            member(4, 1, 4), member(5, 4, 2), member(6, 2, 5), member(7, 5, 3),
        ],
        [support(1, "pin"), support(3, "rollerX")],
        [load(4, fy=-20), load(5, fy=-20), load(2, fy=-30)],
    )
    cases.append(ok_case(
        case_id,
        "對稱 Warren 桁架（7 支桿件）：上弦與下弦中點受對稱垂直載重",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- Pratt 桁架 -------------------------------------------------------
    # 4 個 3 m 節間、高 4 m。下弦節點 1–5（x = 0、3、6、9、12），上弦節點 6–8（x = 3、6、9）。
    # 下弦桿 1–4、上弦桿 5–6、端斜桿 7（1–6）與 8（5–8）、豎桿 9–11、內斜桿 12（6–3）與 13（8–3）。
    # 節點 2、3、4 各受 P2、P3、P4 向下，節點 6 另受水平力 H。
    #   整體：R1x = −H；對節點 1 取矩得 R5y = (3P2 + 6P3 + 9P4 + 4H)/12；R1y = ΣP − R5y
    #   節點 1：N7 = −5/4·R1y，N1 = 3/4·R1y + H
    #   節點 2：N9 = P2，N2 = N1
    #   節點 6：N12 = 5/4·(R1y − P2)，N5 = −3/2·R1y + 3/4·P2 − H
    #   節點 7：N10 = 0，N6 = N5
    #   節點 5：N8 = −5/4·R5y，N4 = 3/4·R5y
    #   節點 4：N11 = P4，N3 = N4
    #   節點 8：N13 = 5/4·(R5y − P4)
    case_id = "truss-pratt-asymmetric"
    p2, p3, p4, h = Fraction(12), Fraction(24), Fraction(36), Fraction(9)
    r5y = (3 * p2 + 6 * p3 + 9 * p4 + 4 * h) / 12
    r1y = p2 + p3 + p4 - r5y
    axial = {
        1: Fraction(3, 4) * r1y + h,
        2: Fraction(3, 4) * r1y + h,
        3: Fraction(3, 4) * r5y,
        4: Fraction(3, 4) * r5y,
        5: -Fraction(3, 2) * r1y + Fraction(3, 4) * p2 - h,
        6: -Fraction(3, 2) * r1y + Fraction(3, 4) * p2 - h,
        7: -Fraction(5, 4) * r1y,
        8: -Fraction(5, 4) * r5y,
        9: p2,
        10: Fraction(0),
        11: p4,
        12: Fraction(5, 4) * (r1y - p2),
        13: Fraction(5, 4) * (r5y - p4),
    }
    reactions = {1: (-h, r1y), 5: (0, r5y)}
    require_values(case_id, "reactions", reactions, {1: (-9, 27), 5: (0, 45)})
    require_values(case_id, "axial", axial, {
        1: 29.25, 3: 33.75, 5: -40.5, 7: -33.75, 8: -56.25, 12: 18.75, 13: 11.25,
    })
    model = make_model(
        "truss",
        [
            node(1, 0, 0), node(2, 3, 0), node(3, 6, 0), node(4, 9, 0), node(5, 12, 0),
            node(6, 3, 4), node(7, 6, 4), node(8, 9, 4),
        ],
        [
            member(1, 1, 2), member(2, 2, 3), member(3, 3, 4), member(4, 4, 5),
            member(5, 6, 7), member(6, 7, 8),
            member(7, 1, 6), member(8, 5, 8),
            member(9, 2, 6), member(10, 3, 7), member(11, 4, 8),
            member(12, 6, 3), member(13, 8, 3),
        ],
        [support(1, "pin"), support(5, "rollerX")],
        [load(2, fy=-12), load(3, fy=-24), load(4, fy=-36), load(6, fx=9)],
    )
    cases.append(ok_case(
        case_id,
        "Pratt 桁架（13 支桿件）：不對稱垂直載重加上弦水平力，含一支零力桿",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 靜不定三桿桁架（2×2 封閉解）--------------------------------------
    # 自由節點 4 在原點，三支桿件分別接到 (−3,4)、(0,4)、(3,4) 的 pin，E、A 各不相同。
    # 只有兩個自由度，剛度法可以直接手解：
    #   K = Σ k_i·[c², cs; cs, s²]，k_i = E_i·A_i·100 / L_i，(c, s) 為節點 4 指向支承的方向
    #   [ux, uy] = K⁻¹·[fx, fy]（克拉瑪公式）
    #   N_i = −k_i·(c·ux + s·uy)，支承反力 = N_i·(c, s)
    case_id = "truss-indeterminate-three-bar"
    bars = [(1, Fraction(-3), 200, 10), (2, Fraction(0), 70, 20), (3, Fraction(3), 200, 5)]
    fx, fy = Fraction(5), Fraction(-20)
    k11 = k12 = k22 = Fraction(0)
    geometry = {}
    for bar_id, x, modulus, area in bars:
        length = exact_sqrt(x * x + 16)
        c, s = x / length, 4 / length
        k = Fraction(modulus * area * 100) / length
        geometry[bar_id] = (c, s, k)
        k11 += k * c * c
        k12 += k * c * s
        k22 += k * s * s
    determinant = k11 * k22 - k12 * k12
    ux = (k22 * fx - k12 * fy) / determinant
    uy = (k11 * fy - k12 * fx) / determinant
    axial, reactions = {}, {}
    for bar_id, (c, s, k) in geometry.items():
        axial[bar_id] = -k * (c * ux + s * uy)
        reactions[bar_id] = (axial[bar_id] * c, axial[bar_id] * s)
    model = make_model(
        "truss",
        [node(1, -3, 4), node(2, 0, 4), node(3, 3, 4), node(4, 0, 0)],
        [
            member(1, 1, 4, E=200, A=10),
            member(2, 2, 4, E=70, A=20),
            member(3, 3, 4, E=200, A=5),
        ],
        [support(1, "pin"), support(2, "pin"), support(3, "pin")],
        [load(4, fx=5, fy=-20)],
    )
    cases.append(ok_case(
        case_id,
        "靜不定三桿桁架：三支桿件的 E、A 各不相同，軸力分配取決於 EA",
        model,
        truss_solution(model, axial, reactions, displacements={4: (ux, uy)}),
    ))

    # --- 靜不定交叉斜撐方框（參考解）--------------------------------------
    cases.append(ok_case(
        "truss-indeterminate-braced-square",
        "靜不定交叉斜撐方框：兩支斜撐都在，各桿 E、A 不同",
        make_model(
            "truss",
            [node(1, 0, 0), node(2, 4, 0), node(3, 4, 3), node(4, 0, 3)],
            [
                member(1, 1, 2, E=200, A=10),
                member(2, 2, 3, E=200, A=12),
                member(3, 3, 4, E=200, A=10),
                member(4, 4, 1, E=200, A=12),
                member(5, 1, 3, E=70, A=8),
                member(6, 2, 4, E=200, A=6),
            ],
            [support(1, "pin"), support(2, "rollerX")],
            [load(3, fx=15, fy=-10), load(4, fy=-25)],
        ),
    ))

    # --- 兩層兩跨的交叉斜撐構架（參考解）----------------------------------
    # 3×3 的節點格（x = 0、4、8；y = 0、3、6），節點 id 的十位數是層、個位數是行。
    # 每個格間兩支斜撐都在，內外都靜不定；柱、梁、斜撐的 E、A 各不相同。
    columns = [(101, 11, 21), (102, 21, 31), (103, 12, 22), (104, 22, 32), (105, 13, 23), (106, 23, 33)]
    girders = [(201, 11, 12), (202, 12, 13), (203, 21, 22), (204, 22, 23), (205, 31, 32), (206, 32, 33)]
    rising = [(301, 11, 22), (302, 12, 23), (303, 21, 32), (304, 22, 33)]
    falling = [(401, 21, 12), (402, 22, 13), (403, 31, 22), (404, 32, 23)]
    cases.append(ok_case(
        "truss-indeterminate-braced-frame",
        "兩層兩跨的交叉斜撐構架（9 個節點、20 支桿件）：id 不連續、節點順序打亂",
        make_model(
            "truss",
            [
                node(22, 4, 3), node(31, 0, 6), node(13, 8, 0), node(11, 0, 0), node(33, 8, 6),
                node(21, 0, 3), node(12, 4, 0), node(32, 4, 6), node(23, 8, 3),
            ],
            [
                *(member(member_id, start, end, E=200, A=30) for member_id, start, end in columns),
                *(member(member_id, start, end, E=200, A=20) for member_id, start, end in girders),
                *(member(member_id, start, end, E=200, A=8) for member_id, start, end in rising),
                *(member(member_id, start, end, E=70, A=12) for member_id, start, end in falling),
            ],
            [support(11, "pin"), support(12, "rollerX"), support(13, "pin")],
            [load(31, fx=20), load(32, fy=-40), load(33, fx=10, fy=-15), load(23, fx=12)],
        ),
    ))

    # --- id 不連續 --------------------------------------------------------
    # 節點 7(0,0) pin、19(4,0) rollerX、40(4,3)；桿件 30 = 7–19、5 = 19–40、12 = 40–7（3-4-5）。
    # 節點 40 受 (8, −6)，節點 19 受水平力 4。
    #   整體：R7x = −12；對節點 7 取矩 4·R19y − 4·6 − 3·8 = 0 得 R19y = 12；R7y = 6 − 12 = −6
    #   節點 19：N5 = −R19y = −12，N30 = 4
    #   節點 7：3/5·N12 + R7y = 0 得 N12 = 10
    case_id = "truss-noncontiguous-ids"
    axial = {30: Fraction(4), 5: Fraction(-12), 12: Fraction(10)}
    reactions = {7: (-12, -6), 19: (0, 12)}
    model = make_model(
        "truss",
        [node(40, 4, 3), node(7, 0, 0), node(19, 4, 0)],
        [member(30, 7, 19), member(5, 19, 40), member(12, 40, 7)],
        [support(19, "rollerX"), support(7, "pin")],
        [load(40, fx=8, fy=-6), load(19, fx=4)],
    )
    cases.append(ok_case(
        case_id,
        "節點與桿件 id 不連續、不從 1 開始，陣列順序與 id 大小順序不同",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 支承在陣列中間 ---------------------------------------------------
    # 陣列順序 C(0,3)、A(0,0) pin、B(4,0) rollerX、D(4,3)，id 依序為 1–4。
    # 桿件 1 = A–B、2 = A–C、3 = C–D、4 = B–D、5 = A–D（斜桿，3-4-5）。
    # C 受 (10, −5)，D 受 (0, −20)，B 受水平力 6。
    #   節點 C：N3 = −10，N2 = −5
    #   節點 B：N4 = −RBy，N1 = 6
    #   節點 D：−N3 − 4/5·N5 = 0 得 N5 = 12.5；−N4 − 3/5·N5 − 20 = 0 得 N4 = −27.5
    #   節點 A：RAx = −(N1 + 4/5·N5) = −16，RAy = −(N2 + 3/5·N5) = −2.5
    case_id = "truss-support-mid-array"
    axial = {
        1: Fraction(6), 2: Fraction(-5), 3: Fraction(-10),
        4: Fraction(-55, 2), 5: Fraction(25, 2),
    }
    reactions = {2: (-16, Fraction(-5, 2)), 3: (0, Fraction(55, 2))}
    model = make_model(
        "truss",
        [node(1, 0, 3), node(2, 0, 0), node(3, 4, 0), node(4, 4, 3)],
        [member(1, 2, 3), member(2, 2, 1), member(3, 1, 4), member(4, 3, 4), member(5, 2, 4)],
        [support(2, "pin"), support(3, "rollerX")],
        [load(1, fx=10, fy=-5), load(4, fy=-20), load(3, fx=6)],
    )
    cases.append(ok_case(
        case_id,
        "支承位在節點陣列中間（頭尾都是自由節點）",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 未分割的 K 第一個對角元素為 0 ------------------------------------
    # 節點 1(0,0) pin 只接一支垂直桿，所以它的 ux 在整體 K 裡的對角元素是 0（整列都是 0）。
    # 節點 2(0,4)、3(3,4) 自由，節點 4(3,0) pin；桿件 1 = 1–2、2 = 2–3、3 = 3–4、4 = 2–4（3-4-5）。
    # 節點 2 受水平力 5，節點 3 受 (4, −9)。
    #   節點 3：N2 = 4，N3 = −9
    #   節點 2：N2 + 3/5·N4 + 5 = 0 得 N4 = −15；−N1 − 4/5·N4 = 0 得 N1 = 12
    case_id = "truss-zero-diagonal-first-dof"
    axial = {1: Fraction(12), 2: Fraction(4), 3: Fraction(-9), 4: Fraction(-15)}
    reactions = {1: (0, -12), 4: (-9, 21)}
    model = make_model(
        "truss",
        [node(1, 0, 0), node(2, 0, 4), node(3, 3, 4), node(4, 3, 0)],
        [member(1, 1, 2), member(2, 2, 3), member(3, 3, 4), member(4, 2, 4)],
        [support(1, "pin"), support(4, "pin")],
        [load(2, fx=5), load(3, fx=4, fy=-9)],
    )
    cases.append(ok_case(
        case_id,
        "第一個自由度的對角剛度為 0：直接對未分割的 K 做不選主元的 LU 會遇到零主元，但結構穩定",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- rollerY ----------------------------------------------------------
    # 節點 1(0,0) pin、2(0,3) rollerY（只拘束 ux）、3(4,0) 受 9 kN 向下。
    # 桿件 1 = 1–2、2 = 1–3、3 = 2–3（3-4-5）。
    #   節點 3：3/5·N3 − 9 = 0 得 N3 = 15；−N2 − 4/5·N3 = 0 得 N2 = −12
    #   節點 2：−N1 − 3/5·N3 = 0 得 N1 = −9；R2x = −4/5·N3 = −12
    #   節點 1：R1x = −N2 = 12，R1y = −N1 = 9
    case_id = "truss-roller-y"
    axial = {1: Fraction(-9), 2: Fraction(-12), 3: Fraction(15)}
    reactions = {1: (12, 9), 2: (-12, 0)}
    model = make_model(
        "truss",
        [node(1, 0, 0), node(2, 0, 3), node(3, 4, 0)],
        [member(1, 1, 2), member(2, 1, 3), member(3, 2, 3)],
        [support(1, "pin"), support(2, "rollerY")],
        [load(3, fy=-9)],
    )
    cases.append(ok_case(
        case_id,
        "rollerY 支承：拘束 ux、可沿 y 滑動",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 載重作用在受拘束的自由度 -----------------------------------------
    case_id = "truss-load-on-restrained-dof"
    axial, reactions = triangle_truss_by_joints(load_1=(7, -4), load_2=(-3, -5), load_3=(6, -12))
    require_values(case_id, "axial", axial, {1: 4.5, 2: -2.5, 3: -12.5})
    require_values(case_id, "reactions", reactions, {1: (-10, 6), 2: (0, 15)})
    model = triangle_truss([load(1, fx=7, fy=-4), load(2, fx=-3, fy=-5), load(3, fx=6, fy=-12)])
    cases.append(ok_case(
        case_id,
        "載重直接作用在受拘束的自由度上：反力必須扣掉外力（R = K·D − F）",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- fixed 等同 pin ---------------------------------------------------
    case_id = "truss-fixed-as-pin"
    axial, reactions = poster_truss_by_joints(6, -8)
    require_values(case_id, "axial", axial, {1: -12, 2: 10})
    require_values(case_id, "reactions", reactions, {1: (-12, 0), 2: (6, 8)})
    model = poster_truss(support_type="fixed", loads=[load(3, fx=6, fy=-8)])
    cases.append(ok_case(
        case_id,
        "桁架上的 fixed 支承等同 pin（mz 為 0）",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 沒有載重 ---------------------------------------------------------
    case_id = "truss-no-loads"
    axial, reactions = triangle_truss_by_joints()
    model = triangle_truss([])
    cases.append(ok_case(
        case_id,
        "沒有載重（loads 為空陣列）：照樣求解，結果全為 0，警告 noLoads",
        model,
        truss_solution(model, axial, reactions),
        warnings=["noLoads"],
    ))

    # --- 未連接節點 -------------------------------------------------------
    case_id = "truss-unconnected-node"
    axial, reactions = triangle_truss_by_joints(load_3=(3, -12))
    require_values(case_id, "axial", axial, {1: 6, 2: -5, 3: -10})
    require_values(case_id, "reactions", reactions, {1: (-3, 4), 2: (0, 8)})
    model = triangle_truss(
        [load(3, fx=3, fy=-12), load(4, fx=50, fy=-50)],
        supports=[support(1, "pin"), support(2, "rollerX"), support(4, "pin")],
        extra_nodes=[node(4, 10, 2)],
    )
    cases.append(ok_case(
        case_id,
        "有未連接節點：它身上的支承與載重都被忽略，不出現在位移與反力中",
        model,
        truss_solution(model, axial, reactions),
        warnings=["unconnectedNode"],
    ))

    # --- 同一節點多筆載重 -------------------------------------------------
    model = triangle_truss([load(3, fx=2, fy=-5), load(3, fx=4, fy=-7)])
    cases.append(ok_case(
        "truss-multiple-loads-same-node",
        "同一節點有兩筆載重：相加後計算（結果與單筆 (6, −12) 相同）",
        model,
        truss_solution(model, triangle_axial, triangle_reactions),
    ))

    # --- 預設值 -----------------------------------------------------------
    case_id = "truss-default-properties"
    axial, reactions = triangle_truss_by_joints(load_3=(0, -12))
    require_values(case_id, "axial", axial, {1: 4.5, 2: -7.5, 3: -7.5})
    model = triangle_truss(
        [{"node": 3, "fy": -12}],
        members=[
            {"id": 1, "start": 1, "end": 2},
            {"id": 2, "start": 1, "end": 3},
            {"id": 3, "start": 2, "end": 3},
        ],
    )
    cases.append(ok_case(
        case_id,
        "省略 E、A、I 與載重的 fx、m：使用預設值 E = 200、A = 10，載重分量為 0",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 桁架用不到的欄位 -------------------------------------------------
    axial, reactions = poster_truss_by_joints(0, -10)
    model = poster_truss(
        loads=[load(3, fy=-10, m=99), load(1, m=-40)],
        members=[member(1, 3, 1, I=0), member(2, 3, 2, I=-5)],
    )
    cases.append(ok_case(
        "truss-irrelevant-fields-ignored",
        "桁架忽略 I（即使 ≤ 0）與載重的 m：結果與海報範例相同",
        model,
        truss_solution(model, axial, reactions),
    ))

    # --- 剛度相差一萬倍 ---------------------------------------------------
    model = triangle_truss(
        [load(3, fx=6, fy=-12)],
        members=[
            member(1, 1, 2, E=200, A=500),
            member(2, 1, 3, E=200, A=500),
            member(3, 2, 3, E=10, A=1),
        ],
    )
    cases.append(ok_case(
        "truss-stiffness-contrast",
        "桿件 EA 相差一萬倍：軸力與一般三角桁架相同，位移需要倍精度才算得準",
        model,
        truss_solution(model, triangle_axial, triangle_reactions),
    ))

    return cases


def truss_unstable_cases() -> list[dict]:
    return [
        unstable_case(
            "truss-unstable-rectangle-mechanism",
            "不穩定：缺斜桿的矩形機構（拘束數足夠，但會剪切變形）",
            make_model(
                "truss",
                [node(1, 0, 0), node(2, 4, 0), node(3, 4, 3), node(4, 0, 3)],
                [member(1, 1, 2), member(2, 2, 3), member(3, 3, 4), member(4, 4, 1)],
                [support(1, "pin"), support(2, "rollerX")],
                [load(4, fx=10)],
            ),
        ),
        unstable_case(
            "truss-unstable-collinear",
            "不穩定：所有節點共線，中間節點受垂直於軸線的力",
            make_model(
                "truss",
                [node(1, 0, 0), node(2, 2, 0), node(3, 4, 0)],
                [member(1, 1, 2), member(2, 2, 3)],
                [support(1, "pin"), support(3, "pin")],
                [load(2, fy=-10)],
            ),
        ),
        unstable_case(
            "truss-unstable-supports-collinear",
            "不穩定：pin 與 rollerY 在同一條水平線上，反力共線，整體可繞 pin 轉動",
            make_model(
                "truss",
                [node(1, 0, 0), node(2, 4, 0), node(3, 2, 3)],
                [member(1, 1, 2), member(2, 1, 3), member(3, 2, 3)],
                [support(1, "pin"), support(2, "rollerY")],
                [load(3, fx=5, fy=-10)],
            ),
        ),
        unstable_case(
            "truss-unstable-parallel-rollers",
            "不穩定：三個支承都是 rollerX，反力互相平行，整體可水平滑動",
            make_model(
                "truss",
                [node(1, 0, 0), node(2, 6, 0), node(3, 3, 4)],
                [member(1, 1, 2), member(2, 1, 3), member(3, 2, 3)],
                [support(1, "rollerX"), support(2, "rollerX"), support(3, "rollerX")],
                [load(3, fx=5)],
            ),
        ),
    ]


def truss_invalid_cases() -> list[dict]:
    cases = []
    restraint_errors = ["noSupports", "insufficientRestraints"]

    def triangle(**changes):
        """可求解的三角桁架；用關鍵字參數整個換掉其中一個陣列。"""
        base = triangle_truss([load(3, fx=6, fy=-12)])
        base.update(changes)
        return base

    def triangle_members():
        return [member(1, 1, 2), member(2, 1, 3), member(3, 2, 3)]

    def triangle_nodes():
        return [node(1, 0, 0), node(2, 6, 0), node(3, 3, 4)]

    def triangle_supports():
        return [support(1, "pin"), support(2, "rollerX")]

    cases.append(invalid_case(
        "truss-invalid-no-nodes",
        "驗證錯誤 noNodes：沒有任何節點",
        make_model("truss", [], [], [], []),
        ["noNodes"],
        also=["noMembers", *restraint_errors],
    ))
    cases.append(invalid_case(
        "truss-invalid-no-members",
        "驗證錯誤 noMembers：有節點與支承但沒有桿件",
        triangle(members=[]),
        ["noMembers"],
        also=restraint_errors,
    ))
    cases.append(invalid_case(
        "truss-invalid-zero-length-member",
        "驗證錯誤 zeroLengthMember：桿件兩端是同一個節點",
        triangle(members=[*triangle_members(), member(4, 3, 3)]),
        ["zeroLengthMember"],
    ))
    cases.append(invalid_case(
        "truss-invalid-duplicate-member",
        "驗證錯誤 duplicateMember：兩支桿件連接同一對節點（方向相反）",
        triangle(members=[*triangle_members(), member(4, 2, 1)]),
        ["duplicateMember"],
    ))
    cases.append(invalid_case(
        "truss-invalid-coincident-nodes",
        "驗證錯誤 coincidentNodes：兩個不同節點在同一個位置",
        triangle(
            nodes=[*triangle_nodes(), node(4, 3, 4)],
            members=[*triangle_members(), member(4, 1, 4), member(5, 2, 4)],
        ),
        ["coincidentNodes"],
    ))
    cases.append(invalid_case(
        "truss-invalid-zero-length-coincident-ends",
        "驗證錯誤 zeroLengthMember 與 coincidentNodes：桿件連接兩個位置相同的節點",
        triangle(
            nodes=[*triangle_nodes(), node(4, 3, 4)],
            members=[*triangle_members(), member(4, 3, 4)],
        ),
        ["zeroLengthMember", "coincidentNodes"],
    ))
    cases.append(invalid_case(
        "truss-invalid-missing-node-member",
        "驗證錯誤 missingNode：桿件參照不存在的節點",
        triangle(members=[member(1, 1, 2), member(2, 1, 3), member(3, 2, 99)]),
        ["missingNode"],
    ))
    cases.append(invalid_case(
        "truss-invalid-missing-node-support",
        "驗證錯誤 missingNode：支承參照不存在的節點",
        triangle(supports=[*triangle_supports(), support(99, "pin")]),
        ["missingNode"],
    ))
    cases.append(invalid_case(
        "truss-invalid-missing-node-load",
        "驗證錯誤 missingNode：載重參照不存在的節點",
        triangle(loads=[load(3, fx=6, fy=-12), load(99, fy=-5)]),
        ["missingNode"],
    ))
    cases.append(invalid_case(
        "truss-invalid-non-positive-area",
        "驗證錯誤 nonPositiveProperty：桁架桿件的 A 為 0",
        triangle(members=[member(1, 1, 2), member(2, 1, 3, A=0), member(3, 2, 3)]),
        ["nonPositiveProperty"],
    ))
    cases.append(invalid_case(
        "truss-invalid-negative-modulus",
        "驗證錯誤 nonPositiveProperty：桁架桿件的 E 為負值",
        triangle(members=[member(1, 1, 2, E=-200), member(2, 1, 3), member(3, 2, 3)]),
        ["nonPositiveProperty"],
    ))
    cases.append(invalid_case(
        "truss-invalid-no-supports",
        "驗證錯誤 noSupports：沒有任何支承",
        triangle(supports=[]),
        ["noSupports"],
        also=["insufficientRestraints"],
    ))
    cases.append(invalid_case(
        "truss-invalid-supports-on-unconnected-node",
        "驗證錯誤 noSupports：唯一的支承在未連接節點上，不算有效支承",
        triangle(nodes=[*triangle_nodes(), node(4, 10, 0)], supports=[support(4, "pin")]),
        ["noSupports"],
        also=["insufficientRestraints"],
    ))
    cases.append(invalid_case(
        "truss-invalid-insufficient-restraints",
        "驗證錯誤 insufficientRestraints：桁架只有一個 pin（2 個拘束，少於 3）",
        triangle(supports=[support(1, "pin")]),
        ["insufficientRestraints"],
    ))
    cases.append(invalid_case(
        "truss-invalid-restraints-on-unconnected-node",
        "驗證錯誤 insufficientRestraints：未連接節點上的 pin 不計入拘束數",
        triangle(
            nodes=[*triangle_nodes(), node(4, 10, 0)],
            supports=[support(1, "pin"), support(4, "pin")],
        ),
        ["insufficientRestraints"],
    ))
    cases.append(invalid_case(
        "truss-invalid-duplicate-support",
        "驗證錯誤 duplicateSupport：同一節點有兩筆支承",
        triangle(supports=[*triangle_supports(), support(1, "rollerX")]),
        ["duplicateSupport"],
    ))
    cases.append(invalid_case(
        "truss-invalid-duplicate-node-id",
        "驗證錯誤 duplicateNodeID：兩個節點用同一個 id",
        triangle(nodes=[*triangle_nodes(), node(3, 9, 4)]),
        ["duplicateNodeID"],
    ))
    cases.append(invalid_case(
        "truss-invalid-duplicate-member-id",
        "驗證錯誤 duplicateMemberID：兩支桿件用同一個 id",
        triangle(members=[member(1, 1, 2), member(2, 1, 3), member(2, 2, 3)]),
        ["duplicateMemberID"],
    ))
    cases.append(invalid_case(
        "truss-invalid-multiple-errors",
        "多個驗證錯誤同時存在：全部都要回報，不能只報第一個",
        triangle(
            members=[*triangle_members()[:2], member(3, 2, 3, A=0), member(4, 3, 1)],
            loads=[load(3, fx=6, fy=-12), load(99, fy=-5)],
        ),
        ["missingNode", "duplicateMember", "nonPositiveProperty"],
    ))
    return cases


# ---------------------------------------------------------------------------
# 梁的封閉解工具
# ---------------------------------------------------------------------------


def flexural_rigidity(modulus=200, inertia=1000) -> Fraction:
    """EI [kN·m²] = E [GPa] × I [cm⁴] × 0.01。"""
    return to_fraction(modulus) * to_fraction(inertia) / 100


def beam_solution(model: dict, displacements: dict, reactions: dict, members: dict) -> tuple:
    """把梁的封閉解整理成完整的解（全為分數）。

    ``displacements``：{節點: (uy, rz)}，沒列出的有連接節點視為 (0, 0)；
    ``reactions``：{節點: (ry, mz)}；
    ``members``：{桿件: (shearStart, momentStart, shearEnd, momentEnd)}，start 指 x 較小那端。
    """
    zero = Fraction(0)
    coordinates = {item["id"]: to_fraction(item["x"]) for item in model["nodes"]}
    displacement_out = {}
    for node_id in connected_nodes(model):
        uy, rz = displacements.get(node_id, (zero, zero))
        displacement_out[node_id] = {"ux": zero, "uy": to_fraction(uy), "rz": to_fraction(rz)}
    reaction_out = {
        node_id: {"rx": zero, "ry": to_fraction(ry), "mz": to_fraction(mz)}
        for node_id, (ry, mz) in reactions.items()
    }
    member_out = {}
    for item in model["members"]:
        shear_start, moment_start, shear_end, moment_end = members[item["id"]]
        member_out[item["id"]] = {
            "length": abs(coordinates[item["end"]] - coordinates[item["start"]]),
            "axial": zero,
            "stress": zero,
            "shearStart": to_fraction(shear_start),
            "momentStart": to_fraction(moment_start),
            "shearEnd": to_fraction(shear_end),
            "momentEnd": to_fraction(moment_end),
        }
    return displacement_out, reaction_out, member_out


def cantilever_closed_form(force, moment, length, rigidity):
    """左端固定的懸臂梁，自由端受向下集中力 P（``force``）與逆時針彎矩 M0（``moment``）。

    端點位移 = −PL³/3EI + M0·L²/2EI，端點轉角 = −PL²/2EI + M0·L/EI；
    固定端反力 Ry = P、Mz = PL − M0；彎矩圖由 −PL + M0 線性變化到 M0。
    回傳 ((自由端 uy, rz), (固定端 ry, mz), (shearStart, momentStart, shearEnd, momentEnd))。
    """
    p, m0, l, ei = (to_fraction(value) for value in (force, moment, length, rigidity))
    tip = (-p * l**3 / (3 * ei) + m0 * l**2 / (2 * ei), -p * l**2 / (2 * ei) + m0 * l / ei)
    fixed_end = (p, p * l - m0)
    internal = (p, -p * l + m0, p, m0)
    return tip, fixed_end, internal


def simple_beam_closed_form(force, a, length, rigidity):
    """簡支梁在距左端 a 處受向下集中力 P（b = L − a）。

    載重點位移 = −P·a²·b²/(3EI·L)，載重點轉角 = −P·a·b·(b − a)/(3EI·L)；
    左端轉角 = −P·a·b·(L + b)/(6EI·L)，右端轉角 = +P·a·b·(L + a)/(6EI·L)；
    反力 Pb/L、Pa/L，載重點彎矩 P·a·b/L。
    回傳 dict：left_rotation、load_point (uy, rz)、right_rotation、left_reaction、
    right_reaction、load_moment。
    """
    p, a, l, ei = (to_fraction(value) for value in (force, a, length, rigidity))
    b = l - a
    return {
        "left_rotation": -p * a * b * (l + b) / (6 * ei * l),
        "load_point": (-p * a**2 * b**2 / (3 * ei * l), -p * a * b * (b - a) / (3 * ei * l)),
        "right_rotation": p * a * b * (l + a) / (6 * ei * l),
        "left_reaction": p * b / l,
        "right_reaction": p * a / l,
        "load_moment": p * a * b / l,
    }


def simple_beam(loads, members=None, supports=None):
    """跨度 6 m 的簡支梁：節點 1(0) pin、節點 2(3)、節點 3(6) rollerX。"""
    return make_model(
        "beam",
        [node(1, 0), node(2, 3), node(3, 6)],
        members if members is not None else [member(1, 1, 2), member(2, 2, 3)],
        supports if supports is not None else [support(1, "pin"), support(3, "rollerX")],
        loads,
    )


def simple_beam_midpoint_solution(model, force, support_loads=(0, 0)):
    """6 m 簡支梁中點受向下集中力 P 的封閉解；``support_loads`` 是直接壓在兩個支承上的向下力。

    中點位移 = −PL³/48EI，兩端轉角 = ∓PL²/16EI，中點彎矩 = PL/4，反力各 P/2（再加上支承上的力）。
    """
    p, l, ei = to_fraction(force), Fraction(6), flexural_rigidity()
    left_extra, right_extra = (to_fraction(value) for value in support_loads)
    return beam_solution(
        model,
        displacements={
            1: (0, -p * l**2 / (16 * ei)),
            2: (-p * l**3 / (48 * ei), 0),
            3: (0, p * l**2 / (16 * ei)),
        },
        reactions={1: (p / 2 + left_extra, 0), 3: (p / 2 + right_extra, 0)},
        members={1: (p / 2, 0, p / 2, p * l / 4), 2: (-p / 2, p * l / 4, -p / 2, 0)},
    )


def cantilever_beam(loads, members=None, supports=None, extra_nodes=()):
    """長 3 m 的懸臂梁：節點 1(0) fixed、節點 2(3) 為自由端。"""
    return make_model(
        "beam",
        [node(1, 0), node(2, 3), *extra_nodes],
        members if members is not None else [member(1, 1, 2)],
        supports if supports is not None else [support(1, "fixed")],
        loads,
    )


def continuous_beam_case(case_id, title, spans, sections, forces):
    """兩端簡支的連續梁，每跨中點受向下集中力；以三彎矩方程式（Clapeyron）求封閉解。

    令 M_j 為第 j 個支承的彎矩（下緣受拉為正，兩端為 0）。對第 k 跨（長 L、剛度 EI、
    中點力 P、左右端彎矩 M_l、M_r），簡支梁疊加端彎矩可得：
      左端轉角 = −PL²/16EI − L(2M_l + M_r)/6EI
      右端轉角 = +PL²/16EI + L(M_l + 2M_r)/6EI
      中點位移 = −PL³/48EI − (M_l + M_r)L²/16EI
      中點轉角 = (M_l − M_r)L/24EI
    內支承兩側轉角相等即三彎矩方程式：
      M_{j−1}·L_a/EI_a + 2M_j·(L_a/EI_a + L_b/EI_b) + M_{j+1}·L_b/EI_b
        = −3/8·(P_a·L_a²/EI_a + P_b·L_b²/EI_b)
    節點編號：支承 j 為 2j+1，第 k 跨中點為 2k+2；每跨切成兩支桿件 2k+1、2k+2。
    """
    count = len(spans)
    lengths = [to_fraction(value) for value in spans]
    loads = [to_fraction(value) for value in forces]
    rigidities = [flexural_rigidity(modulus, inertia) for modulus, inertia in sections]

    size = count - 1
    matrix = [[Fraction(0)] * size for _ in range(size)]
    rhs = [Fraction(0)] * size
    for row in range(size):
        a, b = row, row + 1
        matrix[row][row] = 2 * (lengths[a] / rigidities[a] + lengths[b] / rigidities[b])
        if row > 0:
            matrix[row][row - 1] = lengths[a] / rigidities[a]
        if row + 1 < size:
            matrix[row][row + 1] = lengths[b] / rigidities[b]
        rhs[row] = -Fraction(3, 8) * (
            loads[a] * lengths[a] ** 2 / rigidities[a] + loads[b] * lengths[b] ** 2 / rigidities[b]
        )
    support_moments = [Fraction(0), *solve_exact(matrix, rhs), Fraction(0)]

    nodes, members, supports, point_loads = [], [], [], []
    displacements, reactions, member_forces = {}, {}, {}
    left_shears, right_shears, left_rotations, right_rotations = [], [], [], []
    position = Fraction(0)
    for k in range(count):
        l, ei, p = lengths[k], rigidities[k], loads[k]
        m_left, m_right = support_moments[k], support_moments[k + 1]
        shear_left = p / 2 + (m_right - m_left) / l
        shear_right = -p / 2 + (m_right - m_left) / l
        moment_middle = m_left + shear_left * l / 2
        left_shears.append(shear_left)
        right_shears.append(shear_right)
        left_rotations.append(-p * l**2 / (16 * ei) - l * (2 * m_left + m_right) / (6 * ei))
        right_rotations.append(p * l**2 / (16 * ei) + l * (m_left + 2 * m_right) / (6 * ei))

        support_id, middle_id, next_support_id = 2 * k + 1, 2 * k + 2, 2 * k + 3
        modulus, inertia = sections[k]
        nodes.append(node(support_id, _plain_number(position)))
        nodes.append(node(middle_id, _plain_number(position + l / 2)))
        members.append(member(2 * k + 1, support_id, middle_id, E=modulus, I=inertia))
        members.append(member(2 * k + 2, middle_id, next_support_id, E=modulus, I=inertia))
        point_loads.append(load(middle_id, fy=_plain_number(-p)))
        displacements[middle_id] = (
            -p * l**3 / (48 * ei) - (m_left + m_right) * l**2 / (16 * ei),
            (m_left - m_right) * l / (24 * ei),
        )
        member_forces[2 * k + 1] = (shear_left, m_left, shear_left, moment_middle)
        member_forces[2 * k + 2] = (shear_right, moment_middle, shear_right, m_right)
        position += l
    nodes.append(node(2 * count + 1, _plain_number(position)))

    for j in range(count + 1):
        support_id = 2 * j + 1
        supports.append(support(support_id, "pin" if j == 0 else "rollerX"))
        rotation = left_rotations[j] if j < count else right_rotations[count - 1]
        displacements[support_id] = (0, rotation)
        reaction = (left_shears[j] if j < count else 0) - (right_shears[j - 1] if j > 0 else 0)
        reactions[support_id] = (reaction, 0)

    model = make_model("beam", nodes, members, supports, point_loads)
    solution = beam_solution(model, displacements, reactions, member_forces)
    return ok_case(case_id, title, model, solution), support_moments, reactions


def _plain_number(value: Fraction):
    """把分數寫回模型用的數字：整數就寫整數，否則寫成（必須能精確還原的）小數。"""
    if value.denominator == 1:
        return int(value)
    number = float(value)
    require(to_fraction(number) == value, f"{value} 無法精確寫成十進位小數")
    return number


# ---------------------------------------------------------------------------
# 梁案例
# ---------------------------------------------------------------------------


def beam_ok_cases() -> list[dict]:
    cases = []
    ei = flexural_rigidity()  # 預設 E = 200、I = 1000 → EI = 2000 kN·m²

    # --- 懸臂梁端點集中力 -------------------------------------------------
    # 端點位移 −PL³/3EI、轉角 −PL²/2EI；固定端 Ry = P、Mz = PL。
    case_id = "beam-cantilever-tip-load"
    p, l = Fraction(10), Fraction(3)
    tip_load_solution = {
        "displacements": {2: (-p * l**3 / (3 * ei), -p * l**2 / (2 * ei))},
        "reactions": {1: (p, p * l)},
        "members": {1: (p, -p * l, p, 0)},
    }
    require_values(case_id, "displacements", tip_load_solution["displacements"], {
        2: (Fraction(-45, 1000), Fraction(-225, 10000)),
    })
    model = cantilever_beam([load(2, fy=-10)])
    cases.append(ok_case(
        case_id,
        "懸臂梁端點集中力：端點位移 PL³/3EI、轉角 PL²/2EI",
        model,
        beam_solution(model, **tip_load_solution),
    ))

    # --- 懸臂梁端點彎矩 ---------------------------------------------------
    # 逆時針彎矩 M0：端點轉角 M0·L/EI、位移 M0·L²/2EI（向上）；固定端 Mz = −M0，沒有剪力。
    case_id = "beam-cantilever-tip-moment"
    m0 = Fraction(12)
    model = cantilever_beam([load(2, m=12)])
    cases.append(ok_case(
        case_id,
        "懸臂梁端點彎矩：端點轉角 ML/EI、位移 ML²/2EI，全梁彎矩為常數",
        model,
        beam_solution(
            model,
            displacements={2: (m0 * l**2 / (2 * ei), m0 * l / ei)},
            reactions={1: (0, -m0)},
            members={1: (0, m0, 0, m0)},
        ),
    ))

    # --- 簡支梁中點集中力 -------------------------------------------------
    case_id = "beam-simple-midpoint-load"
    model = simple_beam([load(2, fy=-20)])
    solution = simple_beam_midpoint_solution(model, 20)
    require(
        solution[0][2]["uy"] == Fraction(-45, 1000) and solution[0][1]["rz"] == Fraction(-225, 10000),
        f"{case_id}：PL³/48EI 或 PL²/16EI 的手算數字不符",
    )
    cases.append(ok_case(
        case_id,
        "簡支梁中點集中力：中點位移 PL³/48EI、端點轉角 PL²/16EI、中點彎矩 PL/4",
        model,
        solution,
    ))

    # --- 簡支梁非中點集中力 -----------------------------------------------
    case_id = "beam-simple-offcenter-load"
    closed = simple_beam_closed_form(15, 2, 5, flexural_rigidity(200, 1500))
    require(
        closed["left_reaction"] == 9 and closed["right_reaction"] == 6 and closed["load_moment"] == 18,
        f"{case_id}：反力或彎矩的手算數字不符",
    )
    model = make_model(
        "beam",
        [node(1, 0), node(2, 2), node(3, 5)],
        [member(1, 1, 2, I=1500), member(2, 2, 3, I=1500)],
        [support(1, "pin"), support(3, "rollerX")],
        [load(2, fy=-15)],
    )
    cases.append(ok_case(
        case_id,
        "簡支梁非中點集中力（a = 2 m、b = 3 m）：載重點位移 Pa²b²/3EIL",
        model,
        beam_solution(
            model,
            displacements={
                1: (0, closed["left_rotation"]),
                2: closed["load_point"],
                3: (0, closed["right_rotation"]),
            },
            reactions={1: (closed["left_reaction"], 0), 3: (closed["right_reaction"], 0)},
            members={
                1: (closed["left_reaction"], 0, closed["left_reaction"], closed["load_moment"]),
                2: (-closed["right_reaction"], closed["load_moment"], -closed["right_reaction"], 0),
            },
        ),
    ))

    # --- 兩端固定梁中點集中力 ---------------------------------------------
    # 中點位移 −PL³/192EI；兩端彎矩 −PL/8（上緣受拉）、中點彎矩 +PL/8；
    # 固定端反力矩：左端 +PL/8（逆時針）、右端 −PL/8。
    case_id = "beam-fixed-fixed-midpoint-load"
    p, l = Fraction(16), Fraction(4)
    end_moment = p * l / 8
    model = make_model(
        "beam",
        [node(1, 0), node(2, 2), node(3, 4)],
        [member(1, 1, 2), member(2, 2, 3)],
        [support(1, "fixed"), support(3, "fixed")],
        [load(2, fy=-16)],
    )
    cases.append(ok_case(
        case_id,
        "兩端固定梁中點集中力：中點位移 PL³/192EI、端彎矩 PL/8",
        model,
        beam_solution(
            model,
            displacements={2: (-p * l**3 / (192 * ei), 0)},
            reactions={1: (p / 2, end_moment), 3: (p / 2, -end_moment)},
            members={
                1: (p / 2, -end_moment, p / 2, end_moment),
                2: (-p / 2, end_moment, -p / 2, -end_moment),
            },
        ),
    ))

    # --- 一端固定一端滾支 -------------------------------------------------
    # 左端固定、右端滾支，距固定端 a 處受 P。把滾支反力 R 當贅力，由懸臂梁疊加：
    #   端點位移為 0：P·a²(3L − a)/6EI = R·L³/3EI → R = P·a²(3L − a)/2L³
    #   固定端彎矩（上緣受拉）M_A = P·a − R·L
    #   載重點位移 = −P·a³/3EI + R·a²(3L − a)/6EI
    #   載重點轉角 = −P·a²/2EI + R·a(2L − a)/2EI
    #   滾支端轉角 = −P·a²/2EI + R·L²/2EI
    case_id = "beam-propped-cantilever"
    p, a, l = Fraction(20), Fraction(3), Fraction(5)
    roller = p * a**2 * (3 * l - a) / (2 * l**3)
    fixed_shear = p - roller
    fixed_moment = p * a - roller * l
    require(
        roller == Fraction(864, 100) and fixed_moment == Fraction(168, 10),
        f"{case_id}：贅力或固定端彎矩的手算數字不符",
    )
    model = make_model(
        "beam",
        [node(1, 0), node(2, 3), node(3, 5)],
        [member(1, 1, 2), member(2, 2, 3)],
        [support(1, "fixed"), support(3, "rollerX")],
        [load(2, fy=-20)],
    )
    cases.append(ok_case(
        case_id,
        "一端固定一端滾支（propped cantilever），距固定端 3 m 處受集中力",
        model,
        beam_solution(
            model,
            displacements={
                2: (
                    -p * a**3 / (3 * ei) + roller * a**2 * (3 * l - a) / (6 * ei),
                    -p * a**2 / (2 * ei) + roller * a * (2 * l - a) / (2 * ei),
                ),
                3: (0, -p * a**2 / (2 * ei) + roller * l**2 / (2 * ei)),
            },
            reactions={1: (fixed_shear, fixed_moment), 3: (roller, 0)},
            members={
                1: (fixed_shear, -fixed_moment, fixed_shear, -fixed_moment + fixed_shear * a),
                2: (-roller, roller * (l - a), -roller, 0),
            },
        ),
    ))

    # --- 連續梁 -----------------------------------------------------------
    # 等跨、等載重的兩跨連續梁有眾所周知的結果：中間支承彎矩 −3PL/16、端反力 5P/16、
    # 中間反力 11P/8。先用它確認三彎矩方程式的工具沒有寫錯，再產生不等跨的案例。
    _, moments, reactions = continuous_beam_case(
        "self-check", "三彎矩方程式自我檢查", [4, 4], [(200, 1000)] * 2, [16, 16]
    )
    require(
        moments[1] == Fraction(-3 * 16 * 4, 16)
        and reactions[1][0] == Fraction(5 * 16, 16)
        and reactions[3][0] == Fraction(11 * 16, 8),
        "三彎矩方程式的工具與已知的等跨連續梁結果不符",
    )

    case, _, _ = continuous_beam_case(
        "beam-continuous-two-span",
        "兩跨連續梁（4 m 與 6 m），各跨中點受集中力",
        [4, 6], [(200, 1000)] * 2, [24, 12],
    )
    cases.append(case)

    # 等跨、各跨中點等載重的三跨連續梁：內支承彎矩 −3PL/20。
    _, moments, _ = continuous_beam_case(
        "self-check", "三彎矩方程式自我檢查", [4, 4, 4], [(200, 1000)] * 3, [10, 10, 10]
    )
    require(
        moments[1] == moments[2] == Fraction(-3 * 10 * 4, 20),
        "三彎矩方程式的工具與已知的等跨三跨連續梁結果不符",
    )

    case, _, _ = continuous_beam_case(
        "beam-continuous-three-span",
        "三跨連續梁（4 m、6 m、4 m），各跨中點受不同的集中力",
        [4, 6, 4], [(200, 1000)] * 3, [10, 30, 20],
    )
    cases.append(case)

    # --- 海報範例：外伸梁 -------------------------------------------------
    # A(0) pin、C(2) rollerX、B(4) 自由端受 P = 5 向下；支承間距 L = 2、外伸 a = 2。
    #   反力：R_C = P(L + a)/L = 10，R_A = −P·a/L = −5；C 點彎矩 −P·a = −10
    #   θ_A = +P·a·L/6EI，θ_C = −P·a·L/3EI
    #   v_B = −P·a²(L + a)/3EI，θ_B = −P·a(2L + 3a)/6EI
    case_id = "beam-poster-overhang"
    p, l, a = Fraction(5), Fraction(2), Fraction(2)
    model = make_model(
        "beam",
        [node(1, 0), node(2, 4), node(3, 2)],
        [member(1, 1, 3), member(2, 3, 2)],
        [support(1, "pin"), support(3, "rollerX")],
        [load(2, fy=-5)],
    )
    cases.append(ok_case(
        case_id,
        "海報範例：外伸梁，A(0) 為 pin、C(2) 為 rollerX、B(4) 自由端受 5 kN 向下",
        model,
        beam_solution(
            model,
            displacements={
                1: (0, p * a * l / (6 * ei)),
                3: (0, -p * a * l / (3 * ei)),
                2: (-p * a**2 * (l + a) / (3 * ei), -p * a * (2 * l + 3 * a) / (6 * ei)),
            },
            reactions={1: (-p * a / l, 0), 3: (p * (l + a) / l, 0)},
            members={
                1: (-p * a / l, 0, -p * a / l, -p * a),
                2: (p, -p * a, p, 0),
            },
        ),
    ))

    # --- 各段 EI 不同的懸臂梁 ---------------------------------------------
    # 固定端到 x = L1 的剛度為 EI1，之後為 EI2，自由端受 P；M(x) = −P(L − x)。
    # 彎矩面積法：
    #   θ1 = −P(L·L1 − L1²/2)/EI1，v1 = −P(L·L1²/2 − L1³/6)/EI1
    #   θ2 = θ1 − P·L2²/2EI2，v2 = v1 + θ1·L2 − P·L2³/3EI2
    case_id = "beam-stepped-cantilever"
    p, l1, l2 = Fraction(6), Fraction(2), Fraction(3)
    l = l1 + l2
    ei1, ei2 = flexural_rigidity(200, 2000), flexural_rigidity(200, 500)
    theta1 = -p * (l * l1 - l1**2 / 2) / ei1
    v1 = -p * (l * l1**2 / 2 - l1**3 / 6) / ei1
    theta2 = theta1 - p * l2**2 / (2 * ei2)
    v2 = v1 + theta1 * l2 - p * l2**3 / (3 * ei2)
    model = make_model(
        "beam",
        [node(1, 0), node(2, 2), node(3, 5)],
        [member(1, 1, 2, I=2000), member(2, 2, 3, I=500)],
        [support(1, "fixed")],
        [load(3, fy=-6)],
    )
    cases.append(ok_case(
        case_id,
        "各段 EI 不同的階梯懸臂梁（I = 2000 與 500 cm⁴），自由端受集中力",
        model,
        beam_solution(
            model,
            displacements={2: (v1, theta1), 3: (v2, theta2)},
            reactions={1: (p, p * l)},
            members={1: (p, -p * l, p, -p * l2), 2: (p, -p * l2, p, 0)},
        ),
    ))

    case, _, _ = continuous_beam_case(
        "beam-continuous-different-ei",
        "各跨 EI 不同的兩跨連續梁（E = 200、I = 1000 與 E = 70、I = 4000）",
        [4, 4], [(200, 1000), (70, 4000)], [20, 10],
    )
    cases.append(case)

    # --- 桿件由右往左、節點未依 x 排序 ------------------------------------
    # 節點 1 在 x = 6（rollerX）、節點 2 在 x = 0（pin）、節點 3 在 x = 4（受 9 kN）。
    # 桿件 1 由 1 到 3（右往左，涵蓋 4–6 m），桿件 2 由 3 到 2（涵蓋 0–4 m）。
    # 就是 a = 4、b = 2 的簡支梁；shearStart、momentStart 指的是 x 較小那端。
    case_id = "beam-reversed-members-unsorted-nodes"
    closed = simple_beam_closed_form(9, 4, 6, ei)
    require(
        closed["left_reaction"] == 3 and closed["right_reaction"] == 6 and closed["load_moment"] == 12,
        f"{case_id}：反力或彎矩的手算數字不符",
    )
    model = make_model(
        "beam",
        [node(1, 6), node(2, 0), node(3, 4)],
        [member(1, 1, 3), member(2, 3, 2)],
        [support(1, "rollerX"), support(2, "pin")],
        [load(3, fy=-9)],
    )
    cases.append(ok_case(
        case_id,
        "桿件的 start/end 由右往左給、節點陣列未依 x 排序：結果仍以 x 較小那端為 start",
        model,
        beam_solution(
            model,
            displacements={
                2: (0, closed["left_rotation"]),
                3: closed["load_point"],
                1: (0, closed["right_rotation"]),
            },
            reactions={2: (closed["left_reaction"], 0), 1: (closed["right_reaction"], 0)},
            members={
                1: (-closed["right_reaction"], closed["load_moment"], -closed["right_reaction"], 0),
                2: (closed["left_reaction"], 0, closed["left_reaction"], closed["load_moment"]),
            },
        ),
    ))

    # --- 彎矩作用在支承節點 -----------------------------------------------
    # 簡支梁左支承受逆時針彎矩 M0：θ_A = M0·L/3EI、θ_B = −M0·L/6EI；
    # 反力 R_A = +M0/L、R_B = −M0/L；彎矩圖由 −M0 線性回到 0。
    case_id = "beam-moment-at-support"
    m0, l = Fraction(8), Fraction(4)
    model = make_model(
        "beam",
        [node(1, 0), node(2, 4)],
        [member(1, 1, 2)],
        [support(1, "pin"), support(2, "rollerX")],
        [load(1, m=8)],
    )
    cases.append(ok_case(
        case_id,
        "彎矩作用在支承節點上：簡支梁端點受彎矩，端點轉角 ML/3EI 與 ML/6EI",
        model,
        beam_solution(
            model,
            displacements={1: (0, m0 * l / (3 * ei)), 2: (0, -m0 * l / (6 * ei))},
            reactions={1: (m0 / l, 0), 2: (-m0 / l, 0)},
            members={1: (m0 / l, -m0, m0 / l, 0)},
        ),
    ))

    # --- 集中力直接作用在支承節點 -----------------------------------------
    model = simple_beam([load(1, fy=-7), load(2, fy=-20), load(3, fy=-4)])
    cases.append(ok_case(
        "beam-load-on-support",
        "集中力直接作用在支承節點上：位移與內力不變，反力多出同樣大小（17 與 14）",
        model,
        simple_beam_midpoint_solution(model, 20, support_loads=(7, 4)),
    ))

    # --- 所有自由度都被拘束 -----------------------------------------------
    # 兩端固定的單一桿件，載重全部落在受拘束的自由度上：位移與內力為 0，反力 = −外力。
    model = make_model(
        "beam",
        [node(1, 0), node(2, 4)],
        [member(1, 1, 2)],
        [support(1, "fixed"), support(2, "fixed")],
        [load(1, fy=-5, m=3), load(2, fy=8, m=-6)],
    )
    cases.append(ok_case(
        "beam-all-dofs-restrained",
        "所有自由度都被拘束（K_ff 為 0×0）：位移與內力為 0，反力等於負的外力",
        model,
        beam_solution(
            model,
            displacements={},
            reactions={1: (5, -3), 2: (-8, 6)},
            members={1: (0, 0, 0, 0)},
        ),
    ))

    # --- 梁上的 rollerY ---------------------------------------------------
    model = cantilever_beam(
        [load(2, fy=-10)],
        supports=[support(1, "fixed"), support(2, "rollerY")],
    )
    cases.append(ok_case(
        "beam-roller-y-ineffective",
        "梁上的 rollerY 沒有作用：結果與懸臂梁相同，該節點的反力全為 0，警告 ineffectiveSupport",
        model,
        beam_solution(
            model,
            displacements=tip_load_solution["displacements"],
            reactions={**tip_load_solution["reactions"], 2: (0, 0)},
            members=tip_load_solution["members"],
        ),
        warnings=["ineffectiveSupport"],
    ))

    # --- 沒有載重 ---------------------------------------------------------
    model = simple_beam([load(2)])
    cases.append(ok_case(
        "beam-no-loads",
        "只有數值全為 0 的載重：照樣求解，結果全為 0，警告 noLoads",
        model,
        simple_beam_midpoint_solution(model, 0),
        warnings=["noLoads"],
    ))

    # --- 預設值 -----------------------------------------------------------
    model = cantilever_beam(
        [{"node": 2, "fy": -10}],
        members=[{"id": 1, "start": 1, "end": 2}],
    )
    cases.append(ok_case(
        "beam-default-properties",
        "省略 E、A、I 與載重的 fx、m：使用預設值 E = 200、I = 1000，載重分量為 0",
        model,
        beam_solution(model, **tip_load_solution),
    ))

    # --- 梁用不到的欄位 ---------------------------------------------------
    model = simple_beam(
        [load(2, fx=50, fy=-20), load(1, fx=-30)],
        members=[member(1, 1, 2, A=0), member(2, 2, 3, A=-3)],
    )
    cases.append(ok_case(
        "beam-irrelevant-fields-ignored",
        "梁忽略 A（即使 ≤ 0）與載重的 fx：結果與簡支梁中點集中力相同，axial、stress 為 0",
        model,
        simple_beam_midpoint_solution(model, 20),
    ))

    # --- 未連接節點 -------------------------------------------------------
    tip, fixed_end, internal = cantilever_closed_form(10, 12, 3, ei)
    model = cantilever_beam(
        [load(2, fy=-10, m=12), load(3, fy=-99, m=5)],
        supports=[support(1, "fixed"), support(3, "fixed")],
        extra_nodes=[node(3, 10)],
    )
    cases.append(ok_case(
        "beam-unconnected-node",
        "梁有未連接節點：它身上的支承與載重都被忽略；自由端同時受集中力與彎矩",
        model,
        beam_solution(
            model,
            displacements={2: tip},
            reactions={1: fixed_end},
            members={1: internal},
        ),
        warnings=["unconnectedNode"],
    ))

    # --- 綜合的靜不定梁（參考解）------------------------------------------
    cases.append(ok_case(
        "beam-indeterminate-mixed",
        "綜合靜不定梁：固定端、中間滾支、右端 pin，id 不連續、順序打亂、桿件方向與 EI 混用",
        make_model(
            "beam",
            [node(30, 5), node(10, 0), node(50, 9), node(20, 2), node(40, 7)],
            [
                member(7, 10, 20, E=200, I=1000),
                member(3, 30, 20, E=200, I=1000),
                member(9, 40, 30, E=70, I=3000),
                member(5, 40, 50, E=70, I=3000),
            ],
            [support(10, "fixed"), support(30, "rollerX"), support(50, "pin")],
            [load(20, fy=-12, m=5), load(40, fy=-8), load(30, m=-6), load(50, m=4)],
        ),
    ))
    return cases


def beam_unstable_cases() -> list[dict]:
    return [
        unstable_case(
            "beam-unstable-disconnected-segment",
            "不穩定：兩段互不相連的梁，第二段只有一個 pin，可以繞它轉動",
            make_model(
                "beam",
                [node(1, 0), node(2, 3), node(3, 5), node(4, 8)],
                [member(1, 1, 2), member(2, 3, 4)],
                [support(1, "pin"), support(2, "rollerX"), support(3, "pin")],
                [load(4, fy=-10)],
            ),
        ),
        unstable_case(
            "beam-unstable-unsupported-segment",
            "不穩定：兩段互不相連的梁，第二段完全沒有支承",
            make_model(
                "beam",
                [node(1, 0), node(2, 3), node(3, 5), node(4, 8)],
                [member(1, 1, 2), member(2, 3, 4)],
                [support(1, "fixed")],
                [load(2, fy=-10), load(4, fy=-10)],
            ),
        ),
    ]


def beam_invalid_cases() -> list[dict]:
    return [
        invalid_case(
            "beam-invalid-node-off-axis",
            "驗證錯誤 beamNodeOffAxis：梁的節點不在 x 軸上",
            make_model(
                "beam",
                [node(1, 0), node(2, 3, 0.5), node(3, 6)],
                [member(1, 1, 2), member(2, 2, 3)],
                [support(1, "pin"), support(3, "rollerX")],
                [load(2, fy=-20)],
            ),
            ["beamNodeOffAxis"],
        ),
        invalid_case(
            "beam-invalid-overlapping-members",
            "驗證錯誤 overlappingMembers：兩支桿件在 x 軸上的區間重疊 2 m",
            make_model(
                "beam",
                [node(1, 0), node(2, 2), node(3, 4)],
                [member(1, 1, 3), member(2, 2, 3)],
                [support(1, "pin"), support(3, "rollerX")],
                [load(2, fy=-20)],
            ),
            ["overlappingMembers"],
        ),
        invalid_case(
            "beam-invalid-insufficient-restraints",
            "驗證錯誤 insufficientRestraints：梁只有一個 pin（1 個拘束，少於 2）",
            simple_beam([load(2, fy=-20)], supports=[support(1, "pin")]),
            ["insufficientRestraints"],
        ),
        invalid_case(
            "beam-invalid-non-positive-inertia",
            "驗證錯誤 nonPositiveProperty：梁桿件的 I 為 0",
            simple_beam(
                [load(2, fy=-20)],
                members=[member(1, 1, 2), member(2, 2, 3, I=0)],
            ),
            ["nonPositiveProperty"],
        ),
        invalid_case(
            "beam-invalid-roller-y-only",
            "驗證錯誤 noSupports：梁上只有 rollerY，沒有任何有效支承",
            simple_beam(
                [load(2, fy=-20)],
                supports=[support(1, "rollerY"), support(3, "rollerY")],
            ),
            ["noSupports"],
            also=["insufficientRestraints"],
        ),
    ]


# ---------------------------------------------------------------------------
# 輸出
# ---------------------------------------------------------------------------


def build_cases() -> list[dict]:
    """建立並檢核所有案例；任何一項檢核沒過都會丟出 FixtureError。"""
    cases = [
        *truss_ok_cases(),
        *truss_unstable_cases(),
        *truss_invalid_cases(),
        *beam_ok_cases(),
        *beam_unstable_cases(),
        *beam_invalid_cases(),
    ]
    identifiers = [case["id"] for case in cases]
    require(len(set(identifiers)) == len(identifiers), "案例 id 重複")
    for case in cases:
        require(
            CASE_ID_PATTERN.match(case["id"]) is not None,
            f"案例 id「{case['id']}」只能用小寫英文、數字與連字號",
        )
        require(bool(case["title"].strip()), f"{case['id']}：缺少 title")
    require(len(cases) >= MINIMUM_CASE_COUNT, f"案例只有 {len(cases)} 個")
    return cases


def render() -> str:
    """回傳 cases.json 的完整內容（UTF-8 文字、縮排 2、結尾換行；每次結果都相同）。"""
    document = {"version": VERSION, "units": UNITS, "cases": build_cases()}
    return json.dumps(document, ensure_ascii=False, indent=2, allow_nan=False) + "\n"


def main(arguments: list[str] | None = None) -> int:
    arguments = sys.argv[1:] if arguments is None else arguments
    if arguments not in ([], ["--check"]):
        print("用法：generate_fixtures.py [--check]", file=sys.stderr)
        return 2
    try:
        content = render()
    except FixtureError as failure:
        print(f"案例檢核失敗：{failure}", file=sys.stderr)
        return 1

    if arguments == ["--check"]:
        current = OUTPUT_PATH.read_text(encoding="utf-8") if OUTPUT_PATH.exists() else None
        if current != content:
            print(f"{OUTPUT_PATH} 與重新產生的結果不同，請重新執行 generate_fixtures.py", file=sys.stderr)
            return 1
        print(f"{OUTPUT_PATH} 是最新的")
        return 0

    OUTPUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    with open(OUTPUT_PATH, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(content)
    case_count = len(json.loads(content)["cases"])
    print(f"已寫入 {case_count} 個案例到 {OUTPUT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
