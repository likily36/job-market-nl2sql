-- ============================================================================
--  招聘市场数据智能问数平台  ·  ADS 层
--  总览指标宽表（单行）—— NL2SQL「全局类」问题的首选表
-- ============================================================================
--  目标表 : job_market.ads_job_overview
--  上游   : dwd_job_info（计数与薪资明细）、dwd_job_skill（技能种数）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收（2026-11-13 首版）
--
--  产出量 : 1 行 × 9 个指标（stat_date 为统计日期，其余为数值）
--
--  验收锚点（每个数字都能用一条 SQL 复现）：
--    total_jobs        3219   全库岗位数               COUNT(*)
--    data_jobs         2162   is_data_job=1
--    highconf_jobs     1397   is_data_job=1 AND category_confidence='高'
--    salary_valid_cnt  1903   数据岗薪资可用（口径见下，不含城市过滤）
--    avg_salary      247.38   AVG((salary_min+salary_max)/2)
--    median_salary   225.00   窗口函数取中位（ROW_NUMBER + COUNT OVER）
--    negotiable_rate  11.98   259/2162，百分数
--    city_cnt             5   COUNT(DISTINCT work_city)，排除「全国」
--    skill_cnt           34   dwd_job_skill 的 COUNT(DISTINCT skill_name)
--
--  口径（写全 WHERE，不写「五条件」这类简称）：
--    ▸ 薪资可用（本表口径，全库画像）：
--        is_data_job=1 AND salary_type<>'面议'
--        AND salary_min IS NOT NULL AND salary_min>0
--        结果 1903 条 / 均值 247.38 / 中位 225
--      ⚠ 城市表 ads_city_summary 才加 work_city IN ('北京','上海','深圳','成都','武汉')
--        → 1892 条 / 246.91，两个口径不可混用
--    ▸ 面议率：is_data_job=1 中 salary_type='面议' 的占比 = 259/2162 = 11.98%
--        存百分数，不存小数（0.13 会被下游读成 0.13%）
--    ▸ 中位数为什么不能从 DWS 拿：均值可以 SUM(cnt*avg)/SUM(cnt) 加权复原，
--      中位数不行 —— 分组中位数的平均 ≠ 全体中位数，必须回明细算
--
--  设计约定：
--    1) 单行表用「骨架行 + 逐列 UPDATE」：一行一个指标，排错时一眼定位
--    2) 指标列 NOT NULL DEFAULT 0：骨架期 0 表示「还没算」，全表杜绝 NULL
--    3) 重跑幂等：DROP + CREATE 开头，骨架行不会重复插入
--    4) SELECT * FROM ads_job_overview 是安全操作 —— 只有一行，NL2SQL 不会炸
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
--  DECIMAL,相较于FLOAT更适合精确存储,没有浮点误差,适用于金额财务等.
DROP TABLE IF EXISTS ads_job_overview;
create table ads_job_overview(
	id INT not null primary key AUTO_INCREMENT COMMENT '自增主键',
	stat_date DATE not null default (CURDATE()) COMMENT '统计日期',
	total_jobs INT not null DEFAULT 0 COMMENT '全库岗位数',
	data_jobs INT not null DEFAULT 0 COMMENT '数据岗位',
	highconf_jobs INT not null DEFAULT 0 COMMENT '高置信数据岗位数',
	salary_valid_cnt INT not null DEFAULT 0 COMMENT '数据岗薪资可用样本(四条件过滤后)',
	avg_salary DECIMAL(7,2) not null DEFAULT 0 COMMENT '数据岗平均日薪',
	median_salary DECIMAL(7,2) not null DEFAULT 0 COMMENT '数据岗中位日薪',
	negotiable_rate DECIMAL(5,2) not null DEFAULT 0 COMMENT '面议率(%)',
	city_cnt INT not null DEFAULT 0 COMMENT '覆盖城市数(不含[全国])',
	skill_cnt INT not null DEFAULT 0 COMMENT '技能种数(来源:dwd_job_skill)',
	UNIQUE KEY uk_stat_date (stat_date))
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================================
-- 01  INSERT建行骨架
-- ============================================================================
--  先INSERT造行，再UPDATE填列.
insert into ads_job_overview (stat_date) VALUES (CURDATE());	 

-- ============================================================================
-- 02  UPDATE填入数据
-- ============================================================================
--  先INSERT造行，再UPDATE填列.
-- 
-- 插入'全库岗位数'数据
UPDATE ads_job_overview SET total_jobs = (SELECT COUNT(*) FROM dwd_job_info);
-- 插入'数据岗位'数据
update ads_job_overview set data_jobs = (select COUNT(*) from dwd_job_info where is_data_job = 1);
-- 插入'高置信数据岗位数'数据
UPDATE ads_job_overview SET highconf_jobs = (SELECT COUNT(*) FROM dwd_job_info where category_confidence = '高' and is_data_job = 1);
-- 插入'数据岗薪资可用样本(四条件过滤后)'数据
UPDATE ads_job_overview SET salary_valid_cnt = (SELECT COUNT(*) FROM dwd_job_info where is_data_job = 1 AND salary_type <> '面议' AND salary_min IS NOT null AND salary_min > 0);
-- 插入'数据岗平均日薪'数据
UPDATE ads_job_overview SET avg_salary = (SELECT AVG((salary_min + salary_max)/2) FROM dwd_job_info where is_data_job = 1 AND salary_type <> '面议' AND salary_min IS NOT null AND salary_min > 0);
-- 插入'数据岗中位日薪'数据
UPDATE ads_job_overview SET median_salary = (SELECT AVG(sal_mid) FROM (
        SELECT
            sal_mid,
            ROW_NUMBER() OVER (ORDER BY sal_mid) AS rn,
            COUNT(*) OVER () AS total_cnt
        FROM (
            SELECT (salary_min + salary_max)/2 AS sal_mid
            FROM dwd_job_info
            WHERE is_data_job = 1
              AND salary_type <> '面议'
              AND salary_min IS NOT NULL
              AND salary_min > 0
        ) t1
    ) t2
    WHERE rn IN (FLOOR((total_cnt + 1)/2), CEIL((total_cnt + 1)/2)));
-- 插入'面议率(%)'数据
UPDATE ads_job_overview SET negotiable_rate = (SELECT (COUNT(CASE WHEN salary_type = '面议' THEN job_url END) / COUNT(*))*100 FROM dwd_job_info where is_data_job = 1);
-- 插入'覆盖城市数(不含[全国])'数据
UPDATE ads_job_overview SET city_cnt = (SELECT COUNT(distinct (case when work_city <> '全国' then work_city END)) FROM dwd_job_info);
-- 插入'技能种数(来源:dwd_job_skill)'数据
UPDATE ads_job_overview SET skill_cnt = (SELECT COUNT(distinct skill_name) FROM dwd_job_skill);














