-- ============================================================================
--  招聘市场数据智能问数平台  ·  DWD 层
--  岗位分类（job_category）与分类置信度（category_confidence）回填脚本
-- ============================================================================
--  目标表 : job_market.dwd_job_info      数据量 : 3219 行
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收通过（2026-10-30 首版 / 2026-11-10 数据扩容至 3219 条后重放验证）
--
--  执行顺序不可颠倒：
--    01 加列  →  02 分类（3 条）  →  03 置信度（2 条）  →  04 验收
--
--  设计原则（踩坑总结，改代码前请先读）：
--    P1  CASE WHEN 短路求值 → 分支顺序 = 优先级
--        四个分类的「岗位名通道」必须整体排在「JD 描述通道」之前。
--        否则「数据分析师」会因 JD 里提到 Hive 而被判成数据开发（实测 46 条）。
--    P2  岗位名是官方标签，JD 是宣传文案 → 名通道可信度高于描述通道
--    P3  黑名单约束写进 WHERE（防御式），不写进 CASE（补救式）
--        → 保证幂等：无论重跑几遍，结果都一样
--    P4  DEFAULT 只在 INSERT 时生效，UPDATE 不会重置既有脏值
--        → 每次重刷前必须显式重置（02-a / 03-a 就是干这个的）
--    P5  AND 优先级高于 OR，混用必须加括号
--    P6  LIKE 不打 % 等价于 = 精确匹配
--        （曾因漏写 % 导致 208 条「数据分析」岗位全部失效）
-- ============================================================================


-- ----------------------------------------------------------------------------
-- 00  指定默认库（必须最先执行）
-- ----------------------------------------------------------------------------
--  不加这一行，用 DBeaver「打开文件」方式执行会报：
--    SQL 错误 [1046] [3D000]: No database selected
USE job_market;


-- ============================================================================
-- 01  新增置信度列
-- ============================================================================
--  VARCHAR(10) 而非 TINYINT：值域可读，GROUP BY 直接出中文，无需记忆 1/2/3
--  NOT NULL   : NULL 不参与 = 比较，且 COUNT(列) 会跳过 NULL
--  DEFAULT '低': 加列瞬间存量全部行需要落值，否则全填 NULL
--  AFTER      : 让它紧挨 job_category，便于人工核对
-- ============================================================================

ALTER TABLE dwd_job_info
ADD COLUMN category_confidence VARCHAR(10)
    NOT NULL DEFAULT '低'
    COMMENT '分类置信度: 高=岗位名命中 / 中=JD硬技能命中 / 低=弱证据或未分类'
    AFTER job_category;


-- ============================================================================
-- 02  岗位分类（三步骤）
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 02-a 黑名单重置（清洗历史脏值，必须先于分类执行）
-- ----------------------------------------------------------------------------
--  作用：把上一轮遗留的脏分类打回默认值。
--        不执行这一步，之前被误判的值会永远卡在那（见 P4）。
--  黑名单词：标注 / 讲师 / 助教 / 课程 / 录入 / 打标
--  覆盖 34 条 —— 主要是「数据标注×」系列 + 讲师岗，无技能要求，不进技能图谱
-- ----------------------------------------------------------------------------

UPDATE dwd_job_info
SET job_category = '其他'
WHERE job_name LIKE '%标注%'
   OR job_name LIKE '%讲师%'
   OR job_name LIKE '%助教%'
   OR job_name LIKE '%课程%'
   OR job_name LIKE '%录入%'
   OR job_name LIKE '%打标%';


-- ----------------------------------------------------------------------------
-- 02-b 分类回填（名通道 → 描述通道，WHERE 保护黑名单）
-- ----------------------------------------------------------------------------
--  双通道设计：
--    通道A 岗位名：公司/HR 按职级体系给的官方标签，强信号 → 高置信
--    通道B JD描述：招聘文案，含大量"加分项/辅助项"，弱信号
--  名通道存在的价值：捞回 JD 里没有 Python 的 C++ / 点云 / 控制算法岗
--    （实测这类岗位 155 条，删掉名通道会全部漏判）
-- ----------------------------------------------------------------------------

UPDATE dwd_job_info
SET job_category = CASE

    -- ===== 通道A：岗位名（4 个分类，整体排在描述通道之前）=====

    WHEN job_name LIKE '%算法%'
      OR job_name LIKE '%大模型%'
      OR job_name LIKE '%视觉%'
      OR job_name LIKE '%多模态%'
      OR job_name LIKE '%深度学习%'
      OR job_name LIKE '%推荐%'
      OR job_name LIKE '%搜索%'
      OR job_name LIKE '%语音%'
      OR job_name LIKE '%计算机视觉%'
      OR job_name LIKE '%机器学习%'
      OR job_name LIKE '%NLP%'
      OR job_name LIKE '%人工智能%'
      OR job_name LIKE '%自然语言%'
        THEN '算法'

    WHEN job_name LIKE '%大数据%'
      OR job_name LIKE '%数据开发%'
      OR job_name LIKE '%数据工程%'
      OR job_name LIKE '%数据平台%'
      OR job_name LIKE '%数据仓库%'
      OR job_name LIKE '%数仓%'
      OR job_name LIKE '%ETL%'          -- 注意是 ETL，不是 ELT（DELTA 会被误匹配）
        THEN '数据开发'

    WHEN job_name LIKE '%数据分析%'      -- 命中 209 条，本模块最强单条词，不可省略 %
      OR job_name LIKE '%商业分析%'
      OR job_name LIKE '%分析师%'
      OR job_name LIKE '%数据科学%'
      OR job_name LIKE '%经营分析%'
      OR job_name LIKE '%策略分析%'
      OR job_name LIKE '%业务分析%'
      OR job_name LIKE '%统计分析%'
        THEN '数据分析'

    WHEN job_name LIKE '%策略运营%'
      OR job_name LIKE '%数据运营%'
      OR job_name LIKE '%用户增长%'
      OR job_name LIKE '%数据产品%'
        THEN '数据运营'

    -- ===== 通道B：JD 描述 =====

    WHEN job_desc LIKE '%python%'
     AND (job_desc LIKE '%机器学习%'
       OR job_desc LIKE '%深度学习%'
       OR job_desc LIKE '%算法%')
        THEN '算法'

    WHEN job_desc LIKE '%Hive%'
      OR job_desc LIKE '%Spark%'
      OR job_desc LIKE '%Hadoop%'
      OR job_desc LIKE '%Flink%'
      OR job_desc LIKE '%Kafka%'
      OR job_desc LIKE '%数仓%'
      OR job_desc LIKE '%ETL%'
      OR job_desc LIKE '%建模%'
        THEN '数据开发'

    WHEN job_desc LIKE '%EXCEL%'
      OR job_desc LIKE '%SQL%'
      OR job_desc LIKE '%tableau%'
      OR job_desc LIKE '%powerbi%'
      OR job_desc LIKE '%finebi%'
      OR job_desc LIKE '%指标体系%'
      OR job_desc LIKE '%埋点%'
      OR job_desc LIKE '%画像%'
      OR job_desc LIKE '%漏斗%'
        THEN '数据分析'

    WHEN (job_desc LIKE '%运营%'
       OR job_desc LIKE '%增长%'
       OR job_desc LIKE '%转化率%')
     AND (job_desc LIKE '%机器学习%' OR job_desc LIKE '%深度学习%'
       OR job_desc LIKE '%算法%'     OR job_desc LIKE '%pytorch%'
       OR job_desc LIKE '%tensorflow%'
       OR job_desc LIKE '%hive%'     OR job_desc LIKE '%spark%'
       OR job_desc LIKE '%flink%'    OR job_desc LIKE '%kafka%'
       OR job_desc LIKE '%hadoop%'
       OR job_desc LIKE '%数仓%'      OR job_desc LIKE '%ETL%'
       OR job_desc LIKE '%建模%'
       OR job_desc LIKE '%sql%'      OR job_desc LIKE '%tableau%'
       OR job_desc LIKE '%powerbi%'
       OR job_desc LIKE '%指标%'      OR job_desc LIKE '%埋点%'
       OR job_desc LIKE '%画像%'      OR job_desc LIKE '%漏斗%')
        THEN '数据运营'

    ELSE '其他'
END
WHERE NOT (job_name LIKE '%标注%'      -- ← 防御式保护（P3）
        OR job_name LIKE '%讲师%'      --   保证幂等：跑 N 遍结果一致
        OR job_name LIKE '%助教%'
        OR job_name LIKE '%课程%'
        OR job_name LIKE '%录入%'
        OR job_name LIKE '%打标%');


-- ----------------------------------------------------------------------------
-- 02-c is_data_job 派生（必须独立成一条 UPDATE）
-- ----------------------------------------------------------------------------
--  为什么不能和 02-b 合并：同一条 UPDATE 里不能引用左边刚算出的值，
--  这属于 MySQL 未定义行为，且会破坏幂等性（第二次跑读到的已是上次的结果）
--  为什么用 category 派生而不是再写一套词表：两个字段口径必须自洽，
--  否则会出现「is_data_job=1 但 job_category=其他」的逻辑矛盾（实测曾有 175 条）
-- ----------------------------------------------------------------------------

UPDATE dwd_job_info
SET is_data_job = CASE
    WHEN job_category IN ('算法', '数据开发', '数据分析', '数据运营') THEN 1
    ELSE 0
END;


-- ============================================================================
-- 03  分类置信度回填（两步骤）
-- ============================================================================
--  三档设计：不删词保召回，改用置信度提供精度开关
--    高 1397 条：岗位名官方标明方向     → 阶段3 主力数据 / 对外结论
--    中 370 条：JD 里有硬技能证据       → 常规分析（高+中 = 1767）
--    低 1452 条：仅软词证据或未分类     → 谨慎使用
--  实证依据（用户人工标注 50 条的 14 条错误反查）：
--    低档占总体 14.9%，却贡献 39% 的错误（超配 2.6 倍）
--    高档占总体 70.3%，只贡献 44% 的错误（欠配 0.63 倍）
--    → 低档出错概率约为高档的 4 倍
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 03-a 其他类重置（同 P4，清历史脏值）
-- ----------------------------------------------------------------------------

UPDATE dwd_job_info
SET category_confidence = '低'
WHERE job_category = '其他';


-- ----------------------------------------------------------------------------
-- 03-b 置信度回填
-- ----------------------------------------------------------------------------
--  硬技能词表（不含软词）：
--    python / 机器学习 / 深度学习
--    Hive / Spark / Hadoop / Flink / Kafka / 数仓 / 数据仓库 / ETL
--    SQL / tableau / powerbi / finebi / pytorch / tensorflow
--
--  刻意剔除的词及理由：
--    ✗ 算法   —— 泛词。运营岗 JD 里的「推荐算法/流量算法」不是技术要求，
--                实测 15 条运营岗靠它被误升为「中」（占 0.77%）
--    ✗ 建模   —— 财务建模 / 数学建模 / 力学本构建模全是同名不同义
--    ✗ Excel  —— 全民办公技能（「编辑实习生」JD 里写了 Excel 就被判数据分析）
--    ✗ 指标体系 / 埋点 / 画像 / 漏斗 —— 软词，提一嘴不算证据
--
--  WHERE is_data_job = 1：黑名单 46 条与「其他」类 1057 条天然被排除，
--                         保持 DEFAULT '低'，CASE 里无需再写黑名单分支
-- ----------------------------------------------------------------------------

UPDATE dwd_job_info
SET category_confidence = CASE

    WHEN job_name LIKE '%算法%'
      OR job_name LIKE '%大模型%'
      OR job_name LIKE '%视觉%'
      OR job_name LIKE '%多模态%'
      OR job_name LIKE '%深度学习%'
      OR job_name LIKE '%推荐%'
      OR job_name LIKE '%搜索%'
      OR job_name LIKE '%语音%'
      OR job_name LIKE '%计算机视觉%'
      OR job_name LIKE '%机器学习%'
      OR job_name LIKE '%NLP%'
      OR job_name LIKE '%人工智能%'
      OR job_name LIKE '%自然语言%'
      OR job_name LIKE '%大数据%'
      OR job_name LIKE '%数据开发%'
      OR job_name LIKE '%数据工程%'
      OR job_name LIKE '%数据平台%'
      OR job_name LIKE '%数据仓库%'
      OR job_name LIKE '%数仓%'
      OR job_name LIKE '%ETL%'
      OR job_name LIKE '%数据分析%'
      OR job_name LIKE '%商业分析%'
      OR job_name LIKE '%分析师%'
      OR job_name LIKE '%数据科学%'
      OR job_name LIKE '%经营分析%'
      OR job_name LIKE '%策略分析%'
      OR job_name LIKE '%业务分析%'
      OR job_name LIKE '%统计分析%'
      OR job_name LIKE '%策略运营%'
      OR job_name LIKE '%数据运营%'
      OR job_name LIKE '%用户增长%'
      OR job_name LIKE '%数据产品%'
        THEN '高'

    WHEN job_desc LIKE '%python%'
      OR job_desc LIKE '%机器学习%'
      OR job_desc LIKE '%深度学习%'
      OR job_desc LIKE '%Hive%'
      OR job_desc LIKE '%Spark%'
      OR job_desc LIKE '%Hadoop%'
      OR job_desc LIKE '%Flink%'
      OR job_desc LIKE '%Kafka%'
      OR job_desc LIKE '%数仓%'
      OR job_desc LIKE '%数据仓库%'
      OR job_desc LIKE '%ETL%'
      OR job_desc LIKE '%SQL%'
      OR job_desc LIKE '%tableau%'
      OR job_desc LIKE '%powerbi%'
      OR job_desc LIKE '%finebi%'
      OR job_desc LIKE '%pytorch%'
      OR job_desc LIKE '%tensorflow%'
        THEN '中'

    ELSE '低'
END
WHERE is_data_job = 1;


-- ============================================================================
-- 04  验收（执行完必须跑，结果应对上下面这张表）
-- ============================================================================

-- 4.1 分类 × 置信度交叉表 —— 期望值：
--     job_category |  高  |  中  |  低
--     算法         | 731  |  74  |   0
--     数据分析     | 416  | 248  | 320
--     其他         |   0  |   0  | 1057
--     数据运营     | 157  |   0  |  59
--     数据开发     |  93  |  48  |  16
--     合计         | 1397 | 370  | 1452  （= 3219）

SELECT job_category, category_confidence, COUNT(*) c
FROM dwd_job_info
GROUP BY 1, 2
ORDER BY 1, c DESC;

-- 4.2 自洽性检查（应为 0）
--     标了数据岗却没分类 = 逻辑矛盾
SELECT COUNT(*) FROM dwd_job_info WHERE is_data_job = 1 AND job_category = '其他';

-- 4.3 黑名单隔离检查（应全部为 其他 / 0，共 46 条）
SELECT job_category, is_data_job, COUNT(*) c
FROM dwd_job_info
WHERE job_name LIKE '%标注%' OR job_name LIKE '%讲师%' OR job_name LIKE '%助教%'
   OR job_name LIKE '%课程%' OR job_name LIKE '%录入%' OR job_name LIKE '%打标%'
GROUP BY 1, 2;

-- 4.4 幂等性检查
--     把 02-b / 02-c / 03-b 整体再执行一遍，然后重跑 4.1
--     两组数字必须完全一致；出现差异 = SQL 不幂等
