"""
将csv中的数据导入mysql数据库中
跑前设置环境变量
"""
import pandas as pd
import pymysql
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))  # web_spider/ → WORK/
from env_loader import load_env_file
load_env_file()

# ========== 配置 ==========
user = "root"
password = os.getenv('DB_ADMIN_PASSWORD')
if not password:
    print("没读到密码，请在 WORK/.env 里写一行 DB_ADMIN_PASSWORD=root密码")
    sys.exit(1)
host = "localhost"
port = 3306
db_name = "job_market"
table_name = "ods_job_info"
charset='utf8mb4'
csv_path = Path(__file__).parent / "../csv_data" / "professional_data.csv"



# 读取csv文件
df = pd.read_csv(csv_path, encoding='utf-8-sig')
df = df.fillna("")
csv_len = len(df)
print(f"读取csv文件成功，共 {csv_len} 条数据")

# 链接sql数据库 
conn = pymysql.connect(
    host=host,
    port=port,
    user=user,
    password=password,
    database=db_name,
    charset=charset
)

# 创建游标对象
cur = conn.cursor()

# 重命名列名,与SQL表字段对应
df = df.rename(columns = {
    '职业名称': 'job_name',
    '刷新时间': 'refresh_time',
    '公司名': 'company_name',
    '职业薪资': 'salary_raw',
    '职业工作地点': 'work_city',
    '周工时要求': 'week_day',
    '学历要求': 'degree_rep',
    '实习时长': 'intern_months',
    '职位优势': 'advantages',
    '职业描述': 'job_desc',
    '详情URL': 'job_url',
    '来源关键词|城市': 'source_slice'
})

# 这张表需要的 12 个英文列名
required = [
    'job_name', 'refresh_time', 'company_name', 'salary_raw',
    'work_city', 'week_day', 'degree_rep', 'intern_months',
    'advantages', 'job_desc', 'job_url', 'source_slice'
]

# 找出没有的列名
missing = [col for col in required if col not in df.columns]

# 有缺就当场报错，并把 CSV 真实的列名打印出来
if missing:
    print(f"CSV 列名对齐失败，缺少这些字段：{missing}")
    print(f"CSV 里实际的列名是：{list(df.columns)}")
    sys.exit(1)

# 设计sql命令语句
sql = f"""
INSERT INTO {table_name}
(job_name,refresh_time,company_name,salary_raw,work_city,week_day,degree_rep,intern_months,advantages,job_desc,job_url,source_slice) 
VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)
"""

try:
    #清空表数据
    cur.execute("DELETE FROM ods_job_info")
    
    # 准备数据
    data_list = []
    for index, row in df.iterrows():
        item = (
            row['job_name'],
            row['refresh_time'],
            row['company_name'],
            row['salary_raw'],
            row['work_city'],
            row['week_day'],
            row['degree_rep'],
            row['intern_months'],
            row['advantages'],
            row['job_desc'],
            row['job_url'],
            row['source_slice']
        )
        data_list.append(item)

    # 批量插入数据
    if data_list:
        cur.executemany(sql, data_list)
        conn.commit()

    #对账
    cur.execute(f"SELECT COUNT(*) FROM {table_name}")
    db_len = cur.fetchone()[0]

    if db_len == csv_len:
        print(f"对账通过，共 {db_len} 条数据")
        print("导入程序执行完毕")
    else:
        print(f"对账失败，数据库中有 {db_len} 条数据，csv中有 {csv_len} 条数据")
        sys.exit(1)

# 断开连接收尾
except Exception as e:
    conn.rollback()
    print(f"数据导入失败，错误信息: {e}")
    sys.exit(1)
finally:
    cur.close()
    conn.close()
