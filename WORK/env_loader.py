# -*- coding: utf-8 -*-
"""
.env 读取器：全项目共用这一份，别在每个脚本里各抄一套。

用法（脚本里只要两行）：
    from env_loader import load_env_file
    load_env_file()
"""
import os
from pathlib import Path

# env_loader.py 自己就在 WORK/ 下，所以 .parent 就是 WORK/（不是 .parent.parent！）
ENV_FILE = Path(__file__).resolve().parent / ".env"


def load_env_file():
    """把 WORK/.env 里的 KEY=VALUE 读进环境变量。文件不存在就静静跳过。"""
    if not ENV_FILE.exists():
        return

    # utf-8-sig 是为了兼容 PowerShell 5.1 存出来的 BOM 头（第一行 key 会变 "\ufeffDB_PASSWORD"）
    for line in ENV_FILE.read_text(encoding="utf-8-sig").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key, value = key.strip(), value.strip().strip('"').strip("'")
        # 终端里已经手动设过的优先级更高，别被文件覆盖
        if value and key not in os.environ:
            os.environ[key] = value
