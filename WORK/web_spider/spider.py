import requests
import csv
import time
import random

from lxml import html
from pathlib import Path
from urllib.parse import urlparse, urlunparse, quote, unquote

# 常量模板
BASE_URL_3 = "https://www.shixiseng.com/interns?page={page}&type=intern&keyword={keyword}&area={area}&months={months}&days={days}&degree={degree}&official={official}&enterprise={enterprise}&salary={salary}&publishTime={publishTime}&sortType={sortType}&city={city}&internExtend="
CSV_FILE = Path(__file__).resolve().parent.parent / "csv_data" / "professional_data.csv"
CSV_DIR = CSV_FILE.parent


# 列表页参数,用于构建多层切片
city_list = ["武汉","上海","北京","深圳","成都"]                    # 城市列表
keyword_list = ["数据分析","数据开发","大数据",
                "数据仓库","商业分析","算法",
                "机器学习","数据挖掘","ETL","数据运营"]             # 职业关键词列表

params = {
    "page": 15,                      # 翻页上限：每页20条，单切片15页=300条（实测热门切片12页仍满，故提到15）
    "area": "",                     # 地区,不限则为空值,如:%E6%B1%9F%E5%B2%B8%E5%8C%(江岸区)
    "city": "%E6%AD%A6%E6%B1%89",   # 武汉的url编码
    "keyword": "",                  # 搜索关键词,不限则为空值,如:数据分析师
    "months": "",                   # 实习时长,不限则为空值,一个月:1|两个月:2|三个月:3|三个月以上:4
    "days": "",                     # 每周工作天数,不限则为空值,一天:1|两天:2|三天:3|四天:4|五天:5|六天及以上:6
    "degree": "",                   # 学历要求,不限则为空值,如:大专:%E5%A4%A7%E4%B8%93|本科:%E6%9C%AC%E7%A7%91|硕士:%E7%A1%95%E5%A3%AB|博士:%E5%8D%9A%E5%A3%AB
    "official": "",                 # 转正机会,不限则为空值,如:提供转正:entry|不提供转正:noentry|面议:notsure
    "enterprise": "",               # 企业筛选,不限则为空值,如:知名企业:china500
    "sortType": "",                 # 排序方式,默认则为空值,最新为:zj
    "salary": "",                   # 日薪范围,不限:-0|100以下:0-100|100-150:100-150|150-200:150-200|200-300:200-300|300以上:300-
    "publishTime": ""               # 发布时间,不限则为空值,如:一天内:day|一周内:wek|一月内:mon
}

#UA列表,用于随机选择User-Agent,避免被网站封禁
USER_AGENT_LIST = [
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/129.0.0.0 Safari/537.36 Edg/129.0.0.0",
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:131.0) Gecko/20100101 Firefox/131.0"
]

# 模拟浏览器请求头, 避免被站点拒绝 / 拿到异常页面
HEADERS = {
    "Accept-Language": "zh-CN,zh;q=0.9",
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8",
    "Referer": "https://www.shixiseng.com/intern"
}

# 发送请求, 获取热门职业数据
def fetch(url):
    outcome = None   # 必须初始化！
    
    for i in range(5):                           # 最多试5次
        try:
            time.sleep(random.randrange(1, 4))   # 等待1-3秒后再发送请求，避免过于频繁            
            headers = HEADERS.copy()
            headers["User-Agent"] = random.choice(USER_AGENT_LIST)
            outcome = requests.get(url, headers=headers, timeout=60)           
            outcome.raise_for_status()  # 新增：校验HTTP状态码，错误就抛异常
            break
        except requests.exceptions.RequestException as e:
            print(f"第{i+1}次请求失败, 错误信息: {e}, 5秒后重试...")
            time.sleep(5)                        # 等待5秒后重试
        
    #次数计算
    if outcome is not None:
        return outcome
    else:
        print(f"{url} 请求失败，已达到最大重试次数,跳过该链接")
        return None  # 返回None表示请求失败


# 解析数据,获取职业详情
def get_profession_info(profession_info_urls, crawled_urls, keyword, city):
    professional_data = []
    skipped_http = 0    #跳过请求次数初始化

    # 在 get_profession_info 循环里，拿到 url 后清洗
    for url in profession_info_urls:

        # 清洗url，去掉query和fragment部分，避免重复请求同一页面
        parsed = urlparse(url)
        clean_url = urlunparse((parsed.scheme, parsed.netloc, parsed.path, "", "", ""))
        # 查打卡本：已经爬过就跳过
        if clean_url in crawled_urls:
            print(f"跳过已爬取岗位: {clean_url}")
            skipped_http += 1  # 跳过请求+1
            continue
        
        print(f"发送请求({url}), 获取职业详情数据 . . .")
        response = fetch(url)
        #如果返回的是None,说明5次请求失败,跳过该链接
        if response is None:
            print(f"请求({url})失败，跳过该链接")
            continue   
        
        # 解析数据，获取职业详情
        professional_doc = html.fromstring(response.text)
            # 职业名称
        professional_name = professional_doc.xpath("//div[@class='new_job_name']/span/text()")
            #刷新时间
        professional_refresh_time = professional_doc.xpath("//div[@class='job_date']/span[@class='cutom_font']/text()")       
            # 公司名
        company_name = professional_doc.xpath("//div[@class='com_intro']/a[2]/text()")
            # 职业薪资
        professional_salary = professional_doc.xpath("//span[@class='job_money cutom_font']/text()")
            # 职业工作地点
        professional_workplace = professional_doc.xpath("//span[@class='job_position']/@title")
            # 周工时要求
        professional_weekly_worktime = professional_doc.xpath("//span[@class='job_week cutom_font']/text()")
            # 学历要求
        educational_requirement = professional_doc.xpath("//span[@class='job_academic']/text()")
            # 实习时长
        internship_duration = professional_doc.xpath("//span[@class='job_time cutom_font']/text()")
            # 职位优势
        professional_advantage = professional_doc.xpath("//div[@class='job_good_list']/span/text()")
        professional_advantages = ' | '.join(adv.strip() for adv in professional_advantage)   
            # 职业描述
        professional_description_list = professional_doc.xpath("//div[@class='job_detail']//text()")
                #网页中的换行符是\u2028和\u2029,需要替换为\n,并去掉多余空格
        professional_description = "\n".join(seg.strip().replace("\u2028", "\n").replace("\u2029", "\n")
                                            for seg in professional_description_list if seg.strip()
                                            )

    # 返回职业列表详情 -- 以字典形式返回

        professional_data.append({
            "职业名称": professional_name[0].strip() if professional_name else "",
            "刷新时间": professional_refresh_time[0].strip() if professional_refresh_time else "",
            "公司名": company_name[0].strip() if company_name else "",
            "职业薪资": professional_salary[0].strip() if professional_salary else "",
            "职业工作地点": professional_workplace[0].strip() if professional_workplace else "",
            "周工时要求": professional_weekly_worktime[0].strip() if professional_weekly_worktime else "",
            "学历要求": educational_requirement[0].strip() if educational_requirement else "",
            "实习时长": internship_duration[0].strip() if internship_duration else "",
            "职位优势": professional_advantages if professional_advantages else "",
            "职业描述": professional_description if professional_description else "",
            "详情URL": clean_url,
            "来源关键词|城市": f"{unquote(keyword)} | {unquote(city)}"
        })
        # 爬成功了，打个勾,加到列表里面
        crawled_urls.add(clean_url)
    return professional_data, skipped_http

# 保存职业数据为csv文件
def save_professional_data(professional_data):
    CSV_DIR.mkdir(parents=True, exist_ok=True)  # 创建文件夹,以防没有
    #判断文件是否存在,避免重复写入
    file_exists = CSV_FILE.exists()

    with open(CSV_FILE, mode="a", newline="", encoding="utf-8-sig") as csvfile:
        writer = csv.DictWriter(csvfile, fieldnames=[
            "职业名称", "刷新时间", "公司名", "职业薪资", "职业工作地点", 
            "周工时要求", "学历要求", "实习时长", "职位优势", "职业描述", "详情URL", "来源关键词|城市"
            ])
        # 只有文件不存在时才写入表头,避免重复写入
        if not file_exists:
            writer.writeheader() # 写入表头
        writer.writerows(professional_data) # 写入数据



# 主函数，定义核心逻辑
def main():    
    professional_data = []
    total_http = 0    # 总请求次数
    success_http = 0  # 成功请求次数
    total_skip = 0    # 初始化跳过总数                    
    
    #设定一个集合,用于存储已经爬取过的详情URL,避免重复爬取
    crawled_urls = set()
        # 如果CSV文件已存在，就读取所有历史URL
    if CSV_FILE.exists():
        with open(CSV_FILE, mode="r", encoding="utf-8-sig") as f:
            reader = csv.DictReader(f)
            for row in reader:
                # 把历史详情URL加入集合
                if row.get("详情URL"):
                    crawled_urls.add(row["详情URL"])

    for city in city_list:
        params["city"] = quote(city)
        for keyword in keyword_list:
            params["keyword"] = quote(keyword)
            print(f"\n正在爬取城市: {city}, 职业关键词: {keyword} 的热门职业数据 . . .")
            # 提取热门职业的列表页面
            for page_num in range(1, params["page"] + 1):   
                temp_params = params.copy()                 #  局部复制，不污染全局params
                temp_params["page"] = page_num
                url = BASE_URL_3.format(**temp_params)      #  不再传重复page
                print(f"发送请求, 获取实习僧热门职业数据 (第{page_num}页) . . .")
                response = fetch(url)
                total_http += 1  # 总请求+1

                if response is None:
                    print(f"[严重]请求({url})多次爬取失败，停止爬取")
                    break

                success_http += 1 # 成功请求+1
                print(f"实习僧热门职业数据获取成功 (第{page_num}页) . . .")
                # 2. 解析数据，获取职业列表
                response_doc = html.fromstring(response.text)
                    # 获取职业详情url列表
                profession_urls = response_doc.xpath("//a[@class='title ellipsis font']/@href")
                    # 获取职业详情数据       
                if not profession_urls:
                    print(f"【第{page_num}页没有匹配岗位，结束翻页】")
                    break
                # 3. 获取数据,并统计总请求数和成功请求数
                page_detail_list, skipped_num = get_profession_info(profession_urls , crawled_urls, keyword, city)
                # 统计总请求数、成功请求数和跳过请求数
                total_http += len(profession_urls)  # 总请求数 = 岗位链接的数量
                success_http += len(page_detail_list)  # 成功数 = 成功拿到详情的数量
                total_skip += skipped_num  # 跳过请求数 = 跳过的岗位链接数量
                # 将获取到的详情数据添加到列表中
                professional_data.extend(page_detail_list)  

                # 4. 保存当页数据，保存为csv文件
                save_professional_data(page_detail_list)
                print(f"第{page_num}页职业详情数据写入csv文件成功!!!")


    # for 循环结束后，在这里统一打印
    print("\n========爬取统计信息========")
    print(f"总HTTP请求次数: {total_http}")
    print(f"成功请求次数: {success_http}")
    print(f"失败请求次数: {total_http - success_http - total_skip}")
    print(f"一共获取岗位数据: {len(professional_data)} 条")
    print(f"一共跳过请求次数: {total_skip}")

# 当本py文件被直接运行时，才执行下面代码；被别的文件import导入时，不会执行
if __name__ == "__main__":
    main()