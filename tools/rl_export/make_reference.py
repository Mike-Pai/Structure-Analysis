#!/usr/bin/env python3
"""用 RL 專案原本的程式（PyTorch）產生「自動蓋橋」的比對基準。

這支程式要用 RL 專案自己的 Python 環境執行，而且只讀 RL 專案、不改它::

    <RL 專案>/.venv/bin/python tools/rl_export/make_reference.py --rl <RL 專案>

它載入泛化網路（預設 MULTI_old_seed1），在網路學過或考過的八種格點（A～H）上各做三件事：

1. 照原本的做法蓋一座橋：每一步選機率最大的合法桿件，橋第一次合格就結束。
2. 另外隨機蓋兩座橋：每一步從合法的桿件裡隨機選一根。這些橋會經過不穩定、應力超限、
   撓度超限等各種狀態，用來核對 Swift 的蓋橋環境（機構數、利用率、撓度比）。
3. 記下每一步網路輸出的 logit，用來核對轉成 Core ML 之後的輸出。

輸出兩個檔案：

- ``fixtures/auto_design.json``：Swift 測試用的基準（進版本庫）。每種格點有候選桿件的順序、
  三座橋每一步的動作與狀態，以及幾個狀態的完整 logit。
- ``tools/rl_export/out/reference.npz``：轉換程式 convert_coreml.py 用的完整資料
  （每一個狀態的完整 logit；不進版本庫）。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import platform
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
SPECS = "ABCDEFGH"
RANDOM_ROLLOUTS = 2
LOGIT_SAMPLES = 4


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--rl", required=True, type=Path, help="RL 專案的資料夾")
    parser.add_argument("--model", default="MULTI_old_seed1", help="scale_study/results/multi/runs 裡的名稱")
    args = parser.parse_args()

    rl = args.rl.resolve()
    sys.path.insert(0, str(rl / "scale_study"))
    import torch  # noqa: PLC0415
    import multi  # noqa: PLC0415  (RL 專案)
    import specs as rl_specs  # noqa: PLC0415  (RL 專案)
    from sac import DiscreteSAC  # noqa: PLC0415  (RL 專案)

    run_path = rl / "scale_study" / "results" / "multi" / "runs" / f"{args.model}.json"
    weights_path = run_path.parent.parent / "models" / f"{args.model}.pt"
    data, cfg, net, graphs = multi.load_run(run_path)
    for key in ("abs_coords", "abs_glob", "load_input"):
        if cfg[key]:
            sys.exit(f"{args.model} 用了 {key}，這支程式和 App 只支援原本的 state")

    def play(name: str, rng: np.random.Generator | None) -> dict:
        """蓋一座橋。rng 是 None：每一步選機率最大的；否則從合法的桿件裡隨機選"""
        task = multi.Task(rl_specs.get_spec(name), cfg)
        graphs[name].put(net)
        env = task.env.env
        used, glob = task.reset()
        steps, globs, done, info = [], [glob.tolist()], False, {}
        while not done:
            u = torch.from_numpy(used.astype(np.float32)).unsqueeze(0)
            g = torch.from_numpy(glob).unsqueeze(0)
            with torch.no_grad():
                logit, _ = net(u, g)
                p = DiscreteSAC.policy(net, u, g)[0]
            legal = task.env.legal()
            logit = logit[0].numpy().astype(np.float32)
            best = int(p.argmax(-1))
            # App 直接在合法的桿件裡取 logit 最大的，不另外算機率：確認兩種做法選到同一根
            masked = np.where(legal, logit, -np.inf)
            assert int(masked.argmax()) == best, f"{name}: argmax of logits differs from argmax of probabilities"
            action = best if rng is None else int(rng.choice(np.flatnonzero(legal)))
            state = {"used": used.copy(), "glob": glob.copy(), "logit": logit, "best": best}
            used, glob, _, done, info = task.step(action)
            state.update(action=action, mech=int(info["mech"]), solved=bool(info["solved"]), util=None, disp=None)
            if info["solved"]:
                last = env.last_info
                state["util"], state["disp"] = float(last["max_utilization"]), float(last["disp_util"])
                # 這個題目的挫屈檢查（I = 10）永遠不控制：利用率就是 |軸力| ÷ (A × 容許應力)
                by_stress = np.abs(env.last_member_force) / (env.A * env.sigma_allow)
                assert np.allclose(env.last_member_util, by_stress, rtol=0, atol=1e-12), f"{name}: buckling governs"
            steps.append(state)
            globs.append(glob.tolist())
        return {"steps": steps, "globs": globs, "status": info["status"], "passed": bool(info["passed"]),
                "mass": float(info["mass"]), "members": int(info["n_members"]), "bits": multi.bits_of(task.env.used)}

    def summary(rollout: dict) -> dict:
        return {
            "actions": [s["action"] for s in rollout["steps"]],
            "globs": [[round(float(v), 7) for v in g] for g in rollout["globs"]],
            "mech": [s["mech"] for s in rollout["steps"]],
            "util": [None if s["util"] is None else float(f"{s['util']:.12g}") for s in rollout["steps"]],
            "disp": [None if s["disp"] is None else float(f"{s['disp']:.12g}") for s in rollout["steps"]],
            "status": rollout["status"], "passed": rollout["passed"], "mass": round(rollout["mass"], 6),
            "members": rollout["members"], "bits": rollout["bits"],
        }

    fixture_specs, arrays = [], {}
    final = {f["spec"]: f for f in data["final"]}
    for name in SPECS:
        spec = rl_specs.get_spec(name)
        env = rl_specs.BuildEnv(spec)
        tensors = graphs[name].tensors
        partner = np.where(tensors["has_partner"].numpy() > 0, tensors["partner"].numpy(), -1)
        greedy = play(name, None)
        # 存下來的網路在訓練結束時蓋的那一座，要和現在重蓋的一樣
        assert greedy["bits"] == final[name]["bits"], f"{name}: greedy rollout differs from the stored final rollout"
        randoms = [play(name, np.random.default_rng([ord(name), k])) for k in range(RANDOM_ROLLOUTS)]

        states = greedy["steps"] + [s for r in randoms for s in r["steps"]]
        arrays[f"{name}_node_feat"] = tensors["node_feat"].numpy()
        arrays[f"{name}_edge_feat"] = tensors["edge_feat"].numpy()
        arrays[f"{name}_rel"] = tensors["rel"].numpy()
        arrays[f"{name}_src"] = tensors["src"].numpy()
        arrays[f"{name}_dst"] = tensors["dst"].numpy()
        arrays[f"{name}_partner"] = partner
        arrays[f"{name}_used"] = np.stack([s["used"] for s in states]).astype(np.float32)
        arrays[f"{name}_glob"] = np.stack([s["glob"] for s in states]).astype(np.float32)
        arrays[f"{name}_logit"] = np.stack([s["logit"] for s in states]).astype(np.float32)
        arrays[f"{name}_best"] = np.array([s["best"] for s in states])

        picks = sorted({0, len(greedy["steps"]) // 2, len(greedy["steps"]) - 1})
        samples = [greedy["steps"][k] for k in picks] + [randoms[0]["steps"][len(randoms[0]["steps"]) * 2 // 3]]
        fixture_specs.append({
            "name": name, "nx": spec.nx, "ny": spec.ny, "load": spec.load,
            "nodes": env.env.n_nodes, "candidates": env.n, "mechEmpty": int(env.mech_empty),
            "pairs": [[int(a), int(b)] for a, b in env.env.pairs],
            "partner": [int(v) for v in partner],
            "greedy": summary(greedy),
            "random": [summary(r) for r in randoms],
            "logits": [{"used": multi.bits_of(s["used"] > 0.5), "glob": [float(v) for v in s["glob"]],
                        "best": s["best"], "values": [round(float(v), 6) for v in s["logit"]]} for s in samples[:LOGIT_SAMPLES]],
        })
        print(f"{name} {spec.grid}: greedy {greedy['status']} {greedy['mass']:.4f} ({greedy['members']} members, "
              f"{len(greedy['steps'])} steps); random: " + ", ".join(f"{r['status']} {r['members']}" for r in randoms)
              + f"; {len(states)} states")

    env0 = rl_specs.get_spec("A").make_env()
    fixture = {
        "version": 1,
        "source": "RL 專案 scale_study 的 PyTorch 模型，由 tools/rl_export/make_reference.py 產生；不要手動編輯",
        "model": {
            "name": args.model, "train": data["train"], "parameters": data["parameters"],
            "hidden": cfg["hidden"], "layers": cfg["layers"],
            "sha256": hashlib.sha256(weights_path.read_bytes()).hexdigest(),
            "torch": torch.__version__, "python": platform.python_version(),
        },
        "problem": {
            "E": env0.E, "A": env0.A, "sigmaAllow": env0.sigma_allow, "dispRatio": rl_specs.DISP_RATIO,
            "dispLimitPerSpan": env0.disp_limit / env0.span,
            "note": "每一格 1 × 1；載重加在最下面一排的內部節點；重量 = A × 桿長總和",
        },
        "specs": fixture_specs,
    }
    out = REPO / "fixtures" / "auto_design.json"
    out.write_text(json.dumps(fixture, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
    (HERE / "out").mkdir(exist_ok=True)
    np.savez_compressed(HERE / "out" / "reference.npz", **arrays)
    print(f"wrote {out.relative_to(REPO)} ({out.stat().st_size / 1024:.0f} KB) and tools/rl_export/out/reference.npz")


if __name__ == "__main__":
    main()
