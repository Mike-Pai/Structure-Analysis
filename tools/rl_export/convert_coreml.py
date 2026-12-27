#!/usr/bin/env python3
"""把泛化網路的 policy 轉成 Core ML，並和 PyTorch 的輸出比對。

先用 make_reference.py 產生 ``out/reference.npz``，再用裝了 coremltools 的 Python 執行::

    python tools/rl_export/convert_coreml.py --weights <RL 專案>/scale_study/results/multi/models/MULTI_old_seed1.pt

做三件事：

1. 把權重載入 ``PolicyNet``。它和 RL 專案 gnn.py 的 TrussGNN 是同一個網路、參數名稱相同，差別只有：
   - 只留 policy 的輸出頭（Q 值的頭 App 用不到）。
   - 「查桿件兩端的節點」「把訊息加總到節點」改用矩陣相乘（inc_s、inc_t 是 桿件 × 節點 的 0/1 矩陣），
     不用 index_select / index_add_。這樣格點是輸入而不是寫死在網路裡，Core ML 也都轉得過去。
   - 一次只算一個狀態（沒有 batch 那一維）。
   先在 PyTorch 裡確認它和 reference.npz 的 logit 相同。
2. 轉成 Core ML（ML Program、float32、節點數和候選桿件數可變），存成
   ``ios/StructureAnalysis/AutoDesign/TrussPolicy.mlpackage``。
3. 用 Core ML 把 reference.npz 的每一個狀態再算一次，和 PyTorch 比：logit 的最大差、
   合法桿件裡 logit 最大的那一根是不是同一根。結果寫到 ``out/comparison.json``。
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

import numpy as np
import torch
from torch import nn

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
PACKAGE = REPO / "ios" / "StructureAnalysis" / "AutoDesign" / "TrussPolicy.mlpackage"
SPECS = "ABCDEFGH"
NODE_IN, EDGE_IN, GLOB_IN = 7, 7, 4      # 節點：6 個固定特徵 + 有沒有接到桿件；桿件：5 個固定特徵 + 放了沒 + 被擋住
MAX_NODES, MAX_EDGES = 256, 1024         # 可變大小的上限（21×9 是 189 個節點、668 根）


def mlp(sizes: list[int]) -> nn.Sequential:
    layers: list[nn.Module] = []
    for k in range(len(sizes) - 1):
        layers.append(nn.Linear(sizes[k], sizes[k + 1]))
        if k < len(sizes) - 2:
            layers.append(nn.ReLU())
    return nn.Sequential(*layers)


class PolicyNet(nn.Module):
    """TrussGNN 的 policy 部分（見檔案開頭）。參數名稱和 gnn.py 相同，所以可以直接載入存下來的權重"""

    def __init__(self, hidden: int = 32, layers: int = 3):
        super().__init__()
        d = hidden
        self.node_in = mlp([NODE_IN, d, d])
        self.edge_in = mlp([EDGE_IN, d, d])
        self.glob_in = mlp([GLOB_IN, d, d])
        lin = lambda a, b, bias=False: nn.Linear(a, b, bias=bias)  # noqa: E731
        self.w_s = nn.ModuleList(lin(d, d) for _ in range(layers))
        self.w_t = nn.ModuleList(lin(d, d) for _ in range(layers))
        self.w_e = nn.ModuleList(lin(d, d, True) for _ in range(layers))
        self.w_r = nn.ModuleList(lin(2, d) for _ in range(layers))
        self.w_g = nn.ModuleList(lin(d, d) for _ in range(layers))
        self.upd = nn.ModuleList(mlp([3 * d, d, d]) for _ in range(layers))
        self.w_u = nn.ModuleList(lin(d, d, True) for _ in range(layers))
        self.glob = nn.ModuleList(mlp([4 * d, d, d]) for _ in range(layers))
        self.p_e, self.p_h, self.p_g = lin(d, d, True), lin(d, d), lin(d, d)
        self.p_out = nn.Linear(d, 1)

    def forward(self, node, edge, rel, inc_s, inc_t, glob):
        """node (N, 7)、edge (E, 7)、rel (E, 2)、inc_s / inc_t (E, N)、glob (1, 4) → logit (E,)"""
        h, e, g = self.node_in(node), self.edge_in(edge), self.glob_in(glob)
        inc_s_t, inc_t_t = inc_s.transpose(0, 1), inc_t.transpose(0, 1)
        for k in range(len(self.upd)):
            ps, pt = self.w_s[k](h), self.w_t[k](h)
            base = self.w_e[k](e) + self.w_g[k](g)
            r = self.w_r[k](rel)
            m_st = torch.relu(inc_s @ ps + inc_t @ pt + base + r)
            m_ts = torch.relu(inc_t @ ps + inc_s @ pt + base - r)
            agg = inc_t_t @ m_st + inc_s_t @ m_ts
            h = h + self.upd[k](torch.cat([h, agg, torch.zeros_like(h) + g], dim=-1))
            e = e + torch.relu(self.w_u[k](m_st + m_ts))
            pooled = torch.cat([g, h.mean(0, keepdim=True), h.max(0, keepdim=True).values, e.mean(0, keepdim=True)], dim=-1)
            g = g + self.glob[k](pooled)
        ph = self.p_h(h)
        hid = torch.relu(self.p_e(e) + inc_s @ ph + inc_t @ ph + self.p_g(g))
        return self.p_out(hid).squeeze(-1)


class Graph:
    """一種格點在 reference.npz 裡的資料，整理成 PolicyNet 的輸入"""

    def __init__(self, ref, name: str):
        self.name = name
        self.node_feat = ref[f"{name}_node_feat"].astype(np.float32)
        self.edge_feat = ref[f"{name}_edge_feat"].astype(np.float32)
        self.rel = ref[f"{name}_rel"].astype(np.float32)
        self.src, self.dst = ref[f"{name}_src"], ref[f"{name}_dst"]
        self.partner = ref[f"{name}_partner"]
        self.used, self.glob = ref[f"{name}_used"], ref[f"{name}_glob"]
        self.logit, self.best = ref[f"{name}_logit"], ref[f"{name}_best"]
        n, e = len(self.node_feat), len(self.edge_feat)
        rows = np.arange(e)
        self.inc_s = np.zeros((e, n), dtype=np.float32)
        self.inc_t = np.zeros((e, n), dtype=np.float32)
        self.inc_s[rows, self.src] = 1.0
        self.inc_t[rows, self.dst] = 1.0

    def blocked(self, used: np.ndarray) -> np.ndarray:
        return np.where(self.partner >= 0, used[np.clip(self.partner, 0, None)], 0.0).astype(np.float32)

    def inputs(self, k: int) -> dict[str, np.ndarray]:
        used = self.used[k]
        touched = np.minimum(self.inc_s.T @ used + self.inc_t.T @ used, 1.0).astype(np.float32)
        node = np.concatenate([self.node_feat, touched[:, None]], axis=1)
        edge = np.concatenate([self.edge_feat, used[:, None], self.blocked(used)[:, None]], axis=1)
        return {"node": node, "edge": edge, "rel": self.rel, "inc_s": self.inc_s, "inc_t": self.inc_t,
                "glob": self.glob[k][None, :]}

    def legal(self, k: int) -> np.ndarray:
        return (self.used[k] < 0.5) & (self.blocked(self.used[k]) < 0.5)


def compare(graphs: list[Graph], predict) -> dict:
    """predict(inputs) → logit。回傳每種格點和 PyTorch 原本輸出的比對結果"""
    rows = {}
    for graph in graphs:
        worst, same = 0.0, 0
        for k in range(len(graph.used)):
            out = np.asarray(predict(graph.inputs(k)), dtype=np.float64).reshape(-1)
            worst = max(worst, float(np.abs(out - graph.logit[k]).max()))
            choice = int(np.where(graph.legal(k), out, -np.inf).argmax())
            same += int(choice == int(graph.best[k]))
        rows[graph.name] = {"states": len(graph.used), "maxAbsDiff": worst, "sameChoice": same}
    return rows


def show(title: str, rows: dict) -> None:
    states = sum(r["states"] for r in rows.values())
    same = sum(r["sameChoice"] for r in rows.values())
    worst = max(r["maxAbsDiff"] for r in rows.values())
    print(f"{title}: {states} states, same member chosen in {same}, largest |logit difference| {worst:.3g}")
    for name, r in rows.items():
        print(f"   {name}: {r['states']:>4} states, same choice {r['sameChoice']:>4}, max diff {r['maxAbsDiff']:.3g}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--weights", required=True, type=Path, help="MULTI_old_seed1.pt")
    args = parser.parse_args()
    reference = HERE / "out" / "reference.npz"
    if not reference.exists():
        sys.exit("out/reference.npz 不存在：先執行 make_reference.py")
    ref = np.load(reference)
    graphs = [Graph(ref, name) for name in SPECS]
    fixture = json.loads((REPO / "fixtures" / "auto_design.json").read_text(encoding="utf-8"))["model"]

    state = torch.load(args.weights, map_location="cpu")
    net = PolicyNet(fixture["hidden"], fixture["layers"])
    unused = sorted(set(state) - set(net.state_dict()))
    assert all(key.startswith("q_") for key in unused), f"unexpected parameters: {unused}"
    net.load_state_dict({k: v for k, v in state.items() if not k.startswith("q_")}, strict=True)
    net.eval().requires_grad_(False)

    def torch_predict(inputs):
        with torch.no_grad():
            return net(*(torch.from_numpy(inputs[k]) for k in ("node", "edge", "rel", "inc_s", "inc_t", "glob"))).numpy()

    in_torch = compare(graphs, torch_predict)
    show("PolicyNet (PyTorch) vs the original TrussGNN", in_torch)

    import coremltools as ct  # noqa: PLC0415

    example = graphs[0].inputs(0)
    order = ("node", "edge", "rel", "inc_s", "inc_t", "glob")
    traced = torch.jit.trace(net, tuple(torch.from_numpy(example[k]) for k in order))
    nodes = ct.RangeDim(lower_bound=2, upper_bound=MAX_NODES, default=example["node"].shape[0])
    edges = ct.RangeDim(lower_bound=1, upper_bound=MAX_EDGES, default=example["edge"].shape[0])
    shapes = {"node": (nodes, NODE_IN), "edge": (edges, EDGE_IN), "rel": (edges, 2), "inc_s": (edges, nodes),
              "inc_t": (edges, nodes), "glob": (1, GLOB_IN)}
    model = ct.convert(
        traced,
        inputs=[ct.TensorType(name=k, shape=shapes[k], dtype=np.float32) for k in order],
        outputs=[ct.TensorType(name="logit", dtype=np.float32)],
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT32,
        compute_units=ct.ComputeUnit.CPU_ONLY,
    )
    model.author = "Structure Analysis (tools/rl_export)"
    model.short_description = (
        "Truss bridge policy (GNN + discrete SAC). One logit per candidate member; "
        f"weights: {fixture['name']}, trained on grids {', '.join(fixture['train'])}."
    )
    model.version = "1"
    model.user_defined_metadata["weights"] = fixture["name"]
    model.user_defined_metadata["weights_sha256"] = fixture["sha256"]
    for name, text in {
        "node": "(nodes, 7): x/span, y/height, pin, roller, loaded, deck, touched",
        "edge": "(members, 7): horizontal, vertical, diag up, diag down, length, used, blocked",
        "rel": "(members, 2): vector from the first end to the second, in cells",
        "inc_s": "(members, nodes): 1 where the node is the member's first end",
        "inc_t": "(members, nodes): 1 where the node is the member's second end",
        "glob": "(1, 4): mechanisms / empty-grid mechanisms, max utilization - 1, deflection / limit - 1, used / members",
    }.items():
        model.input_description[name] = text
    model.output_description["logit"] = "(members,): policy logit of every candidate member"
    if PACKAGE.exists():
        shutil.rmtree(PACKAGE)
    PACKAGE.parent.mkdir(parents=True, exist_ok=True)
    model.save(str(PACKAGE))

    loaded = ct.models.MLModel(str(PACKAGE), compute_units=ct.ComputeUnit.CPU_ONLY)
    in_coreml = compare(graphs, lambda inputs: loaded.predict(inputs)["logit"])
    show("Core ML vs the original TrussGNN", in_coreml)

    report = {"weights": fixture["name"], "sha256": fixture["sha256"], "torch": torch.__version__,
              "coremltools": ct.__version__, "policyNetVsOriginal": in_torch, "coreMLVsOriginal": in_coreml}
    (HERE / "out" / "comparison.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    size = sum(f.stat().st_size for f in PACKAGE.rglob("*") if f.is_file())
    print(f"saved {PACKAGE.relative_to(REPO)} ({size / 1024:.0f} KB); comparison in tools/rl_export/out/comparison.json")


if __name__ == "__main__":
    main()
