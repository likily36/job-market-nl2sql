-- ============================================================================
--  招聘市场数据智能问数平台  ·  DWS 层
--  城市 × 岗位类别 薪资聚合表
-- ============================================================================
--  目标表 : job_market.dws_city_salary
--  上游   : dwd_job_info（3219 行，DWD 层）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收通过（2026-11-09 首版 / 2026-11-10 数据扩容至 3219 条后重放验证）
--
--  产出量 : 20 行 = 5 城市 × 4 类别，全部有数据（无空格子）
--           样本合计 1892 条（数据岗 2162 条中薪资可用，面议等排除）
--           各城样本：北京 839 / 上海 698 / 深圳 203 / 成都 106 / 武汉 46
--  数值区间: avg_salary    148.33 ~ 338.62（20 格均值 213.14）
--            median_salary 110.00 ~ 350.00
--  单点锚点: 北京-算法      361 / 338.62 / 350.00
--            上海-算法      231 / 304.87 / 300.00
--            深圳-算法       73 / 279.32 / 250.00
--            北京-数据分析   335 / 215.95 / 204.00
--            成都-算法       19 / 218.68 / 175.00   ← 均值-中位差 43.68，右偏样本
--            武汉-数据开发    3 / 148.33 / 110.00   ← 最小格子，不可单独下结论
--
--  口径（五条件，缺一不可）：
--    is_data_job = 1
--    AND work_city IN ('北京','上海','深圳','成都','武汉')   -- 排除「全国」填充岗
--    AND salary_type <> '面议'                               -- 面议 134 条排除
--    AND salary_min IS NOT NULL                              -- 防御式空值过滤
--    AND salary_min > 0                                      -- 「0-50/天」的下限 0 表示未知
--
--  日薪算法：(salary_min + salary_max) / 2
--    区间 200-400 → 300（中点）
--    单值 150     → 150（实测 189/189 条 min=max，中点自动退化为原值）
--    → 两种形态共用同一公式，无需 CASE WHEN 区分
--
--  为什么均值 + 中位数双报：
--    薪资分布右偏，均值会被头部算法岗拉高。实测差距最大的三格：
--      成都-算法      218.68 vs 175.00（差 43.68，n=19）
--      武汉-数据开发  148.33 vs 110.00（差 38.33，n=3）
--      武汉-数据分析  181.35 vs 150.00（差 31.35，n=26）
--    小样本格子单报均值会误导。
--    引用时须同时写样本量，样本 < 10 的格子不作独立结论。
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 00-0  指定默认库（必须放在最前面）
-- ----------------------------------------------------------------------------
--  没有这一行，在 DBeaver 里「打开文件」方式执行会报：
--    SQL 错误 [1046] [3D000]: No database selected
--  原因：脚本里的表名不带库名前缀，而编辑器没有默认 schema 上下文。
--  写进脚本而不是靠 DBeaver 设置 → 脚本自包含，换机器/换工具都能跑。
use job_market;

-- ============================================================================
-- 00  建表（DROP + CREATE，天然幂等）
-- ============================================================================
--  所有列都需要非空,抵挡脏数据.
--  DECIMAL,相较于FLOAT更适合精确存储,没有浮点误差,适用于金额财务等.
DROP TABLE IF exists dws_city_salary;
create table dws_city_salary(
	id INT not null primary key AUTO_INCREMENT COMMENT '自增主键',
	work_city VARCHAR(10) not null COMMENT '工作城市',
	job_category VARCHAR(20) not NULL COMMENT '岗位类别',
	job_cnt INT not null COMMENT '有效薪资样本数',
	avg_salary DECIMAL(7,2) not null COMMENT '平均日薪',
	median_salary DECIMAL(7,2) not null COMMENT '中位日薪',
	etl_load_time DATETIME not NULL default CURRENT_TIMESTAMP COMMENT 'ETL加载时间',
	UNIQUE KEY uk_city_category (work_city, job_category))
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci; 

-- ============================================================================
-- 01  数据插入
-- ============================================================================
-- CTE-base里将原始表里存在日薪区间|面议等,清洗出可用日薪数据
-- CTE-ranked将数据分组排序,再分别命名rn 组内按薪资排序后的行号|n：分组总条数
-- 中位数计算,取出数据分组的中间一位或两位,取平均值
INSERT INTO dws_city_salary(work_city,job_category,job_cnt,avg_salary,median_salary)
	WITH base AS(
		SELECT
			work_city,
			job_category,
			job_url,
			(salary_min + salary_max)/2 AS salary_val
		FROM dwd_job_info
		WHERE is_data_job = 1
			AND work_city IN ('北京','上海','深圳','成都','武汉')
			AND salary_type <> '面议'
			AND salary_min IS NOT NULL
			AND salary_min > 0
	),
	ranked AS(
		SELECT
			work_city,
			job_category,
			job_url,
			salary_val,
			ROW_NUMBER() OVER (PARTITION BY work_city, job_category ORDER BY salary_val) AS rn,
			COUNT(*) OVER (PARTITION BY work_city, job_category) AS n
		FROM base
	)
	SELECT
		work_city,
		job_category,
		COUNT(DISTINCT job_url) AS job_cnt,
		ROUND(AVG(salary_val), 2) AS avg_salary,
		AVG(CASE WHEN rn IN (FLOOR((n+1)/2), CEIL((n+1)/2)) THEN salary_val END) AS median_salary
	FROM ranked
	GROUP BY work_city, job_category;

-- ============================================================================
-- 02  验收（重跑后逐条核对注释里的锚点）
-- ============================================================================

-- ① 总量：应 20 行 / 样本和 1220
SELECT COUNT(*) AS rows_all, SUM(job_cnt) AS sum_cnt FROM dws_city_salary;

-- ② 结构：应 5 行，每行 cats=4（无空格子）
SELECT work_city, COUNT(*) AS cats, SUM(job_cnt) AS city_cnt
FROM dws_city_salary GROUP BY 1 ORDER BY city_cnt DESC;
-- 应：北京 4/523、上海 4/454、深圳 4/141、成都 4/69、武汉 4/33

-- ③ 单点对账（四角：最大样本、次大样本、右偏样本、最小样本）
SELECT work_city, job_category, job_cnt, avg_salary, median_salary
FROM dws_city_salary
WHERE (work_city='北京' AND job_category='算法')
   OR (work_city='上海' AND job_category='算法')
   OR (work_city='成都' AND job_category='算法')
   OR (work_city='武汉' AND job_category='数据开发')
ORDER BY work_city;
-- 北京-算法   239 / 340.30 / 350.00
-- 上海-算法   165 / 300.45 / 300.00
-- 成都-算法    15 / 236.00 / 190.00
-- 武汉-数据开发  3 / 148.33 / 110.00

-- ④ 反向检查：四项都应为 0
SELECT SUM(job_cnt <= 0)                          AS bad_cnt,
       SUM(avg_salary <= 0 OR median_salary <= 0) AS bad_salary,
       SUM(avg_salary > 2000)                     AS bad_avg,
       SUM(median_salary > avg_salary * 2)        AS bad_median
FROM dws_city_salary;
-- 逻辑说明：日薪不可能 ≤0 或 >2000（DWD 层实测上限）；
--           中位数不可能超过均值 2 倍（均值必被极值抬高，不会反过来）

-- ⑤ 唯一键生效：应 20（= 行数，说明无重复）
SELECT COUNT(DISTINCT CONCAT(work_city,'|',job_category)) AS uniq FROM dws_city_salary;

-- ⑥ 右偏证据校验：差距最大的必须恰好是这 3 格
SELECT work_city, job_category, job_cnt, avg_salary, median_salary,
       ROUND(avg_salary - median_salary, 2) AS gap
FROM dws_city_salary ORDER BY ABS(avg_salary - median_salary) DESC LIMIT 3;
-- 武汉-数据分析 51.88 / 成都-算法 46.00 / 武汉-算法 43.75
		
		
		
        
		
		