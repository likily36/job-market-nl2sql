# -*- coding: utf-8 -*-
"""
城市 × 岗位类别 薪资对比图（阶段 3 · 第二张图）
数据源：job_market.dws_city_salary（20 行，已验收）

设计要点：
  1. y 轴统一（0~400）—— 要跨类别比薪资，四个面板必须同一把尺子
  2. 柱高 = 中位日薪；黑色短横线 = 平均日薪（两个指标同图对比，直观看右偏）
  3. 样本 < 10 的柱子加斜线填充 —— 视觉上就能看出"这格不可信"
"""
import os
import pymysql
import matplotlib
import matplotlib.pyplot as plt

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))  # analysis/ → WORK/
from env_loader import load_env_file
load_env_file()

matplotlib.rcParams["font.sans-serif"] = ["Microsoft YaHei", "SimHei"]
matplotlib.rcParams["axes.unicode_minus"] = False

pwd = os.getenv("DB_PASSWORD")
if not pwd:
    raise SystemExit("没读到密码，请先设置环境变量 DB_PASSWORD")

conn = pymysql.connect(host="localhost", port=3306, user="ai_reader",
                       password=pwd, database="job_market", charset="utf8mb4")
cur = conn.cursor()
cur.execute("""SELECT work_city, job_category, job_cnt, avg_salary, median_salary
               FROM dws_city_salary""")
rows = cur.fetchall()
conn.close()

# 组织数据：{(城市, 类别): (n, avg, median)}
data = {(c, k): (n, float(a), float(m)) for c, k, n, a, m in rows}
TOTAL_SAMPLE = sum(v[0] for v in data.values())   # 样本量动态取，不硬编码

CITIES = ["北京", "上海", "深圳", "成都", "武汉"]      # 按样本量降序
CATS   = ["算法", "数据开发", "数据分析", "数据运营"]
COLORS = {"北京": "#2E5C8A", "上海": "#4C9F70", "深圳": "#D9903B",
          "成都": "#9B6BA0", "武汉": "#B5484A"}

fig, axes = plt.subplots(1, 4, figsize=(18, 7.2), sharey=True)

for ax, cat in zip(axes, CATS):
    xs, meds, avgs, ns = [], [], [], []
    for i, city in enumerate(CITIES):
        if (city, cat) not in data:
            continue
        n, avg, med = data[(city, cat)]
        xs.append(i); meds.append(med); avgs.append(avg); ns.append(n)

    bars = ax.bar(xs, meds, width=0.66,
                  color=[COLORS[c] for c in CITIES[:len(xs)]],
                  edgecolor="white", linewidth=0.8,
                  hatch=["///" if n < 10 else "" for n in ns])

    # 均值短横线：位置 = 均值，宽度略窄于柱
    ax.hlines(avgs, [x - 0.26 for x in xs], [x + 0.26 for x in xs],
              colors="#000", linewidth=2.6, zorder=5)

    # 柱顶标中位数
    for x, m, n in zip(xs, meds, ns):
        ax.text(x, m + 14, f"{m:.0f}", ha="center", va="bottom",
                fontsize=10, fontweight="bold", color="#222")

    ax.set_title(cat, fontsize=14, fontweight="bold", pad=8)
    ax.set_xticks(xs)
    ax.set_xticklabels([CITIES[i] for i in xs], fontsize=10)
    ax.set_ylim(0, 400)                      # ← 统一 y 轴，四个面板可比
    ax.set_yticks(range(0, 401, 100))
    ax.spines[["top", "right"]].set_visible(False)
    ax.grid(axis="y", linestyle=":", color="#ccc", alpha=0.7, zorder=0)
    ax.set_axisbelow(True)

axes[0].set_ylabel("日薪（元）", fontsize=11)

fig.suptitle("数据类实习岗位 · 城市 × 类别 薪资对比",
             fontsize=17, fontweight="bold", y=0.995, va="top")
fig.text(0.5, 0.925,
         f"口径：is_data_job=1，排除「面议」与「全国」｜ 样本 {TOTAL_SAMPLE} 条 ｜ "
         "柱 = 中位日薪，黑色短横线 = 平均日薪",
         ha="center", fontsize=10, color="#666")

fig.text(0.5, 0.005,
         "注：斜线填充柱表示该格样本 < 10（武汉-数据开发仅 3 条），不宜单独下结论；"
         "短横线高于柱顶 = 均值被高薪极值拉高（右偏）",
         ha="center", fontsize=9, color="#999", style="italic")

plt.tight_layout(rect=[0, 0.055, 1, 0.90])
out = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                   "salary_by_city_category.png")
plt.savefig(out, dpi=150, bbox_inches="tight")
print("图已保存:", out)
