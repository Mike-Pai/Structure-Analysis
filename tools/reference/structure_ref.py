#!/usr/bin/env python3
"""結構分析計算核心的 Python 參考解。

依《結構分析計算核心規格 v1》實作 2D 桁架與梁的驗證與直接剛度法求解。
只使用標準函式庫（線性方程組以部分選主元的高斯消去求解），用途是產生
共用測試基準 fixtures/cases.json，以及與 Swift、Java 實作做差分測試。

單位固定：長度 m、力 kN、彎矩 kN·m、E 為 GPa、A 為 cm²、I 為 cm⁴，
位移 m、轉角 rad、應力 MPa。

程式用法::

    import structure_ref
    result = structure_ref.solve(model)      # model 為規格第 4 節形狀的 dict

命令列用法::

    python3 structure_ref.py < model.json
    python3 structure_ref.py model.json

``solve`` 的回傳值：

- ``{"status": "ok", "displacements": [...], "reactions": [...], "members": [...], "warnings": [...]}``
- ``{"status": "invalid", "errors": [code, ...], "issues": [...]}``
- ``{"status": "unstable", "node": id, "dof": "ux" | "uy" | "rz", "warnings": [...]}``
- ``{"status": "numerical", "warnings": [...]}``（輸出出現非有限數）
"""

from __future__ import annotations

import json
import math
import sys
from typing import NamedTuple

# 規格第 2 節的預設斷面性質。
DEFAULT_E = 200.0
DEFAULT_A = 10.0
DEFAULT_I = 1000.0

# 幾何判定（零長度、節點重合、梁節點偏離軸線、桿件重疊）共用的長度容許值，單位 m。
LENGTH_TOLERANCE = 1e-9
# 奇異判定：|主元| ≤ PIVOT_TOLERANCE × |該欄原始的對角元素| 視為不穩定。
# 以各欄自己的對角元素為基準：和整個矩陣的最大值比，會把極短的梁段接長梁段誤判為不穩定。
PIVOT_TOLERANCE = 1e-9
# 輸出時絕對值小於此值的數一律寫成 0.0。
ZERO_TOLERANCE = 1e-12

KINDS = ("truss", "beam")
SUPPORT_TYPES = ("pin", "rollerX", "rollerY", "fixed")

# 各 kind 每個節點實際使用的兩個自由度，順序即全域編號順序。
DOF_NAMES = {
    "truss": ("ux", "uy"),
    "beam": ("uy", "rz"),
}

# 各 kind 下每種支承實際拘束的自由度。
RESTRAINED_DOFS = {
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

# 受拘束自由度數的下限。
MINIMUM_RESTRAINTS = {"truss": 3, "beam": 2}


class ModelFormatError(ValueError):
    """輸入資料的形狀無法解讀（缺欄位、型別不對、未知的 kind 或支承型式）。

    這不屬於規格第 5 節的驗證錯誤；驗證錯誤是以 ``status: "invalid"`` 回報。
    """


class Node(NamedTuple):
    id: int
    x: float
    y: float


class Member(NamedTuple):
    id: int
    start: int
    end: int
    e: float
    a: float
    i: float


class Support(NamedTuple):
    node: int
    type: str


class Load(NamedTuple):
    node: int
    fx: float
    fy: float
    m: float


class Model(NamedTuple):
    kind: str
    nodes: list
    members: list
    supports: list
    loads: list


class _SingularMatrix(Exception):
    """消去過程遇到過小的主元；``column`` 是該主元欄在 K_ff 中的位置。"""

    def __init__(self, column: int):
        super().__init__(column)
        self.column = column


# ---------------------------------------------------------------------------
# 讀入
# ---------------------------------------------------------------------------


def _array(raw: dict, key: str) -> list:
    value = raw.get(key, [])
    if not isinstance(value, list):
        raise ModelFormatError(f"「{key}」必須是陣列")
    for item in value:
        if not isinstance(item, dict):
            raise ModelFormatError(f"「{key}」的每個元素都必須是物件")
    return value


def _number(item: dict, key: str, default: float | None = None) -> float:
    if key not in item:
        if default is None:
            raise ModelFormatError(f"缺少必要欄位「{key}」")
        return default
    value = item[key]
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        raise ModelFormatError(f"欄位「{key}」必須是數字")
    try:
        return float(value)
    except OverflowError:
        return math.inf if value > 0 else -math.inf


def _identifier(item: dict, key: str) -> int:
    if key not in item:
        raise ModelFormatError(f"缺少必要欄位「{key}」")
    value = item[key]
    if isinstance(value, bool):
        raise ModelFormatError(f"欄位「{key}」必須是整數")
    if isinstance(value, int):
        return value
    if isinstance(value, float) and value.is_integer():
        return int(value)
    raise ModelFormatError(f"欄位「{key}」必須是整數")


def parse_model(raw: dict) -> Model:
    """把規格第 4 節形狀的 dict 轉成內部資料結構。

    缺少的 E、A、I 用預設值，缺少的載重分量用 0；同一節點的多筆載重在這裡相加。
    """
    if not isinstance(raw, dict):
        raise ModelFormatError("模型必須是 JSON 物件")
    kind = raw.get("kind")
    if kind not in KINDS:
        raise ModelFormatError("「kind」必須是 \"truss\" 或 \"beam\"")

    nodes = [
        Node(_identifier(item, "id"), _number(item, "x"), _number(item, "y"))
        for item in _array(raw, "nodes")
    ]
    members = [
        Member(
            _identifier(item, "id"),
            _identifier(item, "start"),
            _identifier(item, "end"),
            _number(item, "E", DEFAULT_E),
            _number(item, "A", DEFAULT_A),
            _number(item, "I", DEFAULT_I),
        )
        for item in _array(raw, "members")
    ]

    supports = []
    for item in _array(raw, "supports"):
        support_type = item.get("type")
        if support_type not in SUPPORT_TYPES:
            raise ModelFormatError("支承的「type」必須是 pin、rollerX、rollerY 或 fixed")
        supports.append(Support(_identifier(item, "node"), support_type))

    # 同一節點的多筆載重相加，保留第一次出現的順序。
    merged: dict[int, list[float]] = {}
    for item in _array(raw, "loads"):
        node_id = _identifier(item, "node")
        entry = merged.setdefault(node_id, [0.0, 0.0, 0.0])
        entry[0] += _number(item, "fx", 0.0)
        entry[1] += _number(item, "fy", 0.0)
        entry[2] += _number(item, "m", 0.0)
    loads = [Load(node_id, *entry) for node_id, entry in merged.items()]

    return Model(kind, nodes, members, supports, loads)


# ---------------------------------------------------------------------------
# 驗證
# ---------------------------------------------------------------------------


def _issue(severity: str, code: str, nodes=(), members=()) -> dict:
    issue = {"severity": severity, "code": code}
    if nodes:
        issue["nodes"] = list(nodes)
    if members:
        issue["members"] = list(members)
    return issue


def _duplicates(identifiers) -> list:
    """回傳出現超過一次的 id，依第二次出現的先後排列，每個 id 只列一次。"""
    seen = set()
    repeated = []
    for identifier in identifiers:
        if identifier in seen and identifier not in repeated:
            repeated.append(identifier)
        seen.add(identifier)
    return repeated


def _connected_node_ids(model: Model) -> set:
    return {end for member in model.members for end in (member.start, member.end)}


def _effective_load(kind: str, load: Load) -> tuple[float, float]:
    """該 kind 實際使用的兩個載重分量，順序與 DOF_NAMES 相同。"""
    if kind == "truss":
        return (load.fx, load.fy)
    return (load.fy, load.m)


def validate_model(model: Model) -> list[dict]:
    """規格第 5 節的驗證；回傳 issue 清單（先 error 後 warning，各依規格表格順序）。

    每一條規則各自獨立判斷：條件成立就回報，不因為已經有別的錯誤而略過。
    """
    kind = model.kind
    issues: list[dict] = []

    def error(code: str, nodes=(), members=()) -> None:
        issues.append(_issue("error", code, nodes, members))

    def warning(code: str, nodes=(), members=()) -> None:
        issues.append(_issue("warning", code, nodes, members))

    if not model.nodes:
        error("noNodes")
    if not model.members:
        error("noMembers")

    for node_id in _duplicates(node.id for node in model.nodes):
        error("duplicateNodeID", nodes=[node_id])
    for member_id in _duplicates(member.id for member in model.members):
        error("duplicateMemberID", members=[member_id])

    # id 重複時以第一次出現的座標為準（模型反正已經無效）。
    coordinates: dict[int, tuple[float, float]] = {}
    for node in model.nodes:
        coordinates.setdefault(node.id, (node.x, node.y))

    for member in model.members:
        missing = []
        for end in (member.start, member.end):
            if end not in coordinates and end not in missing:
                missing.append(end)
        if missing:
            error("missingNode", nodes=missing, members=[member.id])
    for support in model.supports:
        if support.node not in coordinates:
            error("missingNode", nodes=[support.node])
    for load in model.loads:
        if load.node not in coordinates:
            error("missingNode", nodes=[load.node])

    for member in model.members:
        if member.start == member.end:
            error("zeroLengthMember", members=[member.id])
        elif member.start in coordinates and member.end in coordinates:
            (x1, y1), (x2, y2) = coordinates[member.start], coordinates[member.end]
            if math.hypot(x2 - x1, y2 - y1) < LENGTH_TOLERANCE:
                error("zeroLengthMember", members=[member.id])

    first_member_by_pair: dict[tuple[int, int], int] = {}
    for member in model.members:
        pair = (min(member.start, member.end), max(member.start, member.end))
        if pair in first_member_by_pair:
            error("duplicateMember", members=[first_member_by_pair[pair], member.id])
        else:
            first_member_by_pair[pair] = member.id

    for position, first in enumerate(model.nodes):
        for second in model.nodes[position + 1:]:
            if first.id == second.id:
                continue
            if math.hypot(second.x - first.x, second.y - first.y) < LENGTH_TOLERANCE:
                error("coincidentNodes", nodes=[first.id, second.id])

    # 「≤ 0」只看該 kind 實際使用的兩個性質；「不是有限數」則 E、A、I 三個都檢查。
    for member in model.members:
        relevant = (member.e, member.a) if kind == "truss" else (member.e, member.i)
        all_finite = all(math.isfinite(value) for value in (member.e, member.a, member.i))
        if not all_finite or any(value <= 0 for value in relevant):
            error("nonPositiveProperty", members=[member.id])

    for node in model.nodes:
        if not (math.isfinite(node.x) and math.isfinite(node.y)):
            error("nonFiniteValue", nodes=[node.id])
    for load in model.loads:
        if not all(math.isfinite(value) for value in (load.fx, load.fy, load.m)):
            error("nonFiniteValue", nodes=[load.node])

    for node_id in _duplicates(support.node for support in model.supports):
        error("duplicateSupport", nodes=[node_id])

    # 只計算「有連到桿件的節點」上、且對該 kind 有效的拘束。
    connected = _connected_node_ids(model)
    restrained: set[tuple[int, str]] = set()
    effective_supports = 0
    for support in model.supports:
        if support.node in coordinates and support.node in connected:
            dofs = RESTRAINED_DOFS[kind][support.type]
            if dofs:
                effective_supports += 1
            restrained.update((support.node, dof) for dof in dofs)
    if effective_supports == 0:
        error("noSupports")

    if kind == "beam":
        for node in model.nodes:
            if abs(node.y) > LENGTH_TOLERANCE:
                error("beamNodeOffAxis", nodes=[node.id])
        spans = []
        for member in model.members:
            if member.start in coordinates and member.end in coordinates:
                x1, x2 = coordinates[member.start][0], coordinates[member.end][0]
                spans.append((member.id, min(x1, x2), max(x1, x2)))
        for position, (first_id, first_low, first_high) in enumerate(spans):
            for second_id, second_low, second_high in spans[position + 1:]:
                overlap = min(first_high, second_high) - max(first_low, second_low)
                if overlap > LENGTH_TOLERANCE:
                    error("overlappingMembers", members=[first_id, second_id])

    if len(restrained) < MINIMUM_RESTRAINTS[kind]:
        error("insufficientRestraints")

    reported = set()
    for node in model.nodes:
        if node.id not in connected and node.id not in reported:
            warning("unconnectedNode", nodes=[node.id])
            reported.add(node.id)

    # 只看真正會進入載重向量的分量：未連接節點上的載重、桁架的 m、梁的 fx 都不算。
    has_load = any(
        load.node in coordinates
        and load.node in connected
        and any(value != 0 for value in _effective_load(kind, load))
        for load in model.loads
    )
    if not has_load:
        warning("noLoads")

    if kind == "beam":
        for support in model.supports:
            if support.type == "rollerY":
                warning("ineffectiveSupport", nodes=[support.node])

    errors = [issue for issue in issues if issue["severity"] == "error"]
    warnings = [issue for issue in issues if issue["severity"] == "warning"]
    return errors + warnings


def validate(model: dict) -> list[dict]:
    """驗證規格第 4 節形狀的 dict，回傳 issue 清單（含 severity、code、相關 id）。"""
    return validate_model(parse_model(model))


# ---------------------------------------------------------------------------
# 求解
# ---------------------------------------------------------------------------


def _solve_linear(matrix: list[list[float]], rhs: list[float]) -> list[float]:
    """以部分選主元的高斯消去解 ``matrix · x = rhs``（就地修改傳入的陣列）。

    主元絕對值不大於 PIVOT_TOLERANCE × |該欄原始的對角元素| 時丟出 _SingularMatrix。
    0×0 的系統回傳空清單。
    """
    size = len(rhs)
    if size == 0:
        return []
    thresholds = [PIVOT_TOLERANCE * abs(matrix[k][k]) for k in range(size)]

    for column in range(size):
        pivot_row = column
        for row in range(column + 1, size):
            if abs(matrix[row][column]) > abs(matrix[pivot_row][column]):
                pivot_row = row
        pivot = matrix[pivot_row][column]
        # 寫成「not >」讓 NaN 也被歸為奇異。
        if not abs(pivot) > thresholds[column]:
            raise _SingularMatrix(column)
        if pivot_row != column:
            matrix[column], matrix[pivot_row] = matrix[pivot_row], matrix[column]
            rhs[column], rhs[pivot_row] = rhs[pivot_row], rhs[column]
        pivot_values = matrix[column]
        for row in range(column + 1, size):
            factor = matrix[row][column] / pivot
            if factor == 0.0:
                continue
            row_values = matrix[row]
            for k in range(column, size):
                row_values[k] -= factor * pivot_values[k]
            rhs[row] -= factor * rhs[column]

    solution = [0.0] * size
    for row in range(size - 1, -1, -1):
        total = rhs[row]
        row_values = matrix[row]
        for k in range(row + 1, size):
            total -= row_values[k] * solution[k]
        solution[row] = total / row_values[row]
    return solution


def _clean(value: float) -> float:
    """絕對值小於 ZERO_TOLERANCE 的數輸出為 0.0（同時消掉 -0.0）。"""
    return 0.0 if abs(value) < ZERO_TOLERANCE else value


def _public_warnings(issues: list[dict]) -> list[dict]:
    """把 warning 轉成結果裡的形狀（拿掉 severity）。"""
    warnings = []
    for issue in issues:
        if issue["severity"] == "warning":
            warnings.append({key: value for key, value in issue.items() if key != "severity"})
    return warnings


def _truss_element(member: Member, start: Node, end: Node):
    """桁架元素：回傳 (長度, 元素剛度矩陣, 軸力列向量)；軸力 = 列向量 · 元素位移。"""
    dx, dy = end.x - start.x, end.y - start.y
    length = math.hypot(dx, dy)
    c, s = dx / length, dy / length
    k = member.e * member.a * 100.0 / length
    stiffness = [
        [k * c * c, k * c * s, -k * c * c, -k * c * s],
        [k * c * s, k * s * s, -k * c * s, -k * s * s],
        [-k * c * c, -k * c * s, k * c * c, k * c * s],
        [-k * c * s, -k * s * s, k * c * s, k * s * s],
    ]
    axial_row = [-k * c, -k * s, k * c, k * s]
    return length, stiffness, axial_row


def _beam_element(member: Member, left: Node, right: Node):
    """梁元素（自由度 [v左, θ左, v右, θ右]）：回傳 (長度, 元素剛度矩陣)。

    長度取兩端座標的距離，與驗證 zeroLengthMember 用的量相同，所以通過驗證後一定大於 0；
    節點的 |y| 不超過 1e-9，這與 x 座標差的差別遠小於倍精度的解析度。
    """
    length = math.hypot(right.x - left.x, right.y - left.y)
    factor = member.e * member.i * 0.01 / (length * length * length)
    l1, l2 = length, length * length
    stiffness = [
        [12.0 * factor, 6.0 * l1 * factor, -12.0 * factor, 6.0 * l1 * factor],
        [6.0 * l1 * factor, 4.0 * l2 * factor, -6.0 * l1 * factor, 2.0 * l2 * factor],
        [-12.0 * factor, -6.0 * l1 * factor, 12.0 * factor, -6.0 * l1 * factor],
        [6.0 * l1 * factor, 2.0 * l2 * factor, -6.0 * l1 * factor, 4.0 * l2 * factor],
    ]
    return length, stiffness


def solve_model(model: Model) -> dict:
    """驗證並求解；回傳值的形狀見模組說明。"""
    issues = validate_model(model)
    error_codes = []
    for issue in issues:
        if issue["severity"] == "error" and issue["code"] not in error_codes:
            error_codes.append(issue["code"])
    if error_codes:
        return {"status": "invalid", "errors": error_codes, "issues": issues}
    warnings = _public_warnings(issues)

    kind = model.kind
    dof_names = DOF_NAMES[kind]
    connected = _connected_node_ids(model)

    # 只對有連到桿件的節點編自由度，順序依 nodes 陣列；每個節點兩個自由度。
    active = [node for node in model.nodes if node.id in connected]
    position = {node.id: index for index, node in enumerate(active)}
    node_by_id = {node.id: node for node in active}
    size = 2 * len(active)

    stiffness = [[0.0] * size for _ in range(size)]
    force = [0.0] * size

    # 每支桿件記下 (桿件, 全域自由度, 長度, 元素剛度, 軸力列向量)，求桿件結果時再用。
    elements = []
    for member in model.members:
        start, end = node_by_id[member.start], node_by_id[member.end]
        if kind == "truss":
            length, local, axial_row = _truss_element(member, start, end)
            first, second = start, end
        else:
            # 梁元素一律以 x 較小的節點為左端，與 start/end 的先後無關。
            first, second = (start, end) if start.x <= end.x else (end, start)
            length, local = _beam_element(member, first, second)
            axial_row = None
        i, j = position[first.id], position[second.id]
        dofs = [2 * i, 2 * i + 1, 2 * j, 2 * j + 1]
        for a in range(4):
            for b in range(4):
                stiffness[dofs[a]][dofs[b]] += local[a][b]
        elements.append((member, dofs, length, local, axial_row))

    for load in model.loads:
        if load.node in position:
            base = 2 * position[load.node]
            first_component, second_component = _effective_load(kind, load)
            force[base] += first_component
            force[base + 1] += second_component

    restrained = [False] * size
    supported_ids = set()
    for support in model.supports:
        if support.node in position:
            supported_ids.add(support.node)
            for dof in RESTRAINED_DOFS[kind][support.type]:
                restrained[2 * position[support.node] + dof_names.index(dof)] = True

    free = [dof for dof in range(size) if not restrained[dof]]
    reduced = [[stiffness[row][column] for column in free] for row in free]
    reduced_force = [force[dof] for dof in free]
    try:
        free_displacements = _solve_linear(reduced, reduced_force)
    except _SingularMatrix as singular:
        dof = free[singular.column]
        return {
            "status": "unstable",
            "node": active[dof // 2].id,
            "dof": dof_names[dof % 2],
            "warnings": warnings,
        }

    displacement = [0.0] * size
    for dof, value in zip(free, free_displacements):
        displacement[dof] = value

    def reaction(dof: int) -> float:
        # R = K·D − F；受拘束自由度的位移為 0，所以只有自由自由度有貢獻。
        if not restrained[dof]:
            return 0.0
        row = stiffness[dof]
        return sum(row[column] * displacement[column] for column in free) - force[dof]

    displacements_out = []
    reactions_out = []
    for index, node in enumerate(active):
        first_value, second_value = displacement[2 * index], displacement[2 * index + 1]
        if kind == "truss":
            ux, uy, rz = first_value, second_value, 0.0
        else:
            ux, uy, rz = 0.0, first_value, second_value
        displacements_out.append(
            {"node": node.id, "ux": _clean(ux), "uy": _clean(uy), "rz": _clean(rz)}
        )
        if node.id in supported_ids:
            first_reaction, second_reaction = reaction(2 * index), reaction(2 * index + 1)
            if kind == "truss":
                rx, ry, mz = first_reaction, second_reaction, 0.0
            else:
                rx, ry, mz = 0.0, first_reaction, second_reaction
            reactions_out.append(
                {"node": node.id, "rx": _clean(rx), "ry": _clean(ry), "mz": _clean(mz)}
            )

    members_out = []
    for member, dofs, length, local, axial_row in elements:
        local_displacement = [displacement[dof] for dof in dofs]
        axial = stress = 0.0
        shear_start = moment_start = shear_end = moment_end = 0.0
        if kind == "truss":
            axial = sum(axial_row[k] * local_displacement[k] for k in range(4))
            stress = axial * 10.0 / member.a
        else:
            # 節點對元素的端力 [Fyi, Mi, Fyj, Mj] = k·d，再換成教科書的剪力、彎矩符號。
            end_forces = [
                sum(local[row][k] * local_displacement[k] for k in range(4)) for row in range(4)
            ]
            shear_start = end_forces[0]
            moment_start = -end_forces[1]
            shear_end = -end_forces[2]
            moment_end = end_forces[3]
        members_out.append(
            {
                "member": member.id,
                "length": _clean(length),
                "axial": _clean(axial),
                "stress": _clean(stress),
                "shearStart": _clean(shear_start),
                "momentStart": _clean(moment_start),
                "shearEnd": _clean(shear_end),
                "momentEnd": _clean(moment_end),
            }
        )

    for group in (displacements_out, reactions_out, members_out):
        for entry in group:
            for key, value in entry.items():
                if key not in ("node", "member") and not math.isfinite(value):
                    return {"status": "numerical", "warnings": warnings}

    return {
        "status": "ok",
        "displacements": displacements_out,
        "reactions": reactions_out,
        "members": members_out,
        "warnings": warnings,
    }


def solve(model: dict) -> dict:
    """驗證並求解規格第 4 節形狀的模型。

    回傳 dict 的 ``status`` 為 ``"ok"``、``"invalid"``、``"unstable"`` 或 ``"numerical"``；
    ``ok`` 時含規格第 7 節的 ``displacements``、``reactions``、``members``、``warnings``，
    ``invalid`` 時含 ``errors``（不重複的錯誤代碼清單）與 ``issues``（完整的 issue 清單）。
    資料形狀無法解讀時丟出 ModelFormatError。
    """
    return solve_model(parse_model(model))


# ---------------------------------------------------------------------------
# 命令列
# ---------------------------------------------------------------------------


def main(arguments: list[str] | None = None) -> int:
    """從標準輸入或指定檔案讀模型 JSON，把結果 JSON 印到標準輸出。

    結束代碼：0 表示已輸出結果（不論 status）；2 表示輸入無法解讀。
    """
    arguments = sys.argv[1:] if arguments is None else arguments
    if len(arguments) > 1:
        print("用法：structure_ref.py [model.json]（省略檔名時從標準輸入讀取）", file=sys.stderr)
        return 2
    try:
        if arguments:
            with open(arguments[0], encoding="utf-8") as handle:
                text = handle.read()
        else:
            text = sys.stdin.read()
        model = json.loads(text)
        result = solve(model)
    except (OSError, json.JSONDecodeError, ModelFormatError) as failure:
        print(f"無法讀取模型：{failure}", file=sys.stderr)
        return 2
    json.dump(result, sys.stdout, ensure_ascii=False, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
