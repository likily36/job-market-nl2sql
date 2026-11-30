# -*- coding: utf-8 -*-
"""
配置集中营：所有「跑起来才知道」的东西都住这里。

为什么不在每个文件里各写各的？
因为库名、端口、模型名一旦散落在三个文件里，
哪天换个库名就要改三处，漏一处就出诡异 bug。
集中之后只改这一个文件，改完所有地方都跟着变。

为什么密码要单独用函数取，不写成常量？
因为常量在 import 那一刻就要求值，环境变量没设会直接崩，
你连一句「请设置 DB_PASSWORD」的提示都看不到。
用函数取就能在自己想要的时候取，也能给出人话提示。
"""
import os
from pathlib import Path

# WORK/.env —— 写着密码的那张便签，就在 app/ 的上一层
ENV_FILE = Path(__file__).resolve().parent.parent / ".env"


def load_env_file():
    """把 .env 里的 KEY=VALUE 读进环境变量。文件不存在就直接跳过。"""

    if not ENV_FILE.exists():
        return

    # utf-8-sig 不是随便写的。PowerShell 5.1 存 utf8 会带一个看不见的 BOM 头，
    # 用普通 utf-8 读，第一行的 key 会变成 "\ufeffDB_PASSWORD"，
    # 后面 os.getenv("DB_PASSWORD") 永远拿到 None —— 而你肉眼看文件完全正常。
    for line in ENV_FILE.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key, value = key.strip(), value.strip().strip('"').strip("'")
        # 系统环境变量优先。已经手动设了 $env: 的，别被文件里那行空的盖成空值。
        if value and key not in os.environ:
            os.environ[key] = value


# import 这个模块就顺手把 .env 读进来，这样 main / llm / db 谁都不用操心密码从哪来
load_env_file()

# ---------- 数据库 ----------
DB_HOST = "localhost"
DB_PORT = 3306
# 只读账号。AI 生成的 SQL 一律用它执行 —— 它物理上就没有 DROP / DELETE 权限，
# 代码写错、正则被绕、模型抽风，最后都有数据库这堵墙接着。
# root 只留给 run_sql_file.py 建表重灌用，别让程序碰。
DB_USER = "ai_reader"
DB_NAME = "job_market"
DB_CHARSET = "utf8mb4"

# ---------- 大模型 ----------
LLM_BASE_URL = "https://api.deepseek.com"
LLM_MODEL = "deepseek-flash"

# ---------- 安全 ----------
# 结果集行数上限：防止 AI 写出一条没有 LIMIT 的全表查询把内存撑爆
MAX_ROWS = 1000
# 只允许这些开头的语句进数据库
READONLY_PREFIXES = ("select", "show", "describe", "explain")


def get_env(name):
    """读一个必须存在的环境变量，缺了就当场报一句人话。"""
    value = os.getenv(name)
    if not value:
        # SystemExit 而不是 raise Exception：
        # 这是「环境没配好」，不是「程序出错」，不该甩一屏 traceback 吓人。
        raise SystemExit(
            f"缺少环境变量 {name}\n"
            f"最简单的办法：打开 WORK\\.env，写一行 {name}=你的值\n"
            f"或者 PowerShell 里临时设： $env:{name} = \"...\"\n"
            f"想永久生效：               setx {name} \"...\"（然后重开终端）"
        )
    return value


def validate():
    """启动时一次性检查所有必需配置，别跑到一半才发现缺东西。"""
    get_env("DB_PASSWORD")
    get_env("DEEPSEEK_API_KEY")
