#!/usr/bin/env python3
"""Compute Ruyi capability parity score from capability-parity.json and render the markdown scorecard."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / "docs" / "governance" / "capability-parity.json"
OUT = ROOT / "docs" / "governance" / "capability-parity.md"
STATUS_LABEL = {"implemented": "已实现", "partial": "部分", "missing": "缺失"}

def load():
    doc = json.loads(DATA.read_text(encoding="utf-8"))
    values = doc.get("statusValues", {"implemented": 1.0, "partial": 0.5, "missing": 0.0})
    total = sum(float(i["weight"]) for i in doc["items"])
    points = sum(float(i["weight"]) * float(values[i["status"]]) for i in doc["items"])
    return doc, points, total

def render(doc, points, total):
    pct = 100.0 * points / total if total else 0.0
    target = float(doc.get("target", 0.9)) * 100.0
    lines = []
    lines.append("# Ruyi 能力对标与 90% 覆盖计分卡")
    lines.append("")
    lines.append(f"更新时间：{doc.get('updated', '')}。数据源：[capability-parity.json](./capability-parity.json)，由 `scripts/capability_parity.py --write` 生成，请修改 JSON 而不是本文件。")
    lines.append("")
    lines.append(f"**加权覆盖度：{pct:.1f}%**（{points:.1f} / {total:.0f} 权重），目标 {target:.0f}%。对标对象：{'、'.join(doc['baselines'])}。")
    lines.append("")
    lines.append(doc.get("note", ""))
    lines.append("")
    lines.append("## 分类得分")
    lines.append("| 分类 | 权重 | 得分 | 覆盖率 |")
    lines.append("| :--- | ---: | ---: | ---: |")
    for cat in doc["categories"]:
        items = [i for i in doc["items"] if i["category"] == cat["id"]]
        wsum = sum(float(i["weight"]) for i in items)
        psum = sum(float(i["weight"]) * float(doc.get("statusValues", {}).get(i["status"], 0)) for i in items)
        cov = 100.0 * psum / wsum if wsum else 0.0
        lines.append(f"| {cat['name']} | {wsum:.0f} | {psum:.1f} | {cov:.1f}% |")
    lines.append("")
    lines.append("## 能力清单")
    lines.append("| ID | 能力 | 权重 | 状态 | 证据 / 缺口 |")
    lines.append("| :--- | :--- | ---: | :--- | :--- |")
    for i in doc["items"]:
        label = STATUS_LABEL.get(i["status"], i["status"])
        ev = str(i.get("evidence", "")).replace("|", "\\|")
        lines.append(f"| `{i['id']}` | {i['name']} | {i['weight']} | {label} | {ev} |")
    lines.append("")
    lines.append("## 计分规则")
    lines.append("每项按权重计分：已实现 = 1，部分 = 0.5，缺失 = 0。覆盖度 = 加权得分 / 总权重。清单只收录可在仓库内验证的能力，证据或缺口写在每行最后一列。")
    lines.append("")
    return "\n".join(lines)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true", help="write docs/governance/capability-parity.md")
    ap.add_argument("--json", action="store_true", help="emit machine readable summary")
    args = ap.parse_args()
    doc, points, total = load()
    pct = 100.0 * points / total if total else 0.0
    if args.json:
        print(json.dumps({"points": points, "total": total, "percent": round(pct, 2), "target": doc.get("target", 0.9) * 100}))
        return
    if args.write:
        OUT.write_text(render(doc, points, total), encoding="utf-8")
    print(f"capability parity: {pct:.1f}% ({points:.1f}/{total:.0f}), target {doc.get('target', 0.9) * 100:.0f}%")

if __name__ == "__main__":
    main()
