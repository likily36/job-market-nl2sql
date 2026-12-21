-- ============================================================================
--  招聘市场数据智能问数平台  ·  DWS 层
--  岗位-技能聚合表（dws_category_skill）建表与回填脚本
-- ============================================================================
--  目标表 : job_market.dws_category_skill
--  上游   : dwd_job_skill（6666 行）+ dwd_job_info（3219 行）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收通过（2026-11-06 首版 / 2026-11-10 数据扩容至 3219 条后重放验证）
--
--  产出量 : 118 行
--           推导：4 类别 × 34 技能 = 136 个理论组合
--                 − 18 个「该类别无岗位提及」的零组合 = 118 行
--           分布：数据开发 33 / 算法 32 / 数据分析 30 / 数据运营 23
--                 （其中 soft 技能 23 行，hard 95 行）
--  分母锚点: 数据分析 984 / 算法 805 / 数据运营 216 / 数据开发 157
--  数值区间: penetration 0.10% ~ 74.41%（均值 10.65%）
--  单点锚点: 算法-python      599/805 = 74.41%
--            数据分析-excel   625/984 = 63.52%
--            数据开发-sql      98/157 = 62.42%
--            数据运营-sql      99/216 = 45.83%
--
--  执行顺序：00 建表  →  01 INSERT填充数据  →  02 验收
--  幂等性  : 00 用 DROP+CREATE，重跑即重建，结果恒定
--
--  设计原则（踩坑总结，改词表前请先读）：
--    D1  INSERT前先将分母聚合,通过SELECT计算出category_total。
--    D2  INSERT插入数据时,使用WITH tc AS ()将分母聚合表联合进以下主SELECT语句。
--    D3  两条 INSERT 拼不出完整行,注意想以此思路插入数据时,将一个SELECT语句容易另一者。
--    D4  dws_category_skill建表目的为解决总榜被算法岗带偏问题,以及给 NL2SQL 降复杂度 
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 00-0  指定默认库（必须放在最前面）
-- ----------------------------------------------------------------------------
--  没有这一行，在 DBeaver 里「打开文件」方式执行会报：
--    SQL 错误 [1046] [3D000]: No database selected
--  原因：脚本里的表名不带库名前缀，而编辑器没有默认 schema 上下文。
--  写进脚本而不是靠 DBeaver 设置 → 脚本自包含，换机器/换工具都能跑。

USE job_market;

-- ============================================================================
-- 00  建表（DROP + CREATE，天然幂等）
-- ============================================================================
--  所有列都需要非空,特别是penetration,存在NULL会让查询数据的结果存在错误并无从知晓
--  etl_load_time NOT NULL：加载时间必须有值，让约束替你挡脏数据。
drop table if exists dws_category_skill;

create table dws_category_skill(
	id INT not null primary key AUTO_INCREMENT COMMENT '自增主键',
	job_category VARCHAR(20) not NULL COMMENT '岗位类别',
	skill_name VARCHAR(50) not NULL COMMENT '技能名',
	skill_type VARCHAR(20) not NULL COMMENT 'hard/soft',
	job_cnt INT not NULL COMMENT '该类别中提到的技能岗位数',
	category_total INT not NULL COMMENT '该类别总岗位数(含零技能岗位)',
	penetration DECIMAL(5,2) not NULL COMMENT '渗透率%,保留两位',
	etl_load_time DATETIME not NULL default CURRENT_TIMESTAMP COMMENT 'ETL加载时间',
	UNIQUE KEY uk_category_skill (job_category, skill_name) COMMENT '同一类别同一技能只能一行')
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci; 

-- ============================================================================
-- 01  数据插入
-- ============================================================================
-- category_total来源于WITH AS()里的SELECT
-- JOIN ON连接dwd_job_info与tc,串通条件为job_url = job_url与job_category = job_category
INSERT INTO dws_category_skill
    (job_category, skill_name, skill_type, job_cnt, category_total, penetration)   
WITH tc AS (
    SELECT job_category, COUNT(DISTINCT job_url) AS category_total
    FROM dwd_job_info
    WHERE is_data_job = 1
    GROUP BY job_category
)
SELECT
    i.job_category,
    s.skill_name,
    s.skill_type,
    COUNT(DISTINCT s.job_url)                                          AS job_cnt,
    tc.category_total,                                                 
    ROUND(COUNT(DISTINCT s.job_url) * 100.0 / tc.category_total, 2)    AS penetration
FROM dwd_job_skill s
JOIN dwd_job_info i ON i.job_url = s.job_url
JOIN tc            ON tc.job_category = i.job_category
WHERE i.is_data_job = 1
GROUP BY i.job_category, s.skill_name, s.skill_type, tc.category_total;

-- ============================================================================
-- 02  验收（重跑后核对以下数字）
-- ============================================================================

-- ① 行数应该等于 118
SELECT COUNT(*) FROM dws_category_skill;

-- ② 分母校验：每类的 category_total 必须和中控数字完全一致
SELECT DISTINCT job_category, category_total FROM dws_category_skill ORDER BY 1;
-- 应输出：数据分析 984 / 数据开发 157 / 数据运营 216 / 算法 805

-- ③ 抽样对账：算法岗 python 必须是 599 条 / 74.41%
SELECT * FROM dws_category_skill
WHERE job_category='算法' AND skill_name='python';

-- ④ 成品预览
SELECT job_category, skill_name, job_cnt, category_total, penetration
FROM dws_category_skill ORDER BY job_category, penetration DESC;
