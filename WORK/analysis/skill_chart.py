# -*- coding: utf-8 -*-
"""
技能渗透率分组条形图（阶段 3 · 技能图谱第一张图）
数据源：job_market.dws_category_skill（118 行，已验收）
口径：is_data_job=1；渗透率 = 提及该技能的岗位数 ÷ 该类别岗位总数

跑法（在 WORK 目录下）：
    python analysis/skill_chart.py
    （密码自动从 WORK/.env 读：DB_PASSWORD 是 ai_reader）
"""
import os
import pymysql
import matplotlib
import matplotlib.pyplot as plt
from matplotlib.patches import Patch

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))  # analysis/ → WORK/
from env_loader import load_env_file
load_env_file()

# ----------------------------------------------------------------------------
# ① 中文字体设置 —— 不写这两行，所有中文都会变成方框 □□□
#    Windows 自带微软雅黑（Microsoft YaHei），无需额外安装
#    unicode_minus=False 是因为雅黑没有负号字形，不关的话负号显示为方框
# ----------------------------------------------------------------------------
matplotlib.rcParams["font.sans-serif"] = ["Microsoft YaHei", "SimHei"]
matplotlib.rcParams["axes.unicode_minus"] = False

# ----------------------------------------------------------------------------
# ② 连库读数 —— 直接读 DWS 聚合表，一条 SELECT 拿到全部画图数据
#    这就是 DWS 层的价值：画图的 SQL 从 3 表 JOIN + 窗口函数 变成一条简单查询
# ----------------------------------------------------------------------------
pwd = os.getenv("DB_PASSWORD")
if not pwd:
    raise SystemExit("没读到密码，请先设置环境变量 DB_PASSWORD")

conn = pymysql.connect(host="localhost", port=3306, user="ai_reader",
                       password=pwd, database="job_market", charset="utf8mb4")
cur = conn.cursor()
cur.execute("""
    SELECT job_category, skill_name, skill_type, job_cnt, category_total, penetration
    FROM dws_category_skill
    ORDER BY job_category, penetration DESC
""")
rows = cur.fetchall()
# 总岗位数动态取（不硬编码 —— 数据重跑后图上的口径标注必须跟着变）
cur.execute("SELECT COUNT(*) FROM dwd_job_info")
TOTAL_JOBS = cur.fetchone()[0]
conn.close()

# 按类别整理：{类别: [(技能名, 类型, 渗透率, 岗位数), ...]}
data, totals = {}, {}
for cat, skill, stype, cnt, total, pen in rows:
    data.setdefault(cat, []).append((skill, stype, float(pen), cnt))
    totals[cat] = total

# ----------------------------------------------------------------------------
# ③ 画图：2×2 面板，每类一张，取渗透率 TOP10
#    用横向条形图（barh）——技能名是长文本，横放比竖放可读
#    barh 默认从下往上画，所以把数据倒序，让第 1 名出现在面板顶部
# ----------------------------------------------------------------------------
CAT_ORDER = ["算法", "数据开发", "数据分析", "数据运营"]
C_HARD, C_SOFT = "#4C72B0", "#DD8452"   # 蓝=硬技能，橙=软技能

fig, axes = plt.subplots(2, 2, figsize=(14, 10))

for ax, cat in zip(axes.flat, CAT_ORDER):
    top10 = data[cat][:10][::-1]                  # TOP10 + 倒序（第一名在最上）
    names = [t[0] for t in top10]
    vals  = [t[2] for t in top10]
    colors = [C_SOFT if t[1] == "soft" else C_HARD for t in top10]

    ax.barh(names, vals, color=colors, height=0.62)

    # 条形末端标注数值 —— 图里不标数字，读者就得拿尺子量
    for i, v in enumerate(vals):
        ax.text(v + max(vals) * 0.02, i, f"{v:.1f}%",
                va="center", fontsize=9, color="#333")

    ax.set_title(f"{cat}（岗位样本 n={totals[cat]}）",
                 fontsize=13, fontweight="bold", pad=10)
    ax.set_xlabel("渗透率（%）", fontsize=10)
    ax.set_xlim(0, max(vals) * 1.18)              # 右侧留 18% 空间给数字标签
    ax.tick_params(axis="y", labelsize=10)
    ax.spines[["top", "right"]].set_visible(False)  # 去掉上/右边框，少点视觉噪音

# ----------------------------------------------------------------------------
# ④ 标题、口径注释、图例 —— 口径必须写在图上，否则图拿出去就是一笔糊涂账
# ----------------------------------------------------------------------------
fig.suptitle("数据类实习岗位 · 技能渗透率 TOP10（按岗位类别）",
             fontsize=17, fontweight="bold", y=0.97)
fig.text(0.5, 0.935,
         f"数据源：实习僧 {TOTAL_JOBS} 条 ｜ 口径：is_data_job=1 ｜ "
         "渗透率 = 提及该技能的岗位数 ÷ 该类别岗位总数",
         ha="center", fontsize=10, color="#666")
fig.text(0.5, 0.012,
         "注：各面板横轴刻度不同（0–80 / 0–70 / 0–60 / 0–50），条长仅限同一面板内比较",
         ha="center", fontsize=9, color="#999", style="italic")

legend = [Patch(color=C_HARD, label="硬技能（hard）"),
          Patch(color=C_SOFT, label="软技能（soft）")]
fig.legend(handles=legend, loc="lower center", ncol=2, fontsize=11,
           frameon=False, bbox_to_anchor=(0.5, 0.048))

plt.tight_layout(rect=[0, 0.085, 1, 0.93])       # 底部留出图例 + 注释两条的空间

out = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                   "skill_penetration.png")
plt.savefig(out, dpi=150, bbox_inches="tight")
print("图已保存:", out)
