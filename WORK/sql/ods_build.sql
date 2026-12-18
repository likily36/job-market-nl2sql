-- ============================================================================
--  招聘市场数据智能问数平台  ·  ODS 层
--  岗位原始明细表（ods_job_info）建表脚本
-- ============================================================================
--  目标表 : job_market.ods_job_info   建表后 0 行，由 load_ods_job_info.py 灌入
--  上游   : WORK/csv_data/professional_data.csv（12 列，采集脚本直出）
--  下游   : dwd_build.sql（以此为唯一来源重算 DWD）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 补归档（2026-12-18）—— 原先全仓库没有 ODS 建表语句，
--           别人 clone 后照 README 第一步就会卡住：导入脚本只 TRUNCATE + INSERT，不建表。
--
--  重放全库时的完整顺序：
--      ods_build.sql（本文件）→ 运行 load_ods_job_info.py 导入 CSV
--      → dwd_build.sql → dwd_classify.sql → dwd_job_skill.sql
--      → dws_category_skill.sql → dws_city_salary.sql → ads_*.sql
--
--  为什么这里不用 DROP + CREATE（和 DWD/DWS/ADS 不一样）：
--    其它层都有 SQL 上游，DROP 掉能从上游重算，所以 DROP + CREATE 最省事。
--    ODS 的上游是 CSV 文件而不是 SQL，DROP 掉表就是数据直接没了，得重新导入才回来。
--    所以这里用 CREATE TABLE IF NOT EXISTS：已存在就跳过，重跑安全，永不误删数据。
--    真要清空重灌，用导入脚本里的 TRUNCATE（它自己会先清再灌）。
--
--  为什么 job_url 是 NOT NULL + UNIQUE：
--    这是从 ODS 到 DWD 都成立的主键结论（实测 69 对「同名同公司不同 URL」是真实多条岗位，
--    按岗位名去重会误删真实数据）。MySQL 唯一索引对 NULL 不生效，所以必须 NOT NULL。
--
--  为什么有三列 CSV 里没有：
--    id（自增代理主键）、etl_load_time（加载时间，默认当前时间）、
--    data_source（数据源标记，默认 shixiseng）——都是导入时自动补的，不由 CSV 提供。
--
--  为什么除 job_desc 外都是 VARCHAR 且长度照原值：
--    ODS 层的职责是「原样落地，一个字不改」。清洗（拆薪资、切切片、判面议）全部留给 DWD，
--    所以这里不做任何类型推断和截断。job_desc 是长文本，用 TEXT。
-- ============================================================================


-- ----------------------------------------------------------------------------
-- 00  指定默认库
-- ----------------------------------------------------------------------------
USE job_market;


-- ----------------------------------------------------------------------------
-- 01  建表（IF NOT EXISTS：已存在就跳过，重跑安全，不会误删数据）
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS ods_job_info (
  id            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '代理主键id',
  job_name      VARCHAR(100) DEFAULT NULL COMMENT '职业名称',
  refresh_time  DATETIME     DEFAULT NULL COMMENT '刷新时间',
  company_name  VARCHAR(50)  DEFAULT NULL COMMENT '公司名称',
  salary_raw    VARCHAR(20)  DEFAULT NULL COMMENT '职业薪资',
  work_city     VARCHAR(10)  DEFAULT NULL COMMENT '职业工作地点',
  week_day      VARCHAR(10)  DEFAULT NULL COMMENT '周工时要求',
  degree_rep    VARCHAR(10)  DEFAULT NULL COMMENT '学历要求',
  intern_months VARCHAR(10)  DEFAULT NULL COMMENT '实习时长',
  advantages    VARCHAR(255) DEFAULT NULL COMMENT '职位优势',
  job_desc      TEXT          COMMENT '职业描述',
  job_url       VARCHAR(255) NOT NULL COMMENT '详情URL',
  source_slice  VARCHAR(50)  DEFAULT NULL COMMENT '来源关键词 | 城市',
  etl_load_time DATETIME     DEFAULT CURRENT_TIMESTAMP COMMENT '数据加载时间',
  data_source   VARCHAR(50)  DEFAULT 'shixiseng' COMMENT '数据源',
  PRIMARY KEY (id),
  UNIQUE KEY uk_job_url (job_url)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='招聘岗位原始明细表';


-- ============================================================================
-- 02  验收（建表后核对锚点）
-- ============================================================================

-- ① 表存在（应返回 1 行：ods_job_info）——
--    注意：用 ai_reader 账号查 information_schema 看不到它没权限的表，验收要用 root
SELECT TABLE_NAME, TABLE_COMMENT
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'job_market' AND TABLE_NAME = 'ods_job_info';

-- ② 列数必须 = 15（12 数据列 + id + etl_load_time + data_source）
SELECT COUNT(*) AS col_cnt
FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = 'job_market' AND TABLE_NAME = 'ods_job_info';

-- ③ 唯一键 uk_job_url 必须存在（返回 1 行，NON_UNIQUE 应为 0）
SELECT INDEX_NAME, NON_UNIQUE, COLUMN_NAME
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = 'job_market' AND TABLE_NAME = 'ods_job_info'
  AND INDEX_NAME = 'uk_job_url';

-- ④ 建表后行数应为 0（灌数后应 = 3219，对应 CSV 的 3219 条）
SELECT COUNT(*) AS row_cnt FROM ods_job_info;
