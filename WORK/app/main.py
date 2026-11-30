# -*- coding: utf-8 -*-
"""
入口：程序从这儿开始跑。

只负责跟人打交道 —— 收问题、打结果、处理异常。
业务一行都不写，全在 nl2sql.py 里。

那个 if __name__ == "__main__" 是为了：别人 import 我时别自动跑起来。
不然评估器一 import 就弹出个 input()，卡死在考试现场。
"""
import config
import nl2sql


def main():
    # 先查配置，别跑到一半才发现缺密码。
    config.validate()

    print("招聘数据问答（输入 q 退出）")
    print("-" * 40)

    while True:
        question = input("请输入您要查询的数据: ").strip()

        # 只敲空格也算空，所以先 strip。
        if not question or question.lower() in ("q", "quit", "exit"):
            print("再见。")
            break

        try:
            result = nl2sql.answer(question)
        except ValueError as e:
            # 这类是「预料之中」的失败：模型答不了、SQL 被安检拦了、结果太多。
            # 给人话，不甩 traceback。
            print(f"⚠️  {e}\n")
            continue
        except Exception as e:
            # 这类是「没料到」的：断网、key 失效、库挂了。
            # 留类型和信息方便查，但别让整个程序退出。
            print(f"❌ 出错了：{type(e).__name__}: {e}\n")
            continue

        # 先打思考过程。调试时看它到底在想什么，比瞎猜有用。
        if result["reasoning"]:
            print("【模型思考】")
            print(result["reasoning"])
            print()

        rows = result["rows"]
        if not rows:
            print("（查到了，但没符合条件的数据）\n")
            continue

        print(f"查询结果（{len(rows)} 行）：")
        for row in rows[:20]:
            print("  ", row)
        if len(rows) > 20:
            print(f"   ... 还有 {len(rows) - 20} 行")
        print()


if __name__ == "__main__":
    main()
