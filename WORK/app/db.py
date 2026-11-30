# -*- coding: utf-8 -*-
"""
执行层：把一条 SQL 拿去数据库跑，返回结果。

和 llm.py 正好相反 —— 这个文件里没有任何 AI 的东西。
它只认「一条字符串」，不管这条字符串是人写的还是模型写的。
职责划清之后出了 bug，你能立刻判断该查哪边。

这一层还兼任「安检」：模型给的 SQL 必须先过检查才能碰数据库。
"""
import re

import pymysql

import config

# 系统库兜底：mysql 存账号密码、information_schema 存全库结构，都不该让模型碰。
# 注意 `\s*\.` —— 认的是「库名点表名」这种带库前缀的写法，
# 不会把某个字段刚好叫 sys 的正常查询误伤。
SENSITIVE = re.compile(
    r"\b(mysql|information_schema|performance_schema|sys)\s*\.", re.I)


def execute_sql(SQL):
    """执行只读 SQL，返回结果集（tuple 的 tuple）。"""

    # 第 1 道：空 SQL。
    # 空串是模型在说「这题我答不了」。直接抛，别拿空串去 execute ——
    # MySQL 会回一句 "Query was empty"，那个提示会让你误以为是 SQL 写错了。
    if not SQL or not SQL.strip():
        raise ValueError("模型没有给出 SQL（这题可能超出数据范围）")

    # 第 2 道：只准读，不准写。放在连库之前是有意为之 —— 脏 SQL 连门都不该摸到。
    # ^\s* 容忍开头的空格换行；\b 保证 select 后面确实断词，
    # 否则 "selection" 这种也能蒙混过关。
    pattern = r"^\s*(%s)\b" % "|".join(config.READONLY_PREFIXES)
    if not re.match(pattern, SQL, re.I):
        raise ValueError(f"只允许执行只读查询: {SQL[:80]!r}")

    # 第 3 道：拦系统库。模型要是想查 mysql.user 看账号密码，这道先拦住。
    # 为什么是「黑名单」而不是「白名单」：
    #   ai_reader 只有 9 张表的 SELECT 权限，越权查询数据库层已经拦死了，
    #   白名单属于重复造墙；而白名单要正确解析 FROM / JOIN / 子查询 / CTE，
    #   写不好会误杀正常 SQL（比如把 WITH t AS (...) 里的 t 当成表名）。
    #   黑名单只盯四个系统库，正常业务 SQL 永远碰不到，零误杀。
    if SENSITIVE.search(SQL):
        raise ValueError("不允许查询系统库")

    conn = pymysql.connect(
        host=config.DB_HOST,
        port=config.DB_PORT,
        user=config.DB_USER,
        password=config.get_env("DB_PASSWORD"),
        database=config.DB_NAME,
        charset=config.DB_CHARSET,
    )

    cur = conn.cursor()

    try:
        # 第 4 道：会话层立规矩。必须在执行 SQL 之前设，也必须在 try 里面 ——
        # 它自己要是失败了，得靠 finally 把连接还回去，不然连接数会被慢慢漏光。

        # 单次查询最多回 MAX_ROWS+1 行。用 MySQL 自己的开关，不改写 SQL。
        # 为什么 +1：要能分辨「结果本来就这么少」和「被截断了」。
        # 拿到 1001 行说明原结果还有更多，最后那道 len(rows) > MAX_ROWS 才判得准。
        # 为什么不用 LIMIT：模型写不写 LIMIT 你控制不了，改写 SQL 又容易改坏。
        cur.execute("SET SESSION sql_select_limit = %d" % (config.MAX_ROWS + 1))

        # 单条查询最多跑 5 秒。模型偶尔会写出没连上的笛卡尔积，
        # 数据库跑到天荒地老，有这行它自己掐断，你不用对着黑屏猜是死是活。
        cur.execute("SET SESSION max_execution_time = 5000")

        cur.execute(SQL)
        # fetchall 必须在 finally 之前调用。
        # 如果写到 finally 后面（关完游标再取数），默认游标碰巧能取到
        # 因为结果缓存在内存里，但换成流式游标立刻报错。
        # 这种「侥幸能跑」的代码最坑，今天不炸明天炸。
        rows = cur.fetchall()
    except Exception as e:
        # rollback 对 SELECT 其实没意义（只有写操作才需要回滚），
        # 留着是给以后真做写操作时兜底的。
        conn.rollback()
        # 打印 + raise：既让人在屏幕上看见一句人话，又保留原始异常栈。
        # 只 print 不 raise，上层会以为「查询成功但没数据」，等于骗自己。
        print(f"SQL 执行失败，错误信息: {e}")
        raise
    finally:
        # 不管成没成，连接都要还回去，否则连接数会被慢慢耗光。
        cur.close()
        conn.close()

    # 第 5 道：结果集太大说明这条 SQL 想搬走整个仓库，可能把内存撑爆。
    # 放在取完数之后，是因为 MySQL 那边已经算完了，只能事后拦 ——
    # 真正的第一道拦截是上面的 sql_select_limit，它让数据库压根不多给。
    if len(rows) > config.MAX_ROWS:
        raise ValueError(
            f"结果 {len(rows)} 行，超过上限 {config.MAX_ROWS}，请缩小查询范围"
        )

    return rows
