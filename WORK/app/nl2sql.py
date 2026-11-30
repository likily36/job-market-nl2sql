# -*- coding: utf-8 -*-
"""
中间层：把「问模型」和「查库」串起来。

就三件事：问模型 → 看有没有拿到 SQL → 有就扔去执行。
OpenAI 和 pymysql 它都不认识，那是下面两层的事。
所以以后换模型只动 llm.py，换库只动 db.py，这层不用碰。

input/print 没放这儿，是为了让 answer() 能被别的东西调用 ——
评估器跑 20 题、以后做网页，都是直接调它，不能被 input() 卡住。
"""
import db
import llm


def answer(question):
    """中文问题 -> {"sql": ..., "reasoning": ..., "rows": ...}。答不了抛 ValueError。"""
    data = llm.get_sql(question)
    sql = data.get("sql", "")

    if not sql.strip():
        # 模型答不了给的是空串，这里直接转成异常。
        # 这样调用方只用处理一种失败方式，不用每处都判一遍「是不是空」。
        raise ValueError("这个问题我答不了：数据里没有能支撑它的表或字段")

    rows = db.execute_sql(sql)

    # 返回字典而不是元组：以后想加「耗时」「用的哪个模型」，加个 key 就行，
    # 不用改函数签名、不用动所有调用方。
    return {"sql": sql, "reasoning": data.get("reasoning", ""), "rows": rows}
