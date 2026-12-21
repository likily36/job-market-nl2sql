# 招聘市场数据智能问数平台

用中文问招聘数据，系统自己生成 SQL、查库、给出答案，并把思考过程和 SQL 一起给你看。

全链路自建：采集 3,219 条实习岗位 → MySQL 四层数仓 → NL2SQL 自然语言问数 → 80 题自动评测（准确率 95%）。

**完整项目说明见 → [WORK/README.md](WORK/README.md)**

---

## 30 秒了解

| 指标 | 数值 |
|---|---|
| 采集岗位 | 3,219 条（唯一 URL 3,219，零重复） |
| 覆盖范围 | 5 个城市 × 10 个数据类关键词，其中数据类岗位 2,162 条 |
| 数仓规模 | 10 张表，ODS / DWD / DWS / ADS 四层 |
| 代码量 | 约 1,150 行 Python |
| 评测成绩 | 回归集 20/20 = 100%，泛化集 57/60 = 95% |

## 跑起来是什么样

```
请输入您要查询的数据: 各城市数据岗的平均日薪是多少？

SELECT work_city, avg_salary
FROM ads_city_summary
ORDER BY avg_salary DESC
```

| work_city | avg_salary |
|---|---|
| 北京 | 268.28 |
| 上海 | 241.66 |
| 深圳 | 231.62 |
| 武汉 | 178.48 |
| 成都 | 171.26 |

问一个库里根本没有的数据时，它不会硬编 SQL 蒙一个数：

```
请输入您要查询的数据: 求职者平均投多少份简历能拿到一个 offer？

这个问题我答不了：数据里没有能支撑它的表或字段
```

## 数据说了什么

![技能渗透率](WORK/analysis/skill_penetration.png)

- 算法岗基本不吃 SQL（15.3%），数据分析岗的 BI 工具只要求 9.8%
- 数据运营岗反而最看重 SQL（45.8%），这个类名容易误导

## 目录

```
WORK/app/          问数模块（配置 / 提示词 / 模型调用 / SQL 执行 / 编排 / 入口）
WORK/eval/         评测（题目 / 标准答案 / 校验器 / 判卷器 / 成绩报告）
WORK/sql/          数仓建表与清洗脚本（每层一个文件，可重复执行）
WORK/web_spider/   采集脚本
WORK/analysis/     图表脚本
WORK/docs/         指标口径文档 / 项目事实卡
```

## 快速开始

```bash
pip install -r WORK/requirements.txt
copy WORK\.env.example WORK\.env    # 填数据库密码与 DeepSeek Key
# 0. 建库（只需一次，MySQL 里先有库，后面的脚本才能 USE）
mysql -uroot -p -e "CREATE DATABASE IF NOT EXISTS job_market DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci"
# 1. ODS 建表，然后用仓库里的 CSV 灌入 3,219 条（不用先爬虫）
python WORK/run_sql_file.py WORK/sql/ods_build.sql
python WORK/web_spider/load_ods_job_info.py
# 2. 之后按 WORK/README 的顺序建 DWD → DWS → ADS
python WORK/run_sql_file.py WORK/sql/dwd_build.sql
python WORK/app/main.py
```

建库脚本的完整执行顺序、口径说明、已知限制与设计取舍，都在 [WORK/README.md](WORK/README.md)。

---

数据来源于实习僧公开岗位页面，仅采集公开字段、1~2 秒低频访问、不涉及任何个人信息。本项目仅用于学习与求职展示。
