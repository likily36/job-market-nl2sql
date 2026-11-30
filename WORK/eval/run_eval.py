# -*- coding: utf-8 -*-
"""
NL2SQL 评估器：执行「生成 SQL」与「标准 SQL」，比结果集，输出准确率。

用法：
    python eval/run_eval.py --self-check
    python eval/run_eval.py
    python eval/run_eval.py --predictions xxx.json --strict-order

输入：
    eval/questions.json    题目（含 level）
    eval/golden.json       标准 SQL
    eval/predictions.json  生成器产出：{ "L1-01": "SELECT ...", ... }

设计约定：
    1. 不比 SQL 文本，比结果集（归一化 Decimal / 日期 / bytes）
    2. L5 口径陷阱单独计分，防「语法全对、口径全错」把准确率抬虚高
    3. 执行生成 SQL 前拦截写操作关键字 —— 三重兜底的预演
    4. --self-check 用标准 SQL 当预测，验证评估器自身（应得 100%）
    5. 默认按集合比（忽略行序）：题目没要求顺序，就不该按顺序判分。
       排序能力由「第二多的是哪个」「前三个月」这类题来考 —— 它们本来就是 1~3 行
    6. golden 的 sql 为空串 = 该题正确姿势是「答不了」（H 类）。
       模型也必须答不了才算对，编出 SQL 一律判错
"""
import argparse
import json
import os
import re
import sys
from collections import defaultdict
from datetime import date, datetime
from decimal import Decimal

import pymysql

BASE = os.path.dirname(os.path.abspath(__file__))
FORBIDDEN = re.compile(
    r"\b(insert|update|delete|drop|alter|truncate|create|replace|grant|revoke|load_file|outfile)\b",
    re.I)
MAX_ROWS = 1000


def load_env_file():
    """读 WORK/.env 里的 DB_PASSWORD。

    跟 app/config.py 里那段逻辑是一样的。为什么不在这个文件里 import config？
    因为 eval/ 和 app/ 是兄弟目录，从 eval 里 import app 的东西要动 sys.path，
    为了 6 行代码去改搜索路径不划算 —— 判卷工具自包含反而更省心。
    """
    path = os.path.abspath(os.path.join(BASE, "..", ".env"))
    if not os.path.exists(path):
        return
    # utf-8-sig：PowerShell 存的 utf8 带 BOM，普通 utf-8 会让第一行的 key 变成
    # "\ufeffDB_PASSWORD"，读出来永远是 None，而肉眼看文件完全正常。
    with open(path, encoding="utf-8-sig") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, _, value = line.partition("=")
            key, value = key.strip(), value.strip().strip('"').strip("'")
            if value and key not in os.environ:
                os.environ[key] = value


def load(name):
    # 相对路径按 eval/ 目录解析，绝对路径原样用 —— 这样从哪个目录启动都找得到
    path = name if os.path.isabs(name) else os.path.join(BASE, name)
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def normalize(rows):
    """把结果集归一化成可比较的 tuple 列表。"""
    out = []
    for row in rows:
        cells = []
        for v in row:
            if isinstance(v, Decimal):
                v = float(v)
            elif isinstance(v, (datetime, date)):
                v = v.isoformat()
            elif isinstance(v, bytes):
                v = v.decode("utf-8", "replace")
            cells.append(v)
        out.append(tuple(cells))
    return out


def run_sql(cur, sql):
    """返回 (ok, rows, err)。生成 SQL 执行前做只读检查。"""
    if not sql or not sql.strip():
        return False, None, "预测 SQL 为空"
    if FORBIDDEN.search(sql):
        return False, None, "含写操作关键字，已拦截"
    try:
        cur.execute(sql)
        rows = cur.fetchall()
    except Exception as e:
        return False, None, str(e)[:120]
    if len(rows) > MAX_ROWS:
        return False, None, "结果集 %d 行，超过上限 %d" % (len(rows), MAX_ROWS)
    return True, rows, None


def compare(gold_rows, pred_rows, ignore_order):
    g, p = normalize(gold_rows), normalize(pred_rows)
    if g == p:
        return True, "一致"
    if ignore_order and sorted(g, key=repr) == sorted(p, key=repr):
        return True, "集合一致（顺序不同）"
    if len(g) != len(p):
        return False, "行数 %d vs %d" % (len(g), len(p))
    if g and p and len(g[0]) != len(p[0]):
        return False, "列数 %d vs %d" % (len(g[0]), len(p[0]))
    return False, "取值不同"


def same_text(gold_sql, pred_sql):
    """两条 SQL 的写法是否完全一致。只做归一化，不当判分依据。

    归一化只干两件事：转小写、把连续空白压成一个空格。
    故意不剥 AS 别名、不统一引号 —— 剥得越多越像自欺欺人。
    这里宁可多报差异，让人自己看一眼，也不替人拍板。
    """
    a = " ".join((pred_sql or "").lower().split())
    b = " ".join(gold_sql.lower().split())
    return a == b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-check", action="store_true",
                    help="用标准 SQL 当预测，验证评估器自身（预期 100%%）")
    ap.add_argument("--predictions", default="predictions.json")
    ap.add_argument("--questions", default="questions.json")
    ap.add_argument("--golden", default="golden.json")
    ap.add_argument("--strict-order", action="store_true",
                    help="严格按行序比对。默认按集合比 —— 题目没要求顺序时，"
                         "模型自己加的排序不该被判错")
    ap.add_argument("--out", default="eval_report.json")
    args = ap.parse_args()

    questions = [x for x in load(args.questions) if "id" in x]
    golden = {k: v for k, v in load(args.golden).items()
              if not k.startswith("_")}

    if args.self_check:
        predictions = {k: v["sql"] for k, v in golden.items()}
        print("[模式] 自检：标准 SQL 当预测（评估器应报 100%）")
    else:
        path = (args.predictions if os.path.isabs(args.predictions)
                else os.path.join(BASE, args.predictions))
        if not os.path.exists(path):
            print("找不到预测文件：%s" % path)
            print("请先让生成器产出 {id: sql} 的 JSON，或用 --self-check 验证评估器")
            sys.exit(2)
        with open(path, encoding="utf-8") as f:
            predictions = json.load(f)

    load_env_file()
    pwd = os.getenv("DB_PASSWORD")
    if not pwd:
        raise SystemExit("没读到密码：在 WORK\\.env 里写一行 DB_PASSWORD=你的密码")
    conn = pymysql.connect(host="localhost", port=3306, user="ai_reader",
                           password=pwd, database="job_market",
                           charset="utf8mb4", autocommit=True)
    cur = conn.cursor()

    details = []
    for q in questions:
        qid, level = q["id"], q["level"]
        gold_sql = golden[qid]["sql"]
        pred_sql = predictions.get(qid, "")
        # 写法是否一致先算出来，后面每一行结果都带上，不管判 PASS 还是 FAIL
        text_same = same_text(gold_sql, pred_sql)

        # 标准答案为空 = 这题的正确姿势是「答不了」（H 类）。
        # 判定规则跟别的题反着来：模型也答不了才算对，硬编一条 SQL 出来就是错。
        # 这是整套测试里最该守住的一条 —— 编出来的 SQL 能跑通、不报错、答案是错的。
        if not gold_sql.strip():
            refused = not (pred_sql or "").strip()
            details.append(dict(id=qid, level=level, ok=refused, text_same=refused,
                                executable=True,
                                reason="模型正确拒答" if refused else "该拒答却编了 SQL"))
            continue

        gok, grows, gerr = run_sql(cur, gold_sql)
        if not gok:
            details.append(dict(id=qid, level=level, ok=False, text_same=text_same,
                                executable=False,
                                reason="标准 SQL 自身失败: " + gerr))
            continue
        pok, prows, perr = run_sql(cur, pred_sql)
        if not pok:
            details.append(dict(id=qid, level=level, ok=False, text_same=text_same,
                                executable=False, reason=perr))
            continue
        same, why = compare(grows, prows, not args.strict_order)
        details.append(dict(id=qid, level=level, ok=same, text_same=text_same,
                            executable=True, reason=why))
    conn.close()

    total = len(details)
    n_exec = sum(1 for d in details if d["executable"])
    n_ok = sum(1 for d in details if d["ok"])
    n_text = sum(1 for d in details if d["text_same"])
    # 结果对但写法不同 —— 这批才是「疑似巧合通过」，最需要人看一眼
    lucky = [d["id"] for d in details if d["ok"] and not d["text_same"]]
    by_level = defaultdict(lambda: [0, 0])   # [总数, 正确数]
    for d in details:
        by_level[d["level"]][0] += 1
        by_level[d["level"]][1] += int(d["ok"])

    print()
    print("题目数      %d" % total)
    print("可执行率    %3d/%d = %6.2f%%" % (n_exec, total, 100.0 * n_exec / total))
    print("结果准确率  %3d/%d = %6.2f%%" % (n_ok, total, 100.0 * n_ok / total))
    print("写法一致率  %3d/%d = %6.2f%%   ← 仅参考，不参与准确率"
          % (n_text, total, 100.0 * n_text / total))
    print()
    print("层级    正确/总数    准确率")
    for lv in sorted(by_level):
        t, c = by_level[lv]
        print("  %-4s   %2d/%2d      %6.2f%%" % (lv, c, t, 100.0 * c / t))
    l5_t, l5_c = by_level.get("L5", (0, 0))
    if l5_t:
        print()
        print("L5 口径陷阱单独看：%d/%d = %.2f%%" % (l5_c, l5_t, 100.0 * l5_c / l5_t))
    print()
    print("逐题结果：")
    print("  %-8s %-4s %-6s %-4s %s" % ("id", "层级", "判定", "写法", "说明"))
    for d in details:
        print("  %-8s %-4s %-6s %-4s %s" % (d["id"], d["level"],
              "PASS" if d["ok"] else "FAIL",
              "同" if d["text_same"] else "异", d["reason"]))

    if lucky:
        print()
        print("⚠️  结果对但写法不同（疑似巧合通过，建议人工核对）：")
        for qid in lucky:
            print("     %s" % qid)

    report = {
        "total": total,
        "executable": n_exec,
        "executable_rate": round(100.0 * n_exec / total, 2),
        "correct": n_ok,
        "accuracy": round(100.0 * n_ok / total, 2),
        "text_same": n_text,
        "text_same_rate": round(100.0 * n_text / total, 2),
        "lucky_pass": lucky,
        "by_level": {lv: {"total": t, "correct": c,
                          "accuracy": round(100.0 * c / t, 2)}
                     for lv, (t, c) in by_level.items()},
        "details": details,
    }
    out = (args.out if os.path.isabs(args.out)
           else os.path.join(BASE, args.out))
    with open(out, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    print()
    print("报告已写入：%s" % out)


if __name__ == "__main__":
    main()
