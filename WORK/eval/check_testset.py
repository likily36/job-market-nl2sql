# -*- coding: utf-8 -*-
"""
测试集静态校验器（可复用，评估器会 import 它）。

用法：
    python eval/check_testset.py    # 密码自动从 WORK/.env 读

检查项：
  1. questions.json / golden.json 都是合法 JSON
  2. id 一一对应、无空 SQL、层级取值合法
  3. 问题文本不泄答案（排除年份后，禁止出现 3 位以上数字）
  4. 所有标准 SQL 都能在库里执行且返回非空结果
"""
import json
import os
import re
from collections import Counter

import pymysql

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))  # eval/ → WORK/
from env_loader import load_env_file
load_env_file()

BASE = os.path.dirname(os.path.abspath(__file__))
VALID_LEVELS = {"L1", "L2", "L3", "L4", "L5"}
YEAR = re.compile(r"\b(?:19|20)\d{2}\b")          # 年份是问题的时间条件，不算泄题
LEAK = re.compile(r"\d{3,}")                       # 答案值（3219 / 1903 / 946 …）才是泄题


def load():
    with open(os.path.join(BASE, "questions.json"), encoding="utf-8") as f:
        q = json.load(f)
    with open(os.path.join(BASE, "golden.json"), encoding="utf-8") as f:
        g = json.load(f)
    return [x for x in q if "id" in x], {k: v for k, v in g.items()
                                         if not k.startswith("_")}


def check_static(questions, golden):
    problems = []
    q_ids = [x["id"] for x in questions]
    if len(q_ids) != len(set(q_ids)):
        problems.append("questions.json 里有重复 id")
    if sorted(q_ids) != sorted(golden):
        problems.append("id 与 golden.json 不一一对应")
    for x in questions:
        if x.get("level") not in VALID_LEVELS:
            problems.append("%s 层级非法: %s" % (x["id"], x.get("level")))
        cleaned = YEAR.sub("", x["question"])
        if LEAK.search(cleaned):
            problems.append("%s 问题疑似泄答案: %s" % (x["id"], x["question"]))
    for k, v in golden.items():
        if not v.get("sql", "").strip():
            problems.append("%s 标准 SQL 为空" % k)
    return problems


def check_sql(golden):
    pwd = os.getenv("DB_PASSWORD")
    if not pwd:
        raise SystemExit("没读到密码，请先设置环境变量 DB_PASSWORD")
    conn = pymysql.connect(host="localhost", port=3306, user="ai_reader",
                           password=pwd, database="job_market",
                           charset="utf8mb4", autocommit=True)
    cur = conn.cursor()
    problems = []
    for k, v in golden.items():
        try:
            cur.execute(v["sql"])
            rows = cur.fetchall()
            if not rows:
                problems.append("%s 标准 SQL 返回空结果" % k)
        except Exception as e:
            problems.append("%s 标准 SQL 执行失败: %s" % (k, e))
    conn.close()
    return problems


def main():
    questions, golden = load()
    print("题目数: %d   标准 SQL 数: %d" % (len(questions), len(golden)))
    print("层级分布:", dict(Counter(x["level"] for x in questions)))
    problems = check_static(questions, golden) + check_sql(golden)
    if problems:
        print("\n发现 %d 个问题:" % len(problems))
        for p in problems:
            print("  -", p)
        raise SystemExit(1)
    print("\n静态校验 + 全部标准 SQL 实跑：全部通过")


if __name__ == "__main__":
    main()
