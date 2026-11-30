# -*- coding: utf-8 -*-
"""
出卷器：把 eval/questions.json 里的题批量喂给模型，产出 eval/predictions.json。

只干一件事 —— 出卷。不判对错、不连数据库、不打分。
判卷是 run_eval.py 的活，两边彻底分开：今天出卷、明天判卷，中间数据库随便关。

为什么不直接跑 main.py：
main.py 第一行是 input()，它等人敲键盘，机器没法敲。
而且 main.py 交出来的是「执行结果」，阅卷老师要的是 SQL 原文。
"""
import json
from pathlib import Path

import llm

# 路径从 __file__ 往上推，不用 ".." 这种相对路径。
# 相对路径认的是「你从哪个目录敲的命令」，从别处启动就找不到文件。
BASE = Path(__file__).resolve().parent      # WORK/app
EVAL_DIR = BASE.parent / "eval"             # WORK/eval


def build(questions_path, out_path):
    """把题目批量喂给模型，产出 {id: sql} 的答题卡。"""

    # 只留带 id 的条目 —— 文件里可能夹着注释行或说明行，它们没有 id，喂给模型是浪费
    questions = [q for q in json.loads(Path(questions_path).read_text(encoding="utf-8"))
                 if "id" in q]
    total = len(questions)
    answers = {}
    debug = {}

    for i, q in enumerate(questions, 1):
        qid = q["id"]

        # end=" " 不让它换行，flush=True 立刻推出去。
        # 不 flush 的话输出会攒在缓冲区里，20 题跑五分钟你可能对着黑屏以为程序死了。
        print("[%d/%d] %s %s ... " % (i, total, qid, q["question"]), end="", flush=True)

        try:
            data = llm.get_sql(q["question"])
            # 双重兜底：sql 可能是 None，也可能是带空格的空串，两个都要收拾成 ""
            sql = (data.get("sql") or "").strip()
            answers[qid] = sql
            # 思考过程另存一份。答题卡里只放 SQL（判卷只认这个），
            # 但「为什么答错」全在思考过程里。不存的话，一个月后看到 FAIL，
            # 只能把题重跑一遍才知道当时它脑子里在想什么。
            debug[qid] = {"question": q["question"], "sql": sql,
                          "reasoning": data.get("reasoning", "")}
            print("OK" if sql else "（模型拒答）")
        except Exception as e:
            # 一题炸了不能带上全场。记空串让它判错，比让整个考试崩掉好 ——
            # 崩掉你连前面答对的那些都白跑了。
            answers[qid] = ""
            debug[qid] = {"question": q["question"], "sql": "",
                          "reasoning": "调用失败 %s: %s" % (type(e).__name__, e)}
            print("失败 %s: %s" % (type(e).__name__, e))

    # 20 条全齐了再一次性落盘。
    # 边跑边写的话，中途 Ctrl+C 会留下半张残卷，下次判卷还以为 20 题只答了 8 题。
    out = Path(out_path)
    out.write_text(json.dumps(answers, ensure_ascii=False, indent=2), encoding="utf-8")

    # 思考过程落到旁边的 xxx_debug.json（跟着答题卡名字走，不同考卷不会互相覆盖）。
    # 单独一个文件，因为它不是考试材料 —— 判卷老师不需要，人查错时才需要。
    debug_out = out.with_name(out.stem + "_debug.json")
    debug_out.write_text(json.dumps(debug, ensure_ascii=False, indent=2),
                         encoding="utf-8")

    print()
    print("答题卡已写入：%s" % out)
    print("思考过程存档：%s" % debug_out)
    print("共 %d 题，其中答出 %d 题，拒答/失败 %d 题"
          % (len(answers), sum(1 for v in answers.values() if v),
             sum(1 for v in answers.values() if not v)))
    return answers


def main():
    # 支持换考卷：--questions 指定出哪套题，--out 指定答题卡写哪个文件。
    # 不加参数时就是原来那套默认行为。
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--questions", default="questions.json")
    ap.add_argument("--out", default="predictions.json")
    args = ap.parse_args()
    build(EVAL_DIR / args.questions, EVAL_DIR / args.out)


if __name__ == "__main__":
    # 这行的作用：别人 import 这个文件时，别自动开始考试。
    main()
