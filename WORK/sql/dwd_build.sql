-- ============================================================================
--  招聘市场数据智能问数平台  ·  DWD 层
--  岗位明细表（dwd_job_info）建表与清洗脚本
-- ============================================================================
--  目标表 : job_market.dwd_job_info       数据量 : 与 ods_job_info 等行
--  上游   : job_market.ods_job_info（15 列，原始保真）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 补归档（2026-11-10，依据实库结构反推，逻辑与实际数据零差异）
--           2026-11-10 数据扩容至 3219 条后完成首次全量重放，验收通过
--
--  ⚠️ 本脚本是「从 ODS 全量重建 DWD」的入口，与另外两份脚本衔接：
--      执行顺序：dwd_build.sql（本文件）→ dwd_classify.sql → dwd_job_skill.sql
--      本文件建 22 列，第 23 列 category_confidence 由 dwd_classify.sql 的 01 节 ALTER 添加
--      → 因此【不要】在本文件里预先建 category_confidence，否则 classify 的 ALTER 会报列已存在
--
--  设计原则（改清洗逻辑前请先读）：
--    B1  薪资拆解必须先判「面议」再 CAST
--        CAST('薪资面议' AS UNSIGNED) = 0，不是 NULL！
--        漏掉 IF 保护会让 206 条面议变成「0 元/天」，直接污染所有薪资均值。
--    B2  「单值」形态无需单独分支
--        "150/天" 没有 '-'，SUBSTRING_INDEX(...,'-',1) 与 (...,'-',-1) 都返回原串，
--        再取 '/' 前 → 150 与 150，min = max，天然就是单值。
--    B3  source_slice 两侧带空格，必须 TRIM
--        形如 "数据分析 | 武汉"，不 TRIM 会得到 "数据分析 " 和 " 武汉"，
--        后续 WHERE source_city='武汉' 永远匹配不上。
--    B4  job_url 必须 NOT NULL + UNIQUE
--        MySQL 唯一索引对 NULL 不生效；且实测 69 对「同名同公司不同 URL」是真实多条岗位。
--    B5  本层只做「拆解 + 标准化」，不做分类
--        分类与置信度是另一套口径（dwd_classify.sql），职责分离，改一个不影响另一个。
-- ============================================================================


-- ----------------------------------------------------------------------------
-- 00-0  指定默认库
-- ----------------------------------------------------------------------------
USE job_market;


-- ============================================================================
-- 00  建表（DROP + CREATE，天然幂等）
-- ============================================================================

DROP TABLE IF EXISTS dwd_job_info;

CREATE TABLE dwd_job_info (
    id          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '代理主键id',
    job_name    VARCHAR(100) DEFAULT NULL COMMENT '职业名称',
    refresh_time DATETIME    DEFAULT NULL COMMENT '刷新时间',
    company_name VARCHAR(50) DEFAULT NULL COMMENT '公司名称',
    salary_raw  VARCHAR(20)  DEFAULT NULL COMMENT '职业薪资（原始字符串）',
    work_city   VARCHAR(10)  DEFAULT NULL COMMENT '职业工作地点',
    week_day    VARCHAR(10)  DEFAULT NULL COMMENT '周工时要求',
    degree_rep  VARCHAR(10)  DEFAULT NULL COMMENT '学历要求',
    intern_months VARCHAR(10) DEFAULT NULL COMMENT '实习时长',
    advantages  VARCHAR(255) DEFAULT NULL COMMENT '职位优势',
    job_desc    TEXT                      COMMENT '职业描述',
    job_url     VARCHAR(255) NOT NULL     COMMENT '详情URL（业务唯一键）',   -- B4
    source_slice VARCHAR(50) DEFAULT NULL COMMENT '来源关键词 | 城市（原始切片）',
    etl_load_time TIMESTAMP  NULL DEFAULT NULL COMMENT '数据加载时间',
    data_source VARCHAR(50)  DEFAULT NULL COMMENT '数据源',
    -- 以下 7 列为派生列
    salary_min  INT          DEFAULT NULL COMMENT '日薪下限(元)',
    salary_max  INT          DEFAULT NULL COMMENT '日薪上限(元)',
    salary_type VARCHAR(20)  DEFAULT NULL COMMENT '薪资类型：区间/单值/面议',
    source_keyword VARCHAR(50) DEFAULT NULL COMMENT '采集关键词（切片拆分）',
    source_city VARCHAR(50)  DEFAULT NULL COMMENT '采集城市（切片拆分）',
    is_data_job TINYINT      DEFAULT '0' COMMENT '是否数据相关岗位',
    job_category VARCHAR(20) DEFAULT '其他' COMMENT '岗位类别',
    PRIMARY KEY (id),
    UNIQUE KEY uk_job_url (job_url)
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='招聘岗位明细表（DWD）';


-- ============================================================================
-- 01  从 ODS 清洗装载（一条 INSERT 完成 8 个派生列）
-- ============================================================================

INSERT INTO dwd_job_info
    (job_name, refresh_time, company_name, salary_raw, work_city, week_day,
     degree_rep, intern_months, advantages, job_desc, job_url, source_slice,
     etl_load_time, data_source,
     salary_min, salary_max, salary_type, source_keyword, source_city)
SELECT
    -- 15 列原样透传（ODS 保真）
    job_name, refresh_time, company_name, salary_raw, work_city, week_day,
    degree_rep, intern_months, advantages, job_desc, job_url, source_slice,
    NOW(), 'shixiseng',

    -- B1：先判面议再 CAST，否则 '薪资面议' 会被 CAST 成 0
    CASE WHEN salary_raw LIKE '%面议%' THEN NULL
         ELSE CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(salary_raw, '-', 1), '/', 1) AS UNSIGNED)
    END AS salary_min,

    -- B2："150/天" 无 '-' 时 SUBSTRING_INDEX 两侧都返回原串 → min = max
    CASE WHEN salary_raw LIKE '%面议%' THEN NULL
         ELSE CAST(SUBSTRING_INDEX(SUBSTRING_INDEX(salary_raw, '-', -1), '/', 1) AS UNSIGNED)
    END AS salary_max,

    CASE WHEN salary_raw LIKE '%面议%' THEN '面议'
         WHEN salary_raw LIKE '%-%'    THEN '区间'
         ELSE '单值'
    END AS salary_type,

    -- B3：切片拆分必须 TRIM
    TRIM(SUBSTRING_INDEX(source_slice, '|', 1))  AS source_keyword,
    TRIM(SUBSTRING_INDEX(source_slice, '|', -1)) AS source_city

FROM ods_job_info;


-- ============================================================================
-- 02  验收（重跑后核对锚点；数字随数据量变化，需同步更新）
-- ============================================================================
--  以下锚点为 3219 条数据的基准值（2026-11-10 扩容后实测）。

-- ① 行数对账：DWD 必须等于 ODS（应 3219）
SELECT (SELECT COUNT(*) FROM dwd_job_info) AS dwd_rows,
       (SELECT COUNT(*) FROM ods_job_info) AS ods_rows;

-- ② 唯一键：应等于行数（无重复 URL）
SELECT COUNT(DISTINCT job_url) FROM dwd_job_info;

-- ③ 薪资拆解完整性：区间 2312 / 单值 481 / 面议 426（合计 3219）
SELECT salary_type, COUNT(*) cnt,
       SUM(salary_min IS NULL) null_min,
       MIN(salary_min) min_v, MAX(salary_max) max_v
FROM dwd_job_info GROUP BY 1;
-- 面议：null_min 必须 = cnt（全部 NULL）
-- 区间/单值：null_min 必须 = 0

-- ④ B1 回归测试：面议被误 CAST 成 0 的条数（必须为 0）
SELECT COUNT(*) AS faceyi_as_zero FROM dwd_job_info
WHERE salary_type = '面议' AND salary_min IS NOT NULL;

-- ⑤ B3 回归测试：切片拆分残留空格（必须为 0）
SELECT COUNT(*) AS bad_trim FROM dwd_job_info
WHERE source_city LIKE ' %' OR source_city LIKE '% ' 
   OR source_keyword LIKE ' %' OR source_keyword LIKE '% ';

-- ⑥ 单值形态自洽：salary_type='单值' 的 min 必须 = max（违例应为 0）
SELECT COUNT(*) AS bad_dan FROM dwd_job_info
WHERE salary_type = '单值' AND salary_min <> salary_max;

-- ⑦ 切片分布（对照采集配置：5 城 × 10 词）
SELECT source_city, COUNT(*) FROM dwd_job_info GROUP BY 1 ORDER BY 2 DESC;
SELECT source_keyword, COUNT(*) FROM dwd_job_info GROUP BY 1 ORDER BY 2 DESC;
