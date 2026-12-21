# -*- coding: utf-8 -*-
"""
SQL 归档重放器：按顺序执行一份 .sql 归档脚本（剥注释、按分号拆分、逐条执行）
用法（在 WORK 目录下）： python run_sql_file.py sql/dwd_build.sql
（密码自动从 WORK/.env 读：DB_ADMIN_PASSWORD 是 root）
规则：
  1. 跳过 -- 注释行与空行
  2. 以分号结尾的语句作为一个执行单元
  3. 任何一条失败立即中断（归档脚本必须整体成功，半途状态最危险）
"""
import sys
import os
import pymysql

from env_loader import load_env_file
load_env_file()

if len(sys.argv) < 2:
    raise SystemExit("用法: python run_sql_file.py <sql文件路径> [库]")
sql_path = sys.argv[1]
db_name = sys.argv[2] if len(sys.argv) > 2 else "job_market"

# 存档脚本要建表、重灌数据，必须用 root；而日常查询走 ai_reader 只读账号。
# 两个密码分开存：DB_ADMIN_PASSWORD 是 root，DB_PASSWORD 是 ai_reader。
# 只配了 DB_PASSWORD 的老环境也还能跑（回退），不破坏兼容。
pwd = os.getenv("DB_ADMIN_PASSWORD") or os.getenv("DB_PASSWORD")
if not pwd:
    raise SystemExit("没读到密码：在 WORK\\.env 里写一行 DB_ADMIN_PASSWORD=root密码")

# 解析语句
stmts, buf = [], []
for line in open(sql_path, encoding="utf-8"):
    s = line.strip()
    if s.startswith("--") or not s:
        continue
    buf.append(line)
    if s.endswith(";"):
        stmts.append("".join(buf).strip())
        buf = []
if buf:
    stmts.append("".join(buf).strip())

print(f"[重放器] {sql_path} → {db_name}，共 {len(stmts)} 条语句")

conn = pymysql.connect(host="localhost", port=3306, user="root",
                       password=pwd, database=db_name, charset="utf8mb4",
                       autocommit=True)
cur = conn.cursor()
try:
    for i, st in enumerate(stmts, 1):
        head = " ".join(st.split()[:5])[:60]
        cur.execute(st)
        print(f"  [{i:02d}] OK   {head}")
except Exception as e:
    print(f"\n[中断] 第 {i} 条失败: {e}")
    print("归档脚本必须整体成功——请修复后从头重跑（脚本自带 DROP，重跑无残留）")
    sys.exit(1)
finally:
    conn.close()
print(f"\n[完成] {len(stmts)} 条全部执行成功")
