#!/usr/bin/env python3
"""Generate a Markdown summary table from benchmark results JSON."""

import json
import sys
from pathlib import Path


def fmt_us(val) -> str:
    try:
        v = float(val)
        if v < 1000:
            return f"{v:.1f}us"
        return f"{v / 1000:.2f}ms"
    except (ValueError, TypeError):
        return str(val)


def fmt_rps(val) -> str:
    try:
        v = float(val)
        if v >= 1000:
            return f"{v:,.0f}"
        return f"{v:.1f}"
    except (ValueError, TypeError):
        return str(val)


def main():
    results_path = sys.argv[1]
    output_path = sys.argv[2]

    with open(results_path) as f:
        data = json.load(f)

    frameworks = list(data.get("frameworks", {}).keys())
    endpoints = ["ping", "serialize", "compute", "io_sim"]
    endpoint_labels = {
        "ping": "Baseline / Ping",
        "serialize": "Data Serialization",
        "compute": "Compute (Sort 1000)",
        "io_sim": "Simulated I/O (5ms)",
    }

    lines = []
    lines.append("# Benchmark Results")
    lines.append("")
    lines.append(f"> Generated: `{data.get('timestamp', 'N/A')}`")
    lines.append("")
    lines.append("## Throughput & Latency")
    lines.append("")

    for ep in endpoints:
        lines.append(f"### {endpoint_labels.get(ep, ep)}")
        lines.append("")
        lines.append("| Framework | RPS | P50 | P90 | P99 | Avg Latency | Total Requests |")
        lines.append("|-----------|-----|-----|-----|-----|-------------|----------------|")

        for fw in frameworks:
            ep_data = data["frameworks"][fw]["endpoints"].get(ep, {})
            rps = fmt_rps(ep_data.get("rps", 0))
            p50 = fmt_us(ep_data.get("latency_p50_us", 0))
            p90 = fmt_us(ep_data.get("latency_p90_us", 0))
            p99 = fmt_us(ep_data.get("latency_p99_us", 0))
            avg = fmt_us(ep_data.get("latency_avg_us", 0))
            total = f"{ep_data.get('total_requests', 0):,}"
            lines.append(f"| {fw} | {rps} | {p50} | {p90} | {p99} | {avg} | {total} |")

        lines.append("")

    lines.append("## Resource Footprint")
    lines.append("")
    lines.append("| Framework | Idle RSS | Peak CPU | Avg CPU | Peak Memory | Avg Memory |")
    lines.append("|-----------|----------|----------|---------|-------------|------------|")

    for fw in frameworks:
        fw_data = data["frameworks"][fw]
        res = fw_data.get("resources", {})
        idle = fw_data.get("idle_rss", "N/A")
        if idle != "N/A":
            try:
                idle = f"{int(idle) / 1024:.1f} MB"
            except (ValueError, TypeError):
                idle = str(idle)
        lines.append(
            f"| {fw} | {idle} | {res.get('cpu_peak', 'N/A')} "
            f"| {res.get('cpu_avg', 'N/A')} | {res.get('mem_peak_mb', 'N/A')} MB "
            f"| {res.get('mem_avg_mb', 'N/A')} MB |"
        )

    lines.append("")

    best_rps = {}
    for ep in endpoints:
        best_fw = max(
            frameworks,
            key=lambda f: float(
                data["frameworks"][f]["endpoints"].get(ep, {}).get("rps", 0)
            ),
        )
        best_rps[ep] = best_fw

    lines.append("## Winners by Endpoint (Highest RPS)")
    lines.append("")
    for ep, fw in best_rps.items():
        rps_val = fmt_rps(
            data["frameworks"][fw]["endpoints"].get(ep, {}).get("rps", 0)
        )
        lines.append(f"- **{endpoint_labels.get(ep, ep)}**: {fw} ({rps_val} RPS)")
    lines.append("")

    Path(output_path).write_text("\n".join(lines), encoding="utf-8")
    print(f"Markdown summary written to {output_path}")


if __name__ == "__main__":
    main()
