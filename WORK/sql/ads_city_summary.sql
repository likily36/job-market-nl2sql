-- ============================================================================
--  招聘市场数据智能问数平台  ·  ADS 层
--  城市维度汇总表（5 行）—— NL2SQL「哪个城市薪资高」类问题的首选表
-- ============================================================================
--  目标表 : job_market.ads_city_summary
--  上游   : dwd_job_info（岗位/薪资/类别），不依赖技能表
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收（2026-11-19 首版）
--
--  产出量 : 5 行 = 5 个城市（北京/上海/深圳/成都/武汉），一城市一行
--
--  验收锚点：
--    城市   data_job_cnt  salvalid  avg      median   top_category
--    北京       946         839    268.28   250.00   算法
--    上海       794         698    241.66   225.00   数据分析
--    深圳       234         203    231.62   200.00   数据分析
--    成都       114         106    171.26   165.00   数据分析
--    武汉        61          46    178.48   142.50   数据分析
--    ----------------------------------------------------------------------
--    Σ        2149        1892
--
--  交叉校验：
--    Σ salary_valid_cnt = 1892 = dws_city_salary 的 20 格样本合计
--    ads_job_overview.salary_valid_cnt = 1903，与本表差 11 条
--      → 差的正是 work_city='全国' 的数据岗，被本表第五条过滤掉（见口径 5.1）
--      两张表数字不同，各自都对
--    top_category：北京=算法，其余=数据分析；全量口径与薪资可用口径结论一致
--
--  口径（本表是全项目唯一使用「五条件」的 ADS 表）：
--    ▸ 五条件：is_data_job=1
--        AND work_city IN ('北京','上海','深圳','成都','武汉')
--        AND salary_type<>'面议' AND salary_min IS NOT NULL AND salary_min>0
--      → 排除 35 条「全国」填充岗（口径 5.1），薪资样本 1892 条
--    ▸ data_job_cnt【全量数据岗】：只带 is_data_job=1 + 五城，绝不加薪资条件
--        → 946/794/234/114/61；若加薪资条件会塌成 salvalid，这一列就废了
--    ▸ salary_valid_cnt / avg / median【薪资可用子集】：五条件齐全
--    ▸ top_category：按 (城市, 类别) 计数，再用
--        ROW_NUMBER() OVER (PARTITION BY work_city ORDER BY 计数 DESC, job_category)
--        取 rn=1；第二排序键保证并列时结果稳定、重放可复现
--    ▸ median：PARTITION BY work_city 开窗编号，取 rn IN (FLOOR((n+1)/2),
--        CEIL((n+1)/2)) 再 AVG；武汉 46 条是偶数，精确值 142.50，别写成 143
--
--  ⚠ 本表踩过的坑（重跑前必读）：
--    1) 1062 Duplicate entry '深圳'：JOIN city_cnt 时 ON 写成 c.work_city=s.work_city，
--       条件里没有新加入表 cc 的任何列 → 退化成 CROSS JOIN，5×6=30 行，撞主键。
--       规则：JOIN 的 ON 必须出现新表的列；写完扫一眼有没有 cc.
--       这类错不报语法错，只有主键能拦住 —— 主键就是数据质量的最后一道护栏
--    2) city_cnt 漏五城过滤 → 混进「全国 13」；SELECT DISTINCT 修饰的是整个
--       SELECT 列表，不是修饰单列，且 GROUP BY 已保证唯一，distinct 属误导
--    3) data_job_cnt 曾被薪资四条件裁成 salvalid（条件放在 base 最底层），
--       与 ads_category_summary「块1不能加薪资条件」是同一个坑
--
--  设计约定：
--    1) INSERT...SELECT 整行生成 → 全列 NOT NULL，无骨架行
--    2) work_city 主键；重跑幂等靠 DROP + CREATE
--    3) 消费端排序自行 ORDER BY salary_valid_cnt DESC
--    4) 城市维度一律用 work_city，不用 source_city（采集参数 ≠ 实际工作地）
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 00-0  指定默认库（必须放在最前面，DBeaver「打开文件执行」否则报 1046）
-- ----------------------------------------------------------------------------
use job_market;

-- ============================================================================
-- 00  建表（DROP + CREATE，天然幂等）
-- ============================================================================
drop table if exists ads_city_summary;
create table ads_city_summary(
	work_city VARCHAR(10) not null primary key COMMENT '城市',
	data_job_cnt INT not NULL COMMENT '该城市数据岗数',
	salary_valid_cnt INT not NULL COMMENT '薪资可用样本',
	avg_salary DECIMAL(7,2) not NULL COMMENT '平均日薪',
	median_salary DECIMAL(7,2) not NULL COMMENT '中位日薪',
	top_category VARCHAR(20) not NULL COMMENT '该城市最招的类别',
	etl_load_time DATETIME not NULL default CURRENT_TIMESTAMP COMMENT 'ETL加载时间')
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci; 

-- ============================================================================
-- 01  数据插入（4 个 CTE，各司其职，最后按城市 1:1 拼接）
-- ============================================================================
-- 粒度隔离：base = 薪资可用岗位(五条件)；city_cnt = 全量数据岗(不带薪资条件)
INSERT INTO ads_city_summary(work_city,data_job_cnt,salary_valid_cnt,avg_salary,median_salary,top_category)
WITH base AS(
	select job_url,
		   work_city,
		   job_category,
		   (salary_min + salary_max)/2 as salary_val
	from dwd_job_info
	where is_data_job = 1
		  AND work_city IN ('北京','上海','深圳','成都','武汉')
		  AND salary_type <> '面议'
		  AND salary_min IS NOT NULL
		  AND salary_min > 0
	group by work_city,job_url,job_category
),
city_cnt as (
	select
		work_city,
		COUNT(job_url) as data_job_cnt
	from dwd_job_info
	where is_data_job = 1
	  and work_city IN ('北京','上海','深圳','成都','武汉')
	group by work_city),
city_salary_stat AS (
	SELECT 
		work_city,
		COUNT(salary_val) AS salary_valid_cnt,
		ROUND(AVG(salary_val),2) AS avg_salary,
		AVG(CASE WHEN rn IN (FLOOR((total_n+1)/2), CEIL((total_n+1)/2)) THEN salary_val END) AS median_salary
		FROM (
			SELECT 
				work_city,
				job_url,
				salary_val,
				ROW_NUMBER() OVER (PARTITION BY work_city ORDER BY salary_val) rn,
				COUNT(*) OVER (PARTITION BY work_city) total_n
			FROM base
		) t
		GROUP BY work_city
),
city_top_category AS (
	SELECT work_city,job_category AS top_category
	FROM (
		SELECT 
			work_city,
			job_category,
			COUNT(job_url) AS job_cnt,
			ROW_NUMBER() OVER (PARTITION BY work_city ORDER BY COUNT(job_url) DESC, job_category) rn
		FROM base
		GROUP BY work_city,job_category
	) t
	WHERE rn=1
)
SELECT 
	s.work_city,
	cc.data_job_cnt,
	s.salary_valid_cnt,
	s.avg_salary,
	s.median_salary,
	c.top_category
FROM city_salary_stat s
JOIN city_top_category c 
  ON s.work_city = c.work_city
join city_cnt cc
  on cc.work_city = s.work_city;
