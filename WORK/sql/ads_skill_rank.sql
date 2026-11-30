-- ============================================================================
--  招聘市场数据智能问数平台  ·  ADS 层
--  技能排行榜（34 行）—— NL2SQL「XX 技能有多热门」类问题的首选表
-- ============================================================================
--  目标表 : job_market.ads_skill_rank
--  上游   : dwd_job_skill JOIN dwd_job_info（取类别与数据岗过滤）
--  环境   : MySQL 8.4  /  utf8mb4_0900_ai_ci
--  状态   : 已验收（2026-11-16 首版）
--
--  产出量 : 34 行 = 34 种技能（hard 28 / soft 6），一技能一行
--
--  验收锚点：
--    skill      type   job_cnt  pen_rate   top_category
--    python     hard    1050     48.57     算法
--    sql        hard     857     39.64     数据分析
--    excel      soft     748     34.60     数据分析
--    大模型      hard     516     23.87     算法
--    深度学习    hard     412     19.06     算法
--    hbase      hard       5      0.23     数据开发
--    Σ job_cnt = 6498   Σ penetration = 300.61（≠100，见下）
--    top_category 分布：数据开发 12 / 算法 12 / 数据分析 10
--    数据运营从未当过第一（运营岗无专属技能标签，本身是个洞察）
--
--  口径：
--    ▸ 过滤：is_data_job=1（技能表混有 115 个「其他」类岗位的噪声提及，
--      不过滤时 python 虚高为 1099）
--    ▸ 渗透率 = 提及该技能的数据岗数 / 数据岗总数 2162
--      分母用标量子查询 (SELECT COUNT(*) FROM dwd_job_info WHERE is_data_job=1)
--    ▸ top_category：先按 (skill_name, job_category) 分组计数，
--      再 ROW_NUMBER() OVER (PARTITION BY skill_name
--                            ORDER BY 计数 DESC, job_category) 取 rn=1
--      第二排序键保证并列时结果稳定，重放可复现
--
--  ⚠ 本表踩过的坑（重跑前必读）：
--    渗透率 ≠ 份额。曾用 SUM(SUM(cnt)) OVER() 做分母 = 6498（提及总次数），
--    算出的是「该技能占全部技能提及的份额」（python 16.16%），不是渗透率。
--    两者分子相同、分母天差地别：
--      渗透率分母 = 岗位数 2162（一岗可多技能）
--      份额分母   = 提及数 6498（Σ渗透率 ≈ 300% 是正常现象，=100% 才是错的）
--    技巧照搬有前提：ads_category_summary 用 SUM() OVER() 当分母成立，
--    是因为四类互斥、行加总恰等于岗位总数；技能表不满足该前提。
--
--  设计约定：
--    1) INSERT...SELECT 整行生成 → 全列 NOT NULL，无骨架行
--    2) skill_name 主键；重跑幂等靠 DROP + CREATE
--    3) 消费端排序自行 ORDER BY job_cnt DESC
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
DROP TABLE IF EXISTS ads_skill_rank;
CREATE TABLE ads_skill_rank(
    skill_name VARCHAR(50) NOT NULL PRIMARY KEY COMMENT '技能名',
    skill_type VARCHAR(20) NOT NULL COMMENT 'hard / soft',
    job_cnt INT NOT NULL COMMENT '提及该技能的数据岗数量',
    penetration_rate DECIMAL(5,2) NOT NULL COMMENT '渗透率（%），job_cnt / 2162',
    top_category VARCHAR(20) NOT NULL COMMENT '该技能最集中的类别',
    etl_load_time DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT 'ETL加载时间') 
ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ============================================================================
-- 01  数据插入
-- ============================================================================
-- 渗透率（%）分母应标量子查询,直接总和jon_cnt会相同岗位反复记载
insert into ads_skill_rank(skill_name,skill_type,job_cnt,penetration_rate,top_category)
-- 	CTE1：base：明细聚合层，统计【技能+岗位大类+技能类型】维度下，关联的岗位条数
	with base AS(
		select sk.skill_name,
		i.job_category,
		sk.skill_type,
		COUNT(i.job_url) as skill_cnt
		from dwd_job_info i join dwd_job_skill sk on i.job_url = sk.job_url
		where is_data_job = 1
		GROUP by skill_name,job_category,skill_type),
-- CTE2：ranked：对每个技能分区，按岗位计数倒序排名，取该技能下各个岗位分类的名次
		ranked AS(
			select 
			skill_name,
			job_category,
			ROW_NUMBER() OVER (PARTITION BY skill_name ORDER BY skill_cnt desc,job_category) AS rn
			from base),
-- CTE3：skill_top：筛选排名第1的记录，得到每个技能对应的TOP1岗位分类
		skill_top AS (
	    SELECT skill_name, job_category AS top_category
	    FROM ranked
	    WHERE rn = 1
	)
	select b.skill_name,
		   b.skill_type,
		   SUM(b.skill_cnt) as job_cnt,
		   ROUND(SUM(b.skill_cnt) * 100.0 / (SELECT COUNT(*) FROM dwd_job_info WHERE is_data_job = 1), 2) AS penetration_rate,
		   ANY_VALUE(t.top_category) AS top_category
	from base b 
	left join skill_top t on b.skill_name = t.skill_name
	group by skill_name,skill_type;