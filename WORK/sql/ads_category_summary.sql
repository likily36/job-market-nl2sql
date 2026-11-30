-- ============================================================================
--  招聘市场数据智能问数平台  ·  ADS 层
--  类别维度汇总表（4 行）—— NL2SQL「按类别比较」类问题的首选表
-- ============================================================================
--  目标表 : job_market.ads_category_summary
--  上游   : dwd_job_info（岗位/薪资）、dwd_job_skill（技能，需 JOIN 取类别）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收（2026-11-16 首版）
--
--  产出量 : 4 行 = 4 个数据岗类别（不含「其他」），一类别一行
--
--  验收锚点：
--    类别       job_cnt  job_pct  highconf  salvalid  avg      median  skill
--    数据分析     984     45.51     416       877     205.66   190.00   30
--    算法         805     37.23     731       695     316.44   300.00   32
--    数据运营     216      9.99     157       192     205.62   190.00   23
--    数据开发     157      7.26      93       139     222.97   225.00   33
--    ----------------------------------------------------------------------
--    合计        2162     99.99    1397      1903         —        —      —
--
--  交叉校验（与 ads_job_overview 必须咬合）：
--    Σ job_cnt      = 2162 = ads_job_overview.data_jobs
--    Σ highconf_cnt = 1397 = ads_job_overview.highconf_jobs
--    Σ salvalid_cnt = 1903 = ads_job_overview.salary_valid_cnt
--    任一对不上 → 说明两边口径漂移，必须查清再往下走
--
--  口径（三块各一个粒度，缺一不可）：
--    ▸ 块1 全量【岗位粒度】：is_data_job=1，不加薪资条件
--         → job_cnt / highconf_cnt      （984/805/216/157 就是这里来的）
--    ▸ 块2 薪资子集【岗位粒度】：块1 再叠加
--         salary_type<>'面议' AND salary_min IS NOT NULL AND salary_min>0
--         → salary_valid_cnt / avg_salary / median_salary（全库口径，同总览表）
--    ▸ 块3 技能【技能粒度】：dwd_job_skill JOIN dwd_job_info 取类别，
--         COUNT(DISTINCT skill_name)；不与薪资指标共用一个 FROM
--    ▸ job_pct = job_cnt / SUM(job_cnt) OVER () * 100（分母自动等于 2162）
--
--  为什么必须分块（本表最大的坑，已踩过一次）：
--    dwd_job_info 是 1 行/岗位，dwd_job_skill 是 N 行/岗位；
--    JOIN 后粒度变成「技能条目」，全库 3219 → 6666 行。
--    若把薪资指标塞进同一个 FROM，COUNT/AVG 会按技能条数重复加权：
--      算法岗 805 → 2810（膨胀 3.5 倍），均值 316.44 → 323.92
--    规则：一个聚合查询只服务一个粒度，各自算完再按 job_category 1:1 拼。
--
--  设计约定：
--    1) INSERT...SELECT 整行生成，无骨架行 → 列用 NOT NULL（不加 DEFAULT 0，
--       避免 0 被误读为「真实值为零」；缺列直接报错，fail fast）
--       对比：ads_job_overview 有骨架行，所以那 9 列用 NOT NULL DEFAULT 0
--    2) job_category 作主键，天然唯一；重跑幂等靠 DROP + CREATE
--    3) 消费端需要排序时自行 ORDER BY job_cnt DESC，表内不排序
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
DROP TABLE IF exists ads_category_summary;
CREATE TABLE ads_category_summary (
    job_category VARCHAR(20) not NULL PRIMARY KEY COMMENT '类别（4个数据岗类别，不含「其他」）',
    job_cnt INT not NULL COMMENT '该类别岗位数',
    job_pct DECIMAL(5,2) not NULL COMMENT '占数据岗比例（%）',
    highconf_cnt INT not NULL COMMENT '该类高置信条数',
    salary_valid_cnt INT not NULL COMMENT '薪资可用样本（四条件，全库口径）',
    avg_salary DECIMAL(7,2) not NULL COMMENT '平均日薪',
    median_salary DECIMAL(7,2) not NULL COMMENT '中位日薪',
    skill_cnt INT not NULL COMMENT '该类出现过的技能种数')
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================================
-- 01  数据插入
-- ============================================================================
-- 粒度隔离原则：一个CTE只负责一类统计口径，分开计算，最后再按分类1:1关联，杜绝1:N关联带来行膨胀
-- - 岗位全量口径：不带薪资过滤，用于计算岗位占比分母、高置信岗位
-- - 薪资子集口径：单独过滤薪资有效条件，只算有薪资数据的岗位指标（均值、中位数）
-- - 技能口径：单独预聚合到分类维度，不和薪资明细JOIN，防止岗位被技能多条记录放大
-- 占比口径区分：job_pct = 当前分类岗位数 / 全部数据岗总数（窗口自动求和，不写死硬编码数字）
-- 空值兜底：LEFT JOIN后用IFNULL转为0，适配ADS表NOT NULL DEFAULT 0约束
-- 中位数实现：先分区开窗排序，再取中间位置薪资求平均，兼容奇偶样本

INSERT INTO ads_category_summary (
    job_category,
    job_cnt,
    job_pct,
    highconf_cnt,
    salary_valid_cnt,
    avg_salary,
    median_salary,
    skill_cnt
)
with
-- CTE1：按分类统计全部有效数据岗（不带薪资过滤，作为占比分母口径）
-- 输出：分类、该分类总岗位数、该分类高置信岗位数
category_total_job AS (
    SELECT
        job_category,
        COUNT(DISTINCT job_url) AS job_cnt,
        COUNT(DISTINCT CASE WHEN category_confidence = '高' THEN job_url END) AS highconf_cnt
    FROM dwd_job_info
    WHERE is_data_job = 1
    GROUP BY job_category
),
-- CTE2：筛选薪资合格的岗位子集（薪资不为面议、非空、大于0）
-- 输出：单岗位一行，岗位ID、分类、折算后平均薪资
category_salary AS (
    SELECT
        job_url,
        job_category,
        (salary_min + salary_max)/2 AS salary_val
    FROM dwd_job_info
    WHERE is_data_job = 1
      AND salary_type <> '面议'
      AND salary_min IS NOT NULL
      AND salary_min > 0
),
-- CTE3：对薪资合格岗位，按分类分区开窗排名，用于中位数计算
-- 保留job_url，保证后续COUNT(DISTINCT)统计岗位数准确
salary_ranked AS (
    SELECT
        job_url,
        job_category,
        salary_val,
        ROW_NUMBER() OVER (PARTITION BY job_category ORDER BY salary_val) AS rn,
        COUNT(*) OVER (PARTITION BY job_category) AS n
    FROM category_salary
),
-- CTE4：薪资指标聚合，按分类汇总：有效薪资岗位数、平均薪资、中位数薪资
salary_agg AS (
    SELECT
        job_category,
        COUNT(DISTINCT job_url) AS salary_valid_cnt,
        AVG(salary_val) AS avg_salary,
        AVG(CASE WHEN rn IN (FLOOR((n+1)/2), CEIL((n+1)/2)) THEN salary_val END) AS median_salary
    FROM salary_ranked
    GROUP BY job_category
),
-- CTE5：技能统计，单独按分类预聚合，避免和薪资表JOIN产生行膨胀
-- 输出：分类、该分类下去重后的技能总数
category_skill AS (
    SELECT
        i.job_category,
        COUNT(DISTINCT sk.skill_name) AS skill_cnt
    FROM dwd_job_info i
    JOIN dwd_job_skill sk ON i.job_url = sk.job_url
    WHERE is_data_job = 1
    GROUP BY i.job_category
)
SELECT
    t.job_category,
    t.job_cnt,
    ROUND(t.job_cnt / SUM(t.job_cnt) OVER () * 100, 2) AS job_pct,
    t.highconf_cnt,
    IFNULL(s.salary_valid_cnt, 0),
    IFNULL(s.avg_salary, 0),
    IFNULL(s.median_salary, 0),
    IFNULL(sk.skill_cnt, 0)
FROM category_total_job t
LEFT JOIN salary_agg s ON t.job_category = s.job_category
LEFT JOIN category_skill sk ON t.job_category = sk.job_category;
