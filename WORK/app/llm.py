# -*- coding: utf-8 -*-
"""
问模型的那一层：中文进，SQL 出。

文件名没用 deepseek，原因很土 —— 跟官方包重名。
以后 pip install deepseek，import 到的会是我自己这个文件，能耗掉一晚上排查。

这层故意不连数据库。模型再怎么胡说，手上也没有连接，想执行也没门。

提示词单独住在 prompt.md 里，不写在这个文件。
因为它是唯一会长期改的东西，代码是写一次就不动的，两个节奏混在一起改起来互相碍事。
"""
import json
import re
from pathlib import Path

from openai import OpenAI

import config
from schema import SCHEMA

# 用 __file__ 算出同目录下的路径，不写 open("prompt.md")。
# 相对路径认的是「你从哪个目录敲的启动命令」，从别的目录启动就 FileNotFoundError，
# 本地能跑、换个地方就崩，这种 bug 最难查。
PROMPT_FILE = Path(__file__).with_name("prompt.md")

# 表结构得给模型看，不然它只能猜表名。
# 试过，它真能编个 jobs 出来，还贴心地补一句「如果表名不同请替换」。
# 用 json.dumps 而不是 f"{SCHEMA}"：后者是 Python 那种单引号写法，给模型看还是标准 JSON 顺眼。
SCHEMA_TEXT = json.dumps(SCHEMA, ensure_ascii=False, indent=2)

# 提示词原来是一串 "..." 拼在这儿，现在搬到 prompt.md 了。
# 搬走的直接原因：拼字符串的模式下，加一句话少个逗号就是语法错误，
# 而 prompt 恰恰是天天要加句子的东西。
# prompt.md 里那些 <!-- --> 注释是写给人看的：这条规则归哪一类、被哪次翻车逼出来的。
# 模型不需要知道，白占篇幅还会分心。所以发出去之前先删干净。
COMMENT = re.compile(r"<!--.*?-->", re.S)


def load_prompt():
    """读 prompt.md，删掉人看的注释，再把表结构填进去。"""

    text = PROMPT_FILE.read_text(encoding="utf-8")

    # 这一步是「注释」这个词的原意：人看得见，机器当没看见。
    # strip 是因为头部那段注释删掉后，开头会剩下两个空行。
    text = COMMENT.sub("", text).strip()

    # 注释块删掉后会留下一串空行，压成最多一个空行，别让 prompt 里全是空白。
    text = re.sub(r"\n{3,}", "\n\n", text)

    # 只能用 replace，不能用 text.format(...)。
    # prompt 里有 {"sql": "..."}，format 会把 {"sql" 当成占位符，
    # 直接 KeyError: '"sql"'。花括号跟 format 天生不对付。
    return text.replace("{{SCHEMA}}", SCHEMA_TEXT)


def get_sql(question):
    """中文问题 -> {"sql": "...", "reasoning": "..."}。答不了时 sql 为空串。"""

    # client 写在函数里，不放模块顶层。
    # 放顶层的话 import 那一刻就要读环境变量，配置没弄好会崩在 import 行，
    # 屏幕上连句人话都看不到。
    client = OpenAI(
        api_key=config.get_env("DEEPSEEK_API_KEY"),
        base_url=config.LLM_BASE_URL,
    )

    # prompt 每次现读，不在顶层存着。
    # 把它当代码缓存起来的话，你改完 prompt.md 必须重启程序才生效 ——
    # 而调 prompt 是高频动作，改一句就想立刻看效果，改了没反应最让人怀疑人生。
    # 一个几 KB 的文本文件，一天读几十次，开销可以当不存在。
    system_prompt = load_prompt()

    response = client.chat.completions.create(
        model=config.LLM_MODEL,
        messages=[
            # 表结构放 system，不放 user。
            # 它是「这件事的前提」，不是「这一单的题目」。
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": question},
        ],
        stream=False,
        reasoning_effort="high",
        max_tokens=5000,
        temperature=0,       # 别发挥。同一题得稳定给同一条 SQL，
                             # 不然今天对这个明天错那个，分不清是模型抽风还是数据变了
        top_p=0.1,
        extra_body={"thinking": {"type": "enabled"}},
    )

    message = response.choices[0].message
    data = json.loads(message.content)

    # 思考过程是 DeepSeek 单独塞的一个字段，不在 OpenAI 标准里。
    # 用 getattr 兜一下：换模型或换版本时它可能直接没有，硬点会 AttributeError。
    data["reasoning"] = getattr(message, "reasoning_content", None) or ""
    return data
