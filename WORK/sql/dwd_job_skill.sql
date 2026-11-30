-- ============================================================================
--  招聘市场数据智能问数平台  ·  DWD 层
--  岗位-技能桥表（dwd_job_skill）建表与回填脚本
-- ============================================================================
--  目标表 : job_market.dwd_job_skill    产出量 : 6666 行 / 2105 岗位 / 34 技能
--  上游   : job_market.dwd_job_info（3219 行）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收通过（2026-11-03 首版 / 2026-11-10 数据扩容至 3219 条后重放验证）
--
--  执行顺序：00 建表  →  01 回填（68 条 INSERT）  →  02 软技能标记  →  03 验收
--  幂等性  : 00 用 DROP+CREATE，重跑即重建，结果恒定
--
--  设计原则（踩坑总结，改词表前请先读）：
--    S1  桥表而非加列 —— 一行存一个技能（job_url × skill_name），
--        不在 dwd_job_info 里塞 'SQL,Python,Hive' 逗号串（违反 1NF，
--        且无法 GROUP BY 出词频）。
--    S2  单字母/双字母英文技能名禁止 LIKE 子串匹配。
--        实测 LIKE '%r%' 命中 1052 条，真实「R语言」仅 9 条（误伤 99.1%）；
--        'cv' 会命中 CVR（转化率）。此类词必须带上下文（R语言/计算机视觉）。
--    S3  同一技能在 JD 里有多种写法 → 先归一化再匹配。
--        归一化 = LOWER + 去空格 + 去斜杠 + 去连字符：
--          REPLACE(REPLACE(REPLACE(LOWER(col),' ',''),'/',''),'-','')
--        实测：powerbi 原写法 21 条 → 归一化后 61 条（JD 多写 "Power BI"）；
--              abtest 原写法 1 条 → 归一化后 76 条（A/B测试 / AB实验 / ABTest）。
--    S4  java 必须先 REPLACE 掉 javascript 再匹配（误伤率 14%，26 条）。
--    S5  collation 必须与主表 dwd_job_info 一致（utf8mb4_0900_ai_ci）。
--        首版误用 utf8mb4_unicode_ci，JOIN 时报 ERROR 1267
--        Illegal mix of collations —— 两表关联直接跑不通。
--    S6  软/硬技能用 skill_type 列分层，不删数据。
--        excel/建模 等泛词在置信度模块已被剔除，但技能图谱保留它们、
--        标记为 soft —— 留数据、控口径，分析时 WHERE 过滤即可。
--    S7  UNIQUE KEY (job_url, skill_name) + INSERT IGNORE 双保险去重；
--        同一岗位同一技能只保留首次命中通道（name 优先 = 强信号优先）。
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
--  skill_type 进建表而非事后 ALTER：
--    首版是"建表后 ALTER 加列"，重放到新库会顺序错乱；
--    最终版把列直接写进 CREATE，一份脚本从头跑到尾。
--  etl_load_time NOT NULL：加载时间必须有值，让约束替你挡脏数据。

DROP TABLE IF EXISTS dwd_job_skill;

CREATE TABLE dwd_job_skill (
    id            BIGINT UNSIGNED AUTO_INCREMENT COMMENT '自增主键',
    job_url       VARCHAR(255)  NOT NULL COMMENT '关联 dwd_job_info 业务键',
    skill_name    VARCHAR(50)   NOT NULL COMMENT '技能名，英文统一小写',
    source_field  VARCHAR(10)   NOT NULL COMMENT '来源通道: name=岗位名 / desc=岗位描述',
    skill_type    VARCHAR(20)   NOT NULL DEFAULT 'hard' COMMENT 'hard=硬技能 / soft=软技能',
    etl_load_time TIMESTAMP     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'ETL加载时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_url_skill (job_url, skill_name) COMMENT '防止同一岗位同一技能重复'
) ENGINE=InnoDB
  DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci   -- S5：与主表一致
  COMMENT='岗位-技能桥表';


-- ============================================================================
-- 01  技能回填（每技能两条：name 通道 / desc 通道）
-- ============================================================================
--  词表共 34 个：hard 28 个 + soft 6 个
--  name 通道先插 → 命中岗位名的记 source='name'（强信号，S7）
--  归一化模板（S3）：
--    REPLACE(REPLACE(REPLACE(LOWER(列),' ',''),'/',''),'-','')

-- ----------------------------------------------------------------------------
-- 01-a 【语言】python / sql / java / scala
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'python', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%python%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'python', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%python%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'sql', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%sql%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'sql', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%sql%';

-- S4：先剥掉 javascript，否则前端岗被算成 Java 岗（实测误伤 26 条）
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'java', 'name' FROM dwd_job_info
WHERE REPLACE(LOWER(job_name),'javascript','') LIKE '%java%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'java', 'desc' FROM dwd_job_info
WHERE REPLACE(LOWER(job_desc),'javascript','') LIKE '%java%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'scala', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%scala%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'scala', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%scala%';

-- ----------------------------------------------------------------------------
-- 01-b 【大数据组件】hive / spark / hadoop / flink / kafka / hbase / doris / clickhouse
-- ----------------------------------------------------------------------------
--  hive 的边界核查：LIKE '%hive%' 理论上会命中 archive/archived（a-r-c-HIVE）。
--  实测全库 archive 出现 0 次 → 无需归一化，直接用 %hive%。（72 条全部干净）
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hive', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%hive%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hive', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%hive%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'spark', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%spark%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'spark', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%spark%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hadoop', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%hadoop%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hadoop', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%hadoop%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'flink', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%flink%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'flink', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%flink%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'kafka', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%kafka%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'kafka', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%kafka%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hbase', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%hbase%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'hbase', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%hbase%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'doris', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%doris%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'doris', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%doris%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'clickhouse', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%clickhouse%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'clickhouse', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%clickhouse%';

-- ----------------------------------------------------------------------------
-- 01-c 【数仓/建模】etl / 数据仓库 / 数仓 / 建模 / 维度建模
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'etl', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%etl%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'etl', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%etl%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '数据仓库', 'name' FROM dwd_job_info
WHERE job_name LIKE '%数据仓库%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '数据仓库', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%数据仓库%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '数仓', 'name' FROM dwd_job_info
WHERE job_name LIKE '%数仓%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '数仓', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%数仓%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '建模', 'name' FROM dwd_job_info
WHERE job_name LIKE '%建模%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '建模', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%建模%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '维度建模', 'name' FROM dwd_job_info
WHERE job_name LIKE '%维度建模%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '维度建模', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%维度建模%';

-- ----------------------------------------------------------------------------
-- 01-d 【算法/AI】机器学习 / 深度学习 / pytorch / tensorflow / nlp /
--        大模型 / llm / 计算机视觉
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '机器学习', 'name' FROM dwd_job_info
WHERE job_name LIKE '%机器学习%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '机器学习', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%机器学习%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '深度学习', 'name' FROM dwd_job_info
WHERE job_name LIKE '%深度学习%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '深度学习', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%深度学习%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'pytorch', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%pytorch%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'pytorch', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%pytorch%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'tensorflow', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%tensorflow%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'tensorflow', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%tensorflow%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'nlp', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%nlp%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'nlp', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%nlp%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '大模型', 'name' FROM dwd_job_info
WHERE job_name LIKE '%大模型%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '大模型', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%大模型%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'llm', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%llm%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'llm', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%llm%';

-- S2：'cv' 会命中 CVR（转化率预估），必须用全词「计算机视觉」
--     （实测：LIKE '%cv%' 101 条 → 其中真提"计算机视觉"仅 34 条）
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '计算机视觉', 'name' FROM dwd_job_info
WHERE job_name LIKE '%计算机视觉%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '计算机视觉', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%计算机视觉%';

-- ----------------------------------------------------------------------------
-- 01-e 【工具/BI】excel / tableau / powerbi / finebi
-- ----------------------------------------------------------------------------
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'excel', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%excel%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'excel', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%excel%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'tableau', 'name' FROM dwd_job_info
WHERE LOWER(job_name) LIKE '%tableau%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'tableau', 'desc' FROM dwd_job_info
WHERE LOWER(job_desc) LIKE '%tableau%';

-- S3：归一化匹配。实测 JD 多写 "Power BI"（带空格 41 条 > 不带空格 21 条）
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'powerbi', 'name' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_name),' ',''),'/',''),'-','') LIKE '%powerbi%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'powerbi', 'desc' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_desc),' ',''),'/',''),'-','') LIKE '%powerbi%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'finebi', 'name' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_name),' ',''),'/',''),'-','') LIKE '%finebi%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'finebi', 'desc' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_desc),' ',''),'/',''),'-','') LIKE '%finebi%';

-- ----------------------------------------------------------------------------
-- 01-f 【业务/分析】abtest / 指标体系 / 埋点 / 用户画像 / 漏斗分析
-- ----------------------------------------------------------------------------
-- S3：A/B 测试写法极多（A/B测试 / AB实验 / ABTest / A/B 实验），
--     归一化后统一匹配三种形态。实测 1 条 → 76 条。
--     已验证 'lab实验' 类误伤 = 0 条。
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'abtest', 'name' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_name),' ',''),'/',''),'-','') LIKE '%ab实验%'
   OR REPLACE(REPLACE(REPLACE(LOWER(job_name),' ',''),'/',''),'-','') LIKE '%ab测试%'
   OR REPLACE(REPLACE(REPLACE(LOWER(job_name),' ',''),'/',''),'-','') LIKE '%abtest%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, 'abtest', 'desc' FROM dwd_job_info
WHERE REPLACE(REPLACE(REPLACE(LOWER(job_desc),' ',''),'/',''),'-','') LIKE '%ab实验%'
   OR REPLACE(REPLACE(REPLACE(LOWER(job_desc),' ',''),'/',''),'-','') LIKE '%ab测试%'
   OR REPLACE(REPLACE(REPLACE(LOWER(job_desc),' ',''),'/',''),'-','') LIKE '%abtest%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '指标体系', 'name' FROM dwd_job_info
WHERE job_name LIKE '%指标体系%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '指标体系', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%指标体系%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '埋点', 'name' FROM dwd_job_info
WHERE job_name LIKE '%埋点%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '埋点', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%埋点%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '用户画像', 'name' FROM dwd_job_info
WHERE job_name LIKE '%用户画像%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '用户画像', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%用户画像%';

INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '漏斗分析', 'name' FROM dwd_job_info
WHERE job_name LIKE '%漏斗分析%';
INSERT IGNORE INTO dwd_job_skill (job_url, skill_name, source_field)
SELECT DISTINCT job_url, '漏斗分析', 'desc' FROM dwd_job_info
WHERE job_desc LIKE '%漏斗分析%';


-- ============================================================================
-- 02  软技能标记（S6：不删数据，控口径）
-- ============================================================================
--  这 6 个词在置信度模块（dwd_classify.sql）已被剔除出「中」档词表，
--  但技能图谱保留它们并标记 soft —— 两个模块口径各管各的用途：
--    置信度模块管"这岗位是不是数据岗"（宁缺勿滥，剔软词）
--    技能图谱管"市场在要什么技能"（保留全貌，分层过滤）
--  UPDATE 覆盖式写法：重跑结果恒定（幂等）。

UPDATE dwd_job_skill
SET skill_type = 'soft'
WHERE skill_name IN ('excel', '建模', '指标体系', '埋点', '用户画像', '漏斗分析');


-- ============================================================================
-- 03  验收（重跑后核对以下数字）
-- ============================================================================

-- ① 总览：6666 行 / 2105 岗位 / 34 技能 / soft 1210 / hard 5456
SELECT COUNT(*)            AS rows_all,
       COUNT(DISTINCT job_url)   AS jobs,
       COUNT(DISTINCT skill_name) AS skills,
       SUM(skill_type='soft')    AS soft_rows,
       SUM(skill_type='hard')    AS hard_rows
FROM dwd_job_skill;

-- ② JOIN 主表不报 1267（首版 collation 错误的回归测试）
SELECT COUNT(*)
FROM dwd_job_skill d
JOIN dwd_job_info i ON i.job_url = d.job_url;
-- 应返回 6666

-- ③ 技能频次总榜（删过 r / 修过 java / 补过 abtest / powerbi 后的终版）
SELECT skill_name, COUNT(*) cnt, ROUND(COUNT(*)/3219*100, 1) pct
FROM dwd_job_skill
GROUP BY 1 ORDER BY cnt DESC;
-- 关键锚点（3219 条基准）：python 1099 / sql 858 / excel 753 / 大模型 551
--                        powerbi 97 / abtest 121 / 计算机视觉 124 / hive 113 / 无 r

-- ④ 技能 × 类别交叉（图谱必须按类别看，总榜会被算法岗带偏）
SELECT d.skill_name,
       SUM(i.job_category='算法')     AS algo,
       SUM(i.job_category='数据分析') AS da,
       SUM(i.job_category='数据开发') AS de,
       SUM(i.job_category='数据运营') AS ops,
       COUNT(*)                       AS total
FROM dwd_job_skill d
JOIN dwd_job_info i ON i.job_url = d.job_url
WHERE d.skill_type='hard' AND i.is_data_job = 1
GROUP BY 1 ORDER BY total DESC;
