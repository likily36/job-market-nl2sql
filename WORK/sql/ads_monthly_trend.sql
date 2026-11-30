-- ============================================================================
--  招聘市场数据智能问数平台  ·  ADS 层
--  月度趋势表（11 行）—— NL2SQL「最近走势 / 哪个月岗位多」类问题首选表
-- ============================================================================
--  目标表 : job_market.ads_monthly_trend
--  上游   : dwd_job_info（岗位/类别/置信度/薪资/刷新时间），不依赖技能表
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收（2026-11-20 首版，25/25 锚点通过）
--
--  产出量 : 11 行 = 2026-01 ~ 2026-11，一月一行
--           stat_month CHAR(7) 主键，字典序天然等于时间序
--
--  验收锚点（全 11 行）：
--    月份      job  data high salv  avg     mom      partial window
--    2026-01    51   31   23   30  235.00     0.00     0       0
--    2026-02    29   25   15   25  257.40   -19.35     0       0
--    2026-03    50   38   30   37  227.74    52.00     0       0
--    2026-04    54   40   20   38  230.91     5.26     0       0
--    2026-05    76   49   41   34  298.72    22.50     0       0
--    2026-06    79   57   35   55  244.74    16.33     0       0
--    2026-07   147  102   67   94  276.64    78.95     0       1
--    2026-08   291  183  121  167  242.44    79.41     0       1
--    2026-09   870  632  416  557  242.92   245.36     0       1
--    2026-10   660  454  292  354  263.41   -28.16     0       1
--    2026-11   511  317  165  284  242.52   -30.18     1       1
--    ----------------------------------------------------------------------
--    Σ        2818 1928 1225 1675
--    partial=1 共 1 行（2026-11）；window=1 共 5 行（07~11）
--    首月 2026-01 mom_rate=0.00 为 IFNULL 占位，不是环比持平
--
--  交叉校验：
--    Σ job_cnt 2818 = dwd_job_info 中 2026 年岗位数
--      （全库 3219 − 2023/24/25 的 401 条老岗位）
--    Σ salary_valid_cnt 1675 < ads_job_overview.salary_valid_cnt 1903
--      → 差 228 条是 2026 年之前的薪资可用老岗位，本表按时间窗口剔除
--    Σ highconf_cnt 1225 < ads_job_overview.highconf_jobs 1397，同理（差 172）
--    Σ data_job_cnt 1928 < ads_job_overview.data_jobs 2162，同理（差 234）
--      → 总览表是「全库至今」，本表是「2026 年内」，两张表数字不同各自都对
--    2026-09 的 632 / +245.36 与 DWD 直算一致
--
--  口径（本表是全项目唯一按「时间」切片的 ADS 表）：
--    ▸ 时间窗口：refresh_time >= '2026-01-01'，只保留 2026 年 11 个月
--        → 必须写在 base 的 WHERE（分组前过滤），不能写 HAVING
--        → 全库有 41 个月长尾（2023-04 起），其中大量 n<10 小样本，
--          环比会冒出 +1866.67% / -100% 噪音，NL2SQL 一查就被带偏
--    ▸ 四条件：is_data_job=1 AND salary_type<>'面议'
--        AND salary_min IS NOT NULL AND salary_min>0
--      → 用于 salary_valid_cnt 与 avg_salary，两者必须同一批人
--    ▸ job_cnt【全量岗位】：不分类别、不加薪资条件，就是当月刷新过的岗位数
--    ▸ data_job_cnt【全量数据岗】：只带 is_data_job=1，绝不加薪资条件
--        （与 ads_category_summary「块1不能加薪资条件」是同一个坑）
--    ▸ highconf_cnt：高置信【数据岗】，必须带 is_data_job=1
--        → 「其他」类别高置信恰为 0，数字碰巧不变，但口径要跟总览表一致
--    ▸ avg_salary：AVG(CASE WHEN 四条件 THEN (salary_min+salary_max)/2 END)
--        → 不满足条件的行返回 NULL，AVG 天生忽略 NULL
--        → 不能写 AVG(IF(条件, 值, 0))，那个 0 会进分母把均值拉低
--        → 更不能直接 AVG((salary_min+salary_max)/2)：会把非数据岗算进来，
--          2026-09 会得 224.02 而不是 242.92
--        → 本版依赖列 DECIMAL(7,2) 隐式四舍五入；显式套 ROUND(...,2) 更稳
--    ▸ mom_rate：LAG(data_job_cnt,1) OVER (ORDER BY stat_month)，
--        (当月 − 上月) / 上月 * 100；首月 LAG=NULL → IFNULL(...,0) 占位
--        preceding_month = 0 时直接给 0，防除零
--    ▸ is_partial_month【跟数据走】：
--        stat_month = DATE_FORMAT((SELECT MAX(refresh_time) FROM dwd_job_info),'%Y-%m')
--        动态判断不写死月份 → 2026-11 = 1（采集截止 11-10，不完整月）
--    ▸ is_trend_window【跟口径文档走】：常量 stat_month >= '2026-07'（近3月窗口）
--
--  ⚠ 解读红线（写报告 / 回答 NL2SQL 时必读）：
--    1) 2026-09 的 870 是「被刷新的岗位数最多」，不是「9 月需求暴涨」。
--       refresh_time = 刷新时间 ≠ 发布时间，老岗位被重新刷新也计入当月。
--    2) 2026-11 的 -30.18% 是采集截止 11-10 的不完整月份效应，不是需求下滑。
--       不完整月份已用 is_partial_month=1 标出，做趋势结论时应排除。
--    3) 2026-01 的 mom_rate=0.00 是「首月占位」，不是「环比持平」。
--
--  ⚠ 本表踩过的坑（重跑前必读）：
--    1) 首版 base 漏 WHERE 年份过滤 → 产出 41 行、Σ 变成全库口径，
--       且 2026-01 的环比错对到 2025-12（-6.06）而不是首月 0。
--    2) 首版 avg_salary 直接 AVG((salary_min+salary_max)/2)，把非数据岗算进来，
--       与 salary_valid_cnt 的分子分母不是同一批人。
--    3) 首版 highconf_cnt 漏 is_data_job=1；列只有 DEFAULT 0 没有 NOT NULL。
--
--  设计约定：
--    1) INSERT...SELECT 整行生成 → 全列 NOT NULL，无骨架行
--       （保留的 DEFAULT 0 属冗余但无害，缺列仍会被 NOT NULL 拦下）
--    2) DROP + CREATE 幂等；use job_market; 放最前面（DBeaver 否则报 1046）
--    3) 消费端画趋势图建议 WHERE is_partial_month = 0
--    4) 本表只描述「刷新时间」分布，不推断「招聘需求」的因果
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 00-0  指定默认库（必须放在最前面）
-- ----------------------------------------------------------------------------
use job_market;

-- ============================================================================
-- 00  建表（DROP + CREATE，天然幂等）
-- ============================================================================
drop table if exists ads_monthly_trend;
CREATE TABLE ads_monthly_trend (
    stat_month          CHAR(7)        NOT NULL           COMMENT '统计月份 YYYY-MM',
    job_cnt             INT            NOT null DEFAULT 0 COMMENT '全库岗位数',
    data_job_cnt        INT            NOT NULL DEFAULT 0 COMMENT '数据岗数',
    highconf_cnt        INT            NOT NULL DEFAULT 0 COMMENT '高置信数据岗数',
    salary_valid_cnt    INT            NOT NULL DEFAULT 0 COMMENT '薪资可用样本（四条件）',
    avg_salary          DECIMAL(7,2)   NOT NULL           COMMENT '平均日薪',
    mom_rate            DECIMAL(7,2)   NOT NULL           COMMENT '数据岗环比增长率（%）',
    is_partial_month    TINYINT        NOT NULL DEFAULT 0 COMMENT '是否不完整月份（1=是）',
    is_trend_window     TINYINT        NOT NULL DEFAULT 0 COMMENT '是否落在近3月窗口（1=是）',
    PRIMARY KEY (stat_month))
	ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================================
-- 01  数据插入（base → base_lag → 环比 / 两个标记，一条 INSERT 整行生成）
-- ============================================================================
INSERT INTO ads_monthly_trend(stat_month,job_cnt,data_job_cnt,highconf_cnt,salary_valid_cnt,avg_salary,mom_rate,is_partial_month,is_trend_window)
WITH base AS (
    SELECT
        DATE_FORMAT(refresh_time, '%Y-%m') AS stat_month,
        COUNT(job_url) AS job_cnt,
        COUNT(CASE WHEN is_data_job = 1 THEN job_url END) AS data_job_cnt,
        COUNT(CASE WHEN category_confidence = '高' and is_data_job = 1 THEN job_url END) AS highconf_cnt,
        COUNT(CASE WHEN is_data_job = 1
                    AND salary_type <> '面议'
                    AND salary_min IS NOT NULL
                    AND salary_min > 0
                   THEN job_url END) AS salary_valid_cnt,
        AVG(CASE WHEN is_data_job = 1
                  AND salary_type <> '面议'
                  AND salary_min IS NOT NULL
                  AND salary_min > 0
                 THEN (salary_min + salary_max) / 2
            END) AS avg_salary
    FROM dwd_job_info
    WHERE refresh_time >= '2026-01-01'
    GROUP BY stat_month
),
base_lag AS (
    SELECT
        *,
        LAG(data_job_cnt, 1) OVER (ORDER BY stat_month) AS preceding_month
    FROM base
)
SELECT
    stat_month,
    job_cnt,
    data_job_cnt,
    highconf_cnt,
    salary_valid_cnt,
    avg_salary,
-- 环比，防除0 + 首月NULL兜底
    IFNULL(CASE WHEN preceding_month = 0 THEN 0 ELSE ((data_job_cnt - preceding_month)/preceding_month)*100 END,0) AS mom_rate,
    CASE WHEN stat_month = DATE_FORMAT((SELECT MAX(refresh_time) FROM dwd_job_info), '%Y-%m') THEN 1 ELSE 0 END AS is_partial_month,
    CASE WHEN stat_month >= '2026-07' THEN 1 ELSE 0 END AS is_trend_window
FROM base_lag;
