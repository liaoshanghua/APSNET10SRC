USE [APS]
GO
/****** Object:  StoredProcedure [dbo].[P_计划排产自动分配]    Script Date: 2026/12/12 15:43:27 ******/
SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

ALTER   PROCEDURE [dbo].[P_计划排产自动分配]
    @IsAll               BIT           = 1,            -- 是否全部数据
    @Account             VARCHAR(30)   = 'system',
    @ProcessGroupRemark2 NVARCHAR(30)  = N''           -- 工艺组备注2，与 P_新组装计划自动重算 一致
AS
BEGIN
    -- 创建人：廖尚华-AI生成
    -- 创建日期：2026-09-28
    -- 变更：2026-10-09 廖尚华-AI生成 #LineHours SUM 外提人数，修外部引用聚合多列报错；显式建表避免 IDENTITY
    -- 变更：2026-10-09 廖尚华-AI生成 未锁未分到：PlanQty→0（≥HasQty且≤工单量）；分到行同样封顶；底座/前加工空闲行按 ProcessPlanID 绑
    -- 变更：2026-10-09 廖尚华-AI生成 临时忽略报工托底已撤销，底座/前加工/包装恢复 HasQty 托底；系统自动补充Status26一并收口；分配后日产改挂+P_订单报工定期更新（不删行）
    -- 变更：2026-10-09 廖尚华-AI生成 HasQty托底后必须再封顶工单Qty（不得因报工>订单而写超 PlanQty）
    -- 变更：2026-10-09 廖尚华-AI生成 5b未进配对不改PlanQty（没算到≠该清零）；仅同单已分到才收口多余系统自动补充
    -- 变更：2026-10-12 廖尚华-AI生成 工单待排产(26)可进分配，仅排除已完成(25)；工序计划 26 仍不参与
    -- 变更：2026-10-12 廖尚华-AI生成 本轮分到（AllocPlanQty>0 且已挂组装）则工单 26→21
    -- 变更：2026-10-12 廖尚华-AI生成 未锁关联不上：清 Pre/LineID/WorkShopID/ViewSort；锁定/手工仍跳过；不动 PlanQty
    -- 变更：2026-10-12 廖尚华-AI生成 包装 DemandRn：有报工→无报工→数量相等优先→非行1优先→行号→MinProcessPlanID→下单日→OrderID
    -- 变更：2026-10-12 廖尚华-AI生成 底座/前加工 DemandRn 与包装同一套顺序
    -- 变更：2026-11-14 廖尚华-AI生成 DemandRn 增加 CompletionDate 空优先（有报工之后）
    -- 变更：2026-10-10 廖尚华-AI生成 底座/前加工/包装/直播麦组装：未锁且 Pre 在则同步 ViewSort
    -- 变更：2026-10-10 廖尚华-AI生成 IsLock 只锁线/序号、不清退回；仍计算挂接(Pre)与计划数（计划数仍看 LockPlanQty）
    -- 变更：2026-10-11 廖尚华-AI生成 IsLock 不改线、不改已有序号；锁定但序号空仍同步 ViewSort
    -- 变更：2026-10-11 廖尚华-AI生成 未锁厂内已有有效线不改；委外联动(AsmIsOut)跟组装改线（对齐旧P_自动分配线）
    -- 变更：2026-10-11 廖尚华-AI生成 #Demand/#Supply/#PairLine 加临时索引，加速瀑布 TOP 1 与厂内分线
    -- 变更：底座/前加工/包装按组装分配数量，INSERT/UPDATE APS_ProcessPlan（字段对齐排产建模）
    -- 变更：2026-09-28 配对排序=已报工DESC + 数量相等优先 + 下单日期ASC
    -- 变更：2026-09-28 线体=组装区域(底座/前加工)+包装线(Remark3)；顺序=组装 ViewSort
    -- 变更：2026-09-28 数量对齐排建模：PlanQty=分配数(配对组装计划数)，同工单按剩余供应(工单数)扣减，禁止每行写满工单数
    -- 变更：2026-09-28 厂内组装→底座/前加工分线对齐 P_自动分配线（OrganizeProcessID+优先拉体；底座不跟组装同线）
    -- 变更：2026-09-28 厂内分线：OrganizeProcessID 候选 → 优先拉体 → 可用工时（已分配工时少优先）；不用历史
    -- 变更：2026-09-28 组装锚点数据源改为 V_APS_计划排产自动分配
    -- 变更：2026-09-28 视图仅用 ProcessPlanID/OrderID/PlanQty/LineID/ViewSort/MaterialID；Qty/HasQty1/OrderDate/ProcessGroupID/PCStartDate/StartDate 不用视图列
    -- 变更：2026-09-28 底座/前加工/包装改计划数时 PlanQty 不得小于累计报工数 HasQty
    -- 变更：2026-09-28 是否改计划数仅由 LockPlanQty 控制（不用 IsLock）
    -- 变更：2026-09-28 本轮未分配到的底座/前加工/包装只清 Pre/线体/序号，不动 PlanQty
    -- 变更：2026-09-28 待分配/重切/清挂接只要 APS工单，不要 ERP工单（对齐 P_自动分配线/7961）
    -- 变更：2026-09-28 配对：结案子单不占组装；空闲子工序与空闲组装按未排优先重排（按工艺类型占槽）
    -- 变更：2026-09-28 底座/前加工/包装瀑布分配：组装供应按序扣减，子工单拆行(如C700/D100/D400/E200)；不够则不多分；不扣已领在制库存
    -- 变更：2026-09-28 组装计划数变化时重算按新供应重切并回写未锁 PlanQty（同 Pre 行优先更新）
    -- 变更：2026-09-28 未进本轮配对的未锁行：清挂接（后改为不动 PlanQty，见 2026-10-07）
    -- 变更：2026-10-07 廖尚华-AI生成 未分配清挂接只清 Pre/线/顺序，不动 PlanQty（包装/底座/前加工/直播麦组装跟组装分配量，禁止收到报工再拆行）
    -- 变更：2026-09-28 写入 APS_计划排产分配过程（分配解析用）
    -- 变更：2026-09-28 运行前将历史过程 Status=0；本批写入默认 Status=1；视图只显有效
    -- 变更：2026-09-29 联动计划日数量：跟组装同日同量；尾数按未完成/售后排满规则
    -- 变更：2026-09-29 分配前先 EXEC P_新组装计划自动重算含前后工序（自动计划）
    -- 变更：2026-09-29 分配完成后：重算其他计划 + P_自动把没有排完的订单生成计划
    -- 变更：2026-09-30 需求快照按工单量，不再扣未锁报工；瀑布 Take=MIN(工单量,组装PlanQty)，包装/底座/前加工计划数跟组装
    -- 变更：2026-10-04 廖尚华-AI生成 #Child排除工单状态25/26；空闲工序含状态26可复活；补行LineNum按MAX+1避免撞号
    -- 变更：2026-10-06 廖尚华-AI生成 联动只看组装委外(AsmIsOut)，锁定支路不再用前加工线 ParentID=394
    -- 变更：2026-10-06 廖尚华-AI生成 联动计划 SystemViewSort 与组装一致
    -- 变更：2026-10-06 廖尚华-AI生成 IsLock=锁拉线/顺序；组装未排时不清线序（不拦退回按钮）
    -- 变更：2026-10-06 廖尚华-AI生成 包装 Merge 含+：按 FO 匹配多组装，计划数 SUM 仍一行
    -- 变更：2026-10-06 廖尚华-AI生成 包装提前期按场景：售后+7，机头委外厂内包装+5，厂内包装+4
    -- 变更：2026-10-06 廖尚华-AI生成 未锁排产则重写指定日期：组装=开始日期，前后工序=组装开始+LeadDay
    -- 变更：2026-10-07 廖尚华-AI生成 直播麦 BOM 取同号 ERP 工单用料（APS 工单无 OrderBOM）
    -- 变更：2026-10-07 廖尚华-AI生成 直播麦：包装锚点；欠数=UnIssuedQty-配套库存-在制(递减)；跨销售单按料+组织+下单日分组装；Extend1=前工序计划；排除直播麦干扰蓝牙锚点/清挂接
    -- 变更：2026-10-07 廖尚华-AI生成 直播麦组装分线：已有线且 Dev_Organize.Status=1 才保留，否则写包装线
    -- 变更：2026-11-21 廖尚华-AI生成 直播麦组装分线改回旧逻辑：可做该工序(OrganizeProcessID)+启用才保留，否则优先拉体/候选线；禁止抄包装线
    -- 变更：2026-11-21 廖尚华-AI生成 厂内转委外：包装/底座/前加工 Pre 挂已结案厂内组装时改挂唯一委外组装（分配前后各一次）
    -- 变更：2026-11-21 廖尚华-AI生成 直播麦组装分线收口：未配对历史行若挂不可做线(如包装M5)则按优先拉体重分
    -- 变更：2026-11-21 廖尚华-AI生成 5b/#LiveMicCleared按ProcessGroupRemark2与本轮#Asm收口，禁止IsAll全局误清
    -- 变更：2026-11-21 廖尚华-AI生成 直播麦组装分线对齐0821：本单Extend15→优先拉体→历史Extend15→可做线
    -- 变更：2026-10-07 廖尚华-AI生成 直播麦过程写跳过行：未领=0/无欠数/无组装供应（ChildType=直播麦跳过）
    -- 变更：2026-10-08 廖尚华-AI生成 未分配只清 ProcessPlanIDPre，保留线/顺序（包装/底座/前加工/直播麦组装）
    -- 变更：2026-11-16 廖尚华-AI生成 同单防超：需求扣 Status=26 已占PlanQty；5b清挂接PlanQty收到HasQty，避免再补满额
    -- 变更：2026-11-20 廖尚华-AI生成 Frozen只按 Status=26 的 HasQty（有报工才占需求）；空闲满额26(HasQty=0)可进需求复活写Pre
    -- 变更：2026-11-16 廖尚华-AI生成 售后日计划尾数：底座/前加工与包装同，未完成-已排加在最后一天
    -- 变更：2026-11-16 廖尚华-AI生成 售后：底座/前加工与包装同口径，瀑布按工单量分完（Take=RemainQty，不按组装池封顶）
    -- 变更：2026-11-14 廖尚华-AI生成 合并包装(+)取消多组装SUM并一行：每组装各留分配数与Pre（如2线A拉5170、蓝牙组装A余量分行）
    -- 变更：2026-11-14 廖尚华-AI生成 包装供应预占：本轮不参与需求的包装已占(Plan/Has)按 FO 扣 RemainQty；合并+按 Pre 组装 FO 扣，避免合并包装超量
    -- 变更：2026-11-14 廖尚华-AI生成 分配参与改 CompletionStatus=0；DemandRn 优先 CompletionDate 空；不再用 Extend4 结案判断
    -- 变更：2026-10-11 廖尚华-AI生成 包装：工单状态 Extend4 为结案/完工/结算时不参与分配（5b 不清挂接）（已由2026-11-14 CompletionStatus 替代）
    -- 变更：2026-10-11 廖尚华-AI生成 直播麦组装结案/完工/结算：未分到也不清 Pre
    -- 变更：2026-10-08 廖尚华-AI生成 底座/前加工/直播麦组装：工单状态 Extend4 为结案/完工/结算时不参与分配（已由2026-11-14 CompletionStatus 替代）
    -- 变更：2026-10-08 廖尚华-AI生成 同 Pre 绑行：有量优先；同单无有量行时零量挂接行仍可绑（单行开工 PlanQty=0 可分）
    -- 变更：2026-10-08 廖尚华-AI生成 底座/前加工瀑布配对：数量相等优先，其次同委外 OrderNo，再原序
    -- 变更：2026-10-08 廖尚华-AI生成 厂内分线工时=页面口径(PlanQty-PCHasQty)/(SignleCapacity×线上人数)
    -- 变更：2026-10-22 廖尚华-AI生成 售后：同FO组装备注售后则包装也算售后(LeadDay+7)；售后包装瀑布按工单量分完为止
    -- 变更：2026-10-22 廖尚华-AI生成 售后包装日计划：重算后仍跟组装日量，尾数加在最后一天（分完为止）
    -- 变更：2026-10-22 廖尚华-AI生成 包装 SystemViewSort：过程最后按 StartDate,SystemViewSort 走号
    -- 变更：2026-11-14 廖尚华-AI生成 5b未分到清Pre时 HasQty>0 不清；已报工空Pre按同单/同FO回填
    -- 变更：2026-11-21 廖尚华-AI生成 APS_Process.Remark2=自动 禁止保留手工计划，回写为后工序/前工序/联动等对应 Extend1（Remark2=手动仍可手工）
    -- 变更：2026-11-21 廖尚华-AI生成 已报完包装：当前Pre组装计划数盖不住报工则整行改挂同FO能盖住的组装；供应预占按Pre扣RemainQty（多对多瀑布）
    -- 变更：2026-11-22 廖尚华-AI生成 瀑布配对：包装/底座/前加工优先 RemainQty=供应剩余(数量相同)；锁定预占 AllocPlanQty 不得超过组装计划数
    -- 变更：2026-11-22 廖尚华-AI生成 5c先P_自动把没有排完压缩PlanQty，再其他计划重算（避免日计划按压缩前虚高OweQty写出）
    -- 变更：2026-11-22 廖尚华-AI生成 合并包装(+)：原逻辑同FO只允许一条组装供应，避免重复消费。
    -- 变更：2026-12-12 合并包装：允许同FO下多条有效组装计划分别供货；按每条供应剩余量和包装剩余需求扣减，保留FO白名单。
    -- 变更：2026-12-12 未匹配旧计划行：同需求本轮已有有效组装锚点时，旧Pre已不在#Asm的未锁无报工自动行也纳入退回收口。
    -- 变更：2026-12-12 单FO包装已报工计划优先绑定有足够报工量的同FO组装，并避免零报工包装行抢占该锚点。
    -- 变更：2026-11-22 廖尚华-AI生成 组装锚点同FO：在9016优先，其次有报工；厂内转委外后无报工且不在9016的剔除
    -- 变更：2026-11-22 廖尚华-AI生成 撤销5b2系统自动补充日产改挂（报工明细留原行，禁止改APS_DayProduction.ProcessPlanID）

    -- 变更：2026-11-27 廖尚华-AI生成 被ParentOrderID挂住的底座前加工组装不分配
-- 变更：2026-11-27 廖尚华-AI生成 性能：其他计划跟随IsAll；联动局部收口；结案锚点要未完工商
-- 变更：2026-11-27 廖尚华-AI生成 大康重算跳过直播麦段以提速
-- 变更：2026-11-27 廖尚华-AI生成 待重排/锚点写订单操作日志
-- 变更：2026-11-27 廖尚华-AI生成 待重排日志改CONCAT
    -- 变更：2026-11-30 廖尚华-AI生成 IsAll=0 用入口待重排快照建#Asm（前后工序清Extend2后不再丢锚点）；合并包装补锚点同口径
    -- 变更：2026-11-30 廖尚华-AI生成 LockPlanQty=1 子件优先分配；5b退回不得清锁计划数行
    -- 变更：2026-11-30 廖尚华-AI生成 锁计划数且PlanQty=0允许回写分配数（有数仍锁死，避免永远进不了滚动）
    -- 变更：2026-11-30 廖尚华-AI生成 锁计划数且PlanQty=0不走锁预占(Alloc=0)，避免盖掉瀑布回写
    -- 变更：2026-12-01 廖尚华-AI生成 售后(IsAfterSale=1)回写PlanQty不封顶组装数（瀑布已按工单量分完）
SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Today DATE = CAST(GETDATE() AS DATE);
    DECLARE @Now DATETIME = GETDATE();
    DECLARE @AccountName NVARCHAR(50) = CASE WHEN @Account = 'system' THEN N'system' ELSE @Account END;
    DECLARE @RunBatchID UNIQUEIDENTIFIER = NEWID();
    DECLARE @StepNo INT = 0;

    IF OBJECT_ID(N'dbo.APS_计划排产分配过程', N'U') IS NOT NULL
    BEGIN
        /* 历史批次标无效，页面视图过滤掉；超 30 天物理删除 */
        IF COL_LENGTH(N'dbo.APS_计划排产分配过程', N'Status') IS NOT NULL
            UPDATE dbo.APS_计划排产分配过程
            SET Status = 0
            WHERE Status <> 0;

        DELETE FROM dbo.APS_计划排产分配过程
        WHERE RunOn < DATEADD(DAY, -30, @Now);
    END


    /* ---------- 厂内转委外：子工序 Pre 仍挂已结案厂内组装 → 改挂唯一委外组装 ----------
       补 P_厂内结案自动转委外 只处理「委外子单+ERPID链」的缺口：
       厂内包装/底座/前加工 Pre 仍指向已结案厂内组装时，按 ParentPlanID/ERPID 找到唯一委外组装改挂。
       创建人：廖尚华-AI生成 2026-11-21 */
    UPDATE Rel
    SET    Rel.ProcessPlanIDPre = Asm.NewAsmPlanID,
           Rel.MasterPlanID     = Asm.NewAsmPlanID,
           Rel.Extend7 = CASE
                             WHEN Rel.Extend7 IS NULL OR Rel.Extend7 = N''
                               THEN CAST(Asm.NewAsmPlanID AS NVARCHAR(50))
                             WHEN ISNUMERIC(Rel.Extend7) = 1
                              AND CONVERT(BIGINT, Rel.Extend7) IN (
                                    Asm.OldAsmPlanID,
                                    ISNULL(Rel.ProcessPlanIDPre, -1),
                                    ISNULL(Rel.MasterPlanID, -1)
                                  )
                               THEN CAST(Asm.NewAsmPlanID AS NVARCHAR(50))
                             ELSE Rel.Extend7
                         END,
           Rel.ModifyedOn       = @Now,
           Rel.ModifiedBy       = @Account,
           Rel.ModifiedByName   = @AccountName
    FROM   dbo.APS_ProcessPlan Rel
           INNER JOIN dbo.APS_Order ORel WITH (NOLOCK)
                   ON ORel.OrderID = Rel.OrderID
                  AND ORel.DataSource = N'APS工单'
                  AND ISNULL(ORel.CompletionStatus, 0) = 0
                  AND ORel.ProcessGroupID IN (
                         N'P2507310001',  -- 蓝牙包装
                         N'P2507310003',  -- 前加工
                         N'P2507310005'   -- 底座
                      )
           INNER JOIN dbo.APS_ProcessPlan OldAsm WITH (NOLOCK)
                   ON OldAsm.ProcessPlanID = Rel.ProcessPlanIDPre
           INNER JOIN dbo.APS_Order OOld WITH (NOLOCK)
                   ON OOld.OrderID = OldAsm.OrderID
                  AND OOld.DataSource = N'APS工单'
                  AND OOld.OrderType = N'厂内'
                  AND ISNULL(OOld.CompletionStatus, 0) = 1
           CROSS APPLY (
               SELECT
                   MIN(ww.ProcessPlanID) AS NewAsmPlanID,
                   OldAsm.ProcessPlanID  AS OldAsmPlanID,
                   COUNT(*)              AS HitCnt
               FROM dbo.APS_ProcessPlan ww WITH (NOLOCK)
               INNER JOIN dbo.APS_Order oww WITH (NOLOCK)
                       ON oww.OrderID = ww.OrderID
                      AND oww.DataSource = N'APS工单'
                      AND oww.OrderType = N'委外'
                      AND ISNULL(oww.CompletionStatus, 0) = 0
                      AND oww.ProcessGroupID IN (
                             N'P2507310006',  -- 蓝牙组装
                             N'P2508210001',
                             N'P2508210002'
                          )
               WHERE ww.ProcessPlanID <> Rel.ProcessPlanID
                 AND ISNULL(ww.PlanQty, 0) > 0
                 AND (
                       (ww.ParentPlanID IS NOT NULL AND ww.ParentPlanID = OldAsm.ProcessPlanID)
                    OR (ww.ERPID IS NOT NULL AND ww.ERPID <> N''
                        AND ISNUMERIC(ww.ERPID) = 1
                        AND CONVERT(BIGINT, ww.ERPID) = OldAsm.ProcessPlanID)
                     )
           ) Asm
    WHERE  ISNULL(Rel.IsLock, 0) = 0
           AND Rel.ProcessPlanIDPre IS NOT NULL
           AND Asm.HitCnt = 1
           AND Asm.NewAsmPlanID IS NOT NULL
           AND ISNULL(Rel.ProcessPlanIDPre, -1) <> Asm.NewAsmPlanID;
        
    /*APS20261130入口待重排快照：前后工序会清 Extend2，#Asm 必须用本表而非事后 Extend2*/
    IF OBJECT_ID('tempdb..#PendingReplanPP') IS NOT NULL DROP TABLE #PendingReplanPP;
    SELECT PP.ProcessPlanID, PP.OrderID
    INTO #PendingReplanPP
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    WHERE PP.Extend2 = N'待重排';
    CREATE CLUSTERED INDEX IX_PendingReplanPP ON #PendingReplanPP (ProcessPlanID);
    CREATE NONCLUSTERED INDEX IX_PendingReplanPP_Ord ON #PendingReplanPP (OrderID);

    IF OBJECT_ID('tempdb..#PendingReplanFO') IS NOT NULL DROP TABLE #PendingReplanFO;
    SELECT DISTINCT O.SourceOrderNoMerge
    INTO #PendingReplanFO
    FROM #PendingReplanPP PR
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PR.OrderID
    WHERE O.SourceOrderNoMerge <> '';
    CREATE CLUSTERED INDEX IX_PendingReplanFO ON #PendingReplanFO (SourceOrderNoMerge);

    /*APS20261127待重排订单操作日志：分配前（前后工序重算前）快照*/
    IF OBJECT_ID(N'dbo.APS_OrderOperateLog', N'U') IS NOT NULL
    BEGIN
        DECLARE @PendingBefore INT = (
            SELECT COUNT(*) FROM dbo.APS_ProcessPlan PP0 WITH (NOLOCK)
            WHERE ISNULL(PP0.Extend2, N'') = N'待重排');
        DECLARE @PendingBeforeOrd INT = (
            SELECT COUNT(DISTINCT PP0.OrderID) FROM dbo.APS_ProcessPlan PP0 WITH (NOLOCK)
            WHERE ISNULL(PP0.Extend2, N'') = N'待重排');
        INSERT INTO dbo.APS_OrderOperateLog
        (OrderID, OrderNo, OrganizeID, OperateType, OperateLog,
         Status, CreatedBy, CreatedByName, CreatedOn, SyncDatetime, DataSource, Remark1, Remark2)
        SELECT O.OrderID, O.OrderNo, O.MFGOrganizeID, N'分配诊断',
               CONCAT(N'P_计划排产自动分配：入口待重排',
                      N'；IsAll=', CAST(@IsAll AS NVARCHAR(2)),
                      N'；Batch=', CAST(@RunBatchID AS NVARCHAR(40)),
                      N'；本单待重排工序计划=', CAST(X.Cnt AS NVARCHAR(20)),
                      N'；全局待重排工序计划=', CAST(@PendingBefore AS NVARCHAR(20)),
                      N'；全局待重排单数=', CAST(@PendingBeforeOrd AS NVARCHAR(20)),
                      N'；ProcessPlanID=', ISNULL(X.PPList, N'')),
               1, @Account, @AccountName, @Now, @Now, O.DataSource,
               LEFT(CONCAT(CAST(@RunBatchID AS NVARCHAR(40)), N'|PendingBefore|PP=', @PendingBefore, N'|Ord=', @PendingBeforeOrd), 2000),
               N'PendingBefore'
        FROM (
            SELECT PP.OrderID, COUNT(*) AS Cnt,
                   STRING_AGG(CAST(PP.ProcessPlanID AS NVARCHAR(20)), N',') WITHIN GROUP (ORDER BY PP.ProcessPlanID) AS PPList
            FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
            WHERE ISNULL(PP.Extend2, N'') = N'待重排'
            GROUP BY PP.OrderID
        ) X
        INNER JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = X.OrderID;
    END
/* ---------- 0) 分配前：新组装计划自动重算含前后工序 ---------- */
    EXEC [dbo].[P_新组装计划自动重算含前后工序]
        @IsAll,
        'system',
        N'自动计划',
        0,
        '',
        @ProcessGroupRemark2;

        
    /*APS20261127待重排订单操作日志：前后工序重算后仍待重排*/
    IF OBJECT_ID(N'dbo.APS_OrderOperateLog', N'U') IS NOT NULL
    BEGIN
        DECLARE @PendingAfter INT = (
            SELECT COUNT(*) FROM dbo.APS_ProcessPlan PP0 WITH (NOLOCK)
            WHERE ISNULL(PP0.Extend2, N'') = N'待重排');
        DECLARE @PendingAfterOrd INT = (
            SELECT COUNT(DISTINCT PP0.OrderID) FROM dbo.APS_ProcessPlan PP0 WITH (NOLOCK)
            WHERE ISNULL(PP0.Extend2, N'') = N'待重排');
        INSERT INTO dbo.APS_OrderOperateLog
        (OrderID, OrderNo, OrganizeID, OperateType, OperateLog,
         Status, CreatedBy, CreatedByName, CreatedOn, SyncDatetime, DataSource, Remark1, Remark2)
        SELECT O.OrderID, O.OrderNo, O.MFGOrganizeID, N'分配诊断',
               CONCAT(N'P_计划排产自动分配：前后工序后仍待重排',
                      N'；IsAll=', CAST(@IsAll AS NVARCHAR(2)),
                      N'；Batch=', CAST(@RunBatchID AS NVARCHAR(40)),
                      N'；本单仍待重排=', CAST(X.Cnt AS NVARCHAR(20)),
                      N'；全局仍待重排工序计划=', CAST(@PendingAfter AS NVARCHAR(20)),
                      N'；全局仍待重排单数=', CAST(@PendingAfterOrd AS NVARCHAR(20)),
                      N'；ProcessPlanID=', ISNULL(X.PPList, N'')),
               1, @Account, @AccountName, GETDATE(), GETDATE(), O.DataSource,
               LEFT(CONCAT(CAST(@RunBatchID AS NVARCHAR(40)), N'|PendingAfter|PP=', @PendingAfter, N'|Ord=', @PendingAfterOrd), 2000),
               N'PendingAfter'
        FROM (
            SELECT PP.OrderID, COUNT(*) AS Cnt,
                   STRING_AGG(CAST(PP.ProcessPlanID AS NVARCHAR(20)), N',') WITHIN GROUP (ORDER BY PP.ProcessPlanID) AS PPList
            FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
            WHERE ISNULL(PP.Extend2, N'') = N'待重排'
            GROUP BY PP.OrderID
        ) X
        INNER JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = X.OrderID;
    END

    select ProcessPlanID,ProcessGroupRemark2
    into #4v9
    from V_APS_MOPlanStep4V9
/* ---------- 1) 锚点：组装工序计划（数据源=V_APS_计划排产自动分配） ----------
       视图只用：ProcessPlanID、OrderID、PlanQty、LineID、ViewSort、MaterialID
       不用视图：Qty、HasQty1、OrderDate、ProcessGroupID、PCStartDate、StartDate */
    IF OBJECT_ID('tempdb..#Asm') IS NOT NULL DROP TABLE #Asm;
    SELECT
        V.ProcessPlanID AS AsmProcessPlanID,
        V.OrderID       AS AsmOrderID,
        O.OrderNo       AS AsmOrderNo,
        V.PlanQty       AS AsmPlanQty,
        O.Qty           AS AsmOrderQty,
        CAST(ISNULL(PP.HasQty1, 0) AS DECIMAL(18, 4)) AS AsmHasQty1,
        CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)) AS AsmHasQty,
        CAST(CASE
                 WHEN EXISTS (
                          SELECT 1
                          FROM  #4v9 M WITH (NOLOCK)
                          WHERE M.ProcessPlanID = V.ProcessPlanID
                            AND (
                                  @ProcessGroupRemark2 = N''
                               OR M.ProcessGroupRemark2 = @ProcessGroupRemark2
                                )
                      )
                 THEN 1
                 ELSE 0
             END AS BIT) AS In9016,
        CAST(O.OrderDate AS DATE) AS AsmOrderDate,
        O.SourceOrderNoMerge,
        O.SourceOrderNo AS AsmSourceOrderNo,
        PG.ProcessGroupName,
        PG.Remark2       AS ProcessGroupRemark2,
        V.LineID         AS AsmLineID,
        V.ViewSort       AS AsmViewSort,
        PP.PCStartDate   AS AsmPCStartDate,
        PP.StartDate     AS AsmStartDate,
        V.MaterialID     AS AsmMaterialID,
        Org.Area         AS AsmArea,
        Org.Remark3      AS AsmRemark3,
        Org.ParentID     AS AsmParentID,
        CASE WHEN ISNULL(Org.ParentID, 0) = 394 THEN 1 ELSE 0 END AS AsmIsOut
    INTO #Asm
    FROM dbo.[V_APS_计划排产自动分配] V WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = V.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
           ON Org.OrganizeID = V.LineID
    LEFT JOIN dbo.APS_ProcessPlan PP WITH (NOLOCK)
           ON PP.ProcessPlanID = V.ProcessPlanID
    WHERE PG.ProcessGroupName LIKE N'%组装%'
      AND PG.ProcessGroupName <> N'直播麦组装'
      AND O.SourceOrderNoMerge <> ''
      AND ISNULL(V.PlanQty, 0) > 0
      AND (
            @ProcessGroupRemark2 = N''
         OR PG.Remark2 = @ProcessGroupRemark2
          )
      AND (
            @IsAll = 1
         OR EXISTS (
                SELECT 1 FROM #PendingReplanPP PR
                WHERE PR.ProcessPlanID = PP.ProcessPlanID
            )
         OR EXISTS (
                SELECT 1 FROM #PendingReplanFO F
                WHERE F.SourceOrderNoMerge = O.SourceOrderNoMerge
            )
          )
      /*APS20261127被Parent挂住不分配：组装已被委外ParentOrderID挂住则不进锚点*/
      AND NOT EXISTS (
            SELECT 1
            FROM dbo.APS_Order PX WITH (NOLOCK)
            WHERE PX.ParentOrderID = O.OrderID
              AND PX.DataSource = N'APS工单'
          )

      /* 未结案；或同 FO 仍有底座/前加工/包装需分配时，结案组装仍作锚点 */
      AND (
            O.CompletionDate IS NULL
         OR EXISTS (
                SELECT 1
                FROM dbo.APS_Order C WITH (NOLOCK)
                INNER JOIN dbo.APS_ProcessGroup G WITH (NOLOCK)
                        ON G.ProcessGroupID = C.ProcessGroupID
                WHERE C.SourceOrderNoMerge = O.SourceOrderNoMerge
                  AND C.DataSource = N'APS工单'
                  /*APS20261127结案锚点要未完工商*/
                  AND ISNULL(C.CompletionStatus, 0) = 0
                  AND (
                        G.ProcessGroupName IN (N'底座', N'前加工')
                     OR G.ProcessGroupName LIKE N'%包装%'
                      )
              )
          );

    CREATE CLUSTERED INDEX IX_Asm_PP ON #Asm (AsmProcessPlanID);
    CREATE NONCLUSTERED INDEX IX_Asm_FO ON #Asm (SourceOrderNoMerge);
    DROP TABLE #4v9
    /*APS20261127清锚点Pre自挂：组装锚点 ProcessPlanIDPre=自己 → 清空*/
    UPDATE PP
    SET    PP.ProcessPlanIDPre = NULL,
           PP.ModifyedOn = @Now,
           PP.ModifiedBy = @Account,
           PP.ModifiedByName = @AccountName
    FROM   dbo.APS_ProcessPlan PP
           INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                   ON O.OrderID = PP.OrderID
           INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
                   ON PG.ProcessGroupID = O.ProcessGroupID
    WHERE  O.DataSource = N'APS工单'
      AND PG.ProcessGroupName LIKE N'%组装%'
      AND PP.ProcessPlanIDPre = PP.ProcessPlanID
      AND PP.ProductionStatus <> 26
      AND (
            @ProcessGroupRemark2 = N''
         OR PG.Remark2 = @ProcessGroupRemark2
          );


    /* 包装 Merge 含+：视图锚点不含已结案/报满组装，补入每 FO 一条
       优先：仍在9016 → 有报工 → 自动计划；同FO已有「9016或报工」锚点则不补
       创建人：廖尚华-AI生成 2026-10-06；2026-11-22 厂内转委外优先口径 */
    INSERT INTO #Asm
    (
        AsmProcessPlanID, AsmOrderID, AsmOrderNo, AsmPlanQty, AsmOrderQty, AsmHasQty1, AsmHasQty, In9016, AsmOrderDate,
        SourceOrderNoMerge, AsmSourceOrderNo, ProcessGroupName, ProcessGroupRemark2,
        AsmLineID, AsmViewSort, AsmPCStartDate, AsmStartDate, AsmMaterialID,
        AsmArea, AsmRemark3, AsmParentID, AsmIsOut
    )
    SELECT
        Z.AsmProcessPlanID, Z.AsmOrderID, Z.AsmOrderNo, Z.AsmPlanQty, Z.AsmOrderQty, Z.AsmHasQty1, Z.AsmHasQty, Z.In9016, Z.AsmOrderDate,
        Z.SourceOrderNoMerge, Z.AsmSourceOrderNo, Z.ProcessGroupName, Z.ProcessGroupRemark2,
        Z.AsmLineID, Z.AsmViewSort, Z.AsmPCStartDate, Z.AsmStartDate, Z.AsmMaterialID,
        Z.AsmArea, Z.AsmRemark3, Z.AsmParentID, Z.AsmIsOut
    FROM (
             SELECT
                 PP.ProcessPlanID AS AsmProcessPlanID,
                 O.OrderID AS AsmOrderID,
                 O.OrderNo AS AsmOrderNo,
                 PP.PlanQty AS AsmPlanQty,
                 O.Qty AS AsmOrderQty,
                 CAST(PP.HasQty1 AS DECIMAL(18, 4)) AS AsmHasQty1,
                 CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)) AS AsmHasQty,
                 CAST(CASE
                          WHEN EXISTS (
                                   SELECT 1
                                   FROM dbo.V_APS_MOPlanStep4V9 M WITH (NOLOCK)
                                   WHERE M.ProcessPlanID = PP.ProcessPlanID
                                     AND (
                                           @ProcessGroupRemark2 = N''
                                        OR M.ProcessGroupRemark2 = @ProcessGroupRemark2
                                         )
                               )
                          THEN 1
                          ELSE 0
                      END AS BIT) AS In9016,
                 CAST(O.OrderDate AS DATE) AS AsmOrderDate,
                 O.SourceOrderNoMerge,
                 O.SourceOrderNo AS AsmSourceOrderNo,
                 PG.ProcessGroupName,
                 PG.Remark2 AS ProcessGroupRemark2,
                 PP.LineID AS AsmLineID,
                 PP.ViewSort AS AsmViewSort,
                 PP.PCStartDate AS AsmPCStartDate,
                 PP.StartDate AS AsmStartDate,
                 PP.MaterialID AS AsmMaterialID,
                 Org.Area AS AsmArea,
                 Org.Remark3 AS AsmRemark3,
                 Org.ParentID AS AsmParentID,
                 CASE WHEN Org.ParentID = 394 THEN 1 ELSE 0 END AS AsmIsOut,
                 ROW_NUMBER() OVER (
                     PARTITION BY LTRIM(RTRIM(S.value))
                     ORDER BY CASE
                                  WHEN EXISTS (
                                           SELECT 1
                                           FROM dbo.V_APS_MOPlanStep4V9 M2 WITH (NOLOCK)
                                           WHERE M2.ProcessPlanID = PP.ProcessPlanID
                                             AND (
                                                   @ProcessGroupRemark2 = N''
                                                OR M2.ProcessGroupRemark2 = @ProcessGroupRemark2
                                                 )
                                       )
                                  THEN 0
                                  WHEN ISNULL(PP.HasQty, 0) > 0 THEN 1
                                  ELSE 2
                              END,
                              CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN 0 ELSE 1 END,
                              CASE WHEN PP.Extend1 = N'自动计划' THEN 0 ELSE 1 END,
                              O.CompletionStatus,
                              PP.ViewSort,
                              PP.ProcessPlanID
                 ) AS Rn
             FROM dbo.APS_Order Pack WITH (NOLOCK)
             INNER JOIN dbo.APS_ProcessGroup PGPack WITH (NOLOCK)
                     ON PGPack.ProcessGroupID = Pack.ProcessGroupID
                    AND PGPack.ProcessGroupName LIKE N'%包装%'
             CROSS APPLY STRING_SPLIT(Pack.SourceOrderNoMerge, N'+') S
             INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                     ON (
                          O.SourceOrderNoMerge = LTRIM(RTRIM(S.value))
                       OR O.SourceOrderNo = LTRIM(RTRIM(S.value))
                        )
             INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
                     ON PG.ProcessGroupID = O.ProcessGroupID
                    AND PG.ProcessGroupName LIKE N'%组装%'
                    AND PG.ProcessGroupName <> N'直播麦组装'
             INNER JOIN dbo.APS_ProcessPlan PP WITH (NOLOCK)
                     ON PP.OrderID = O.OrderID
             LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                    ON Org.OrganizeID = PP.LineID
             WHERE Pack.DataSource = N'APS工单'
               AND Pack.SourceOrderNoMerge LIKE N'%+%'
               AND Pack.ProductionStatus <> 25
               AND LTRIM(RTRIM(S.value)) <> ''
               AND O.DataSource = N'APS工单'
               AND O.Status = 1
               AND PP.LineID > 0
               AND PP.ViewSort > 0
               AND PP.PlanQty > 0
               AND NOT EXISTS (
                       SELECT 1
                       FROM   #Asm A
                       WHERE  A.AsmProcessPlanID = PP.ProcessPlanID
                   )
               /*APS20261130：IsAll=0 只补入口待重排相关 FO，避免前后工序清标后乱补*/
               AND (
                     @IsAll = 1
                  OR EXISTS (
                         SELECT 1 FROM #PendingReplanFO F
                         WHERE F.SourceOrderNoMerge = Pack.SourceOrderNoMerge
                            OR F.SourceOrderNoMerge = LTRIM(RTRIM(S.value))
                            OR Pack.SourceOrderNoMerge LIKE N'%' + F.SourceOrderNoMerge + N'%'
                     )
                   )
               /* 同FO已有「在9016或有报工」锚点才不补；仅弱锚点(转走厂内)仍可补委外 */
               AND NOT EXISTS (
                       SELECT 1
                       FROM   #Asm A
                       WHERE  (
                                A.SourceOrderNoMerge = LTRIM(RTRIM(S.value))
                             OR A.AsmSourceOrderNo = LTRIM(RTRIM(S.value))
                              )
                         AND (
                                ISNULL(A.AsmHasQty, 0) > 0
                             OR ISNULL(A.In9016, 0) = 1
                              )
                   )
         ) Z
    WHERE Z.Rn = 1;

    /* 同FO组装锚点收口：在9016 > 有报工 > 其它；无报工且不在9016且同FO已有优锚点则删（厂内转委外）
       变更：2026-11-22 廖尚华-AI生成 */
    DELETE A
    FROM   #Asm A
    WHERE  ISNULL(A.AsmHasQty, 0) = 0
           AND ISNULL(A.In9016, 0) = 0
           AND EXISTS (
                   SELECT 1
                   FROM   #Asm B
                   WHERE  B.SourceOrderNoMerge = A.SourceOrderNoMerge
                          AND B.AsmProcessPlanID <> A.AsmProcessPlanID
                          AND (
                                ISNULL(B.AsmHasQty, 0) > 0
                             OR ISNULL(B.In9016, 0) = 1
                              )
               );

    ;WITH AsmRank AS
    (
        SELECT A.AsmProcessPlanID,
               ROW_NUMBER() OVER (
                   PARTITION BY A.SourceOrderNoMerge
                   ORDER BY CASE
                                WHEN ISNULL(A.In9016, 0) = 1 THEN 0
                                WHEN ISNULL(A.AsmHasQty, 0) > 0 THEN 1
                                ELSE 2
                            END,
                            ISNULL(A.AsmHasQty, 0) DESC,
                            ISNULL(A.AsmHasQty1, 0) DESC,
                            A.AsmProcessPlanID
               ) AS Rn
        FROM   #Asm A
    )
    DELETE A
    FROM   #Asm A
           INNER JOIN AsmRank R
                   ON R.AsmProcessPlanID = A.AsmProcessPlanID
                  AND R.Rn > 1 AND 1=2

        
    /*APS20261127待重排订单操作日志：#Asm 收口后供应锚点*/
    IF OBJECT_ID(N'dbo.APS_OrderOperateLog', N'U') IS NOT NULL
       AND OBJECT_ID(N'tempdb..#Asm') IS NOT NULL
    BEGIN
        DECLARE @AsmCnt INT = (SELECT COUNT(*) FROM #Asm);
        INSERT INTO dbo.APS_OrderOperateLog
        (OrderID, OrderNo, OrganizeID, OperateType, OperateLog,
         Status, CreatedBy, CreatedByName, CreatedOn, SyncDatetime, DataSource, Remark1, Remark2)
        SELECT A.AsmOrderID, A.AsmOrderNo, O.MFGOrganizeID, N'分配诊断',
               CONCAT(N'P_计划排产自动分配：进入供应锚点',
                      N'；IsAll=', CAST(@IsAll AS NVARCHAR(2)),
                      N'；Batch=', CAST(@RunBatchID AS NVARCHAR(40)),
                      N'；AsmProcessPlanID=', CAST(A.AsmProcessPlanID AS NVARCHAR(20)),
                      N'；需求单=', ISNULL(A.SourceOrderNoMerge, N''),
                      N'；全局Asm锚点数=', CAST(@AsmCnt AS NVARCHAR(20))),
               1, @Account, @AccountName, GETDATE(), GETDATE(), O.DataSource,
               LEFT(CONCAT(CAST(@RunBatchID AS NVARCHAR(40)), N'|AsmAnchor|Asm=', @AsmCnt), 2000),
               N'AsmAnchor'
        FROM #Asm A
        LEFT JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = A.AsmOrderID;
    END
/* ---------- 2) 待分配：同 FO 底座/前加工/包装（只要 APS工单） ----------
       底座/前加工/包装：CompletionStatus=0 才参与；CompletionDate 空优先（见 DemandRn） */
    IF OBJECT_ID('tempdb..#Child') IS NOT NULL DROP TABLE #Child;
    SELECT DISTINCT
        O.OrderID,
        O.OrderNo,
        O.SourceOrderNoMerge,
        O.MaterialID,
        O.ProcessGroupID,
        PG.ProcessGroupName,
        CAST(ISNULL(O.Qty, 0) AS DECIMAL(18, 4)) AS OrderQty,
        CAST(O.OrderDate AS DATE) AS OrderDate,
        CASE
            WHEN PG.ProcessGroupName = N'底座' THEN N'底座'
            WHEN PG.ProcessGroupName = N'前加工' THEN N'前加工'
            WHEN PG.ProcessGroupName LIKE N'%包装%' THEN N'包装'
            ELSE N'其它'
        END AS ChildType,
        CASE
            WHEN EXISTS (
                    SELECT 1
                    FROM dbo.APS_ProcessPlan PP0 WITH (NOLOCK)
                    WHERE PP0.OrderID = O.OrderID
                      AND (
                            PP0.Remark1 LIKE N'%售后%'
                         OR PP0.Remark2 LIKE N'%售后%'
                          )
                 )
                 OR EXISTS (
                    SELECT 1
                    FROM dbo.APS_Order AO WITH (NOLOCK)
                    INNER JOIN dbo.APS_ProcessGroup APG WITH (NOLOCK)
                            ON APG.ProcessGroupID = AO.ProcessGroupID
                    INNER JOIN dbo.APS_ProcessPlan APP WITH (NOLOCK)
                            ON APP.OrderID = AO.OrderID
                    WHERE AO.DataSource = N'APS工单'
                      AND AO.Status = 1
                      AND AO.SourceOrderNoMerge <> ''
                      AND APG.ProcessGroupName LIKE N'%组装%'
                      AND APG.ProcessGroupName <> N'直播麦组装'
                      AND (
                            APP.Remark1 LIKE N'%售后%'
                         OR APP.Remark2 LIKE N'%售后%'
                          )
                      AND (
                            AO.SourceOrderNoMerge = O.SourceOrderNoMerge
                         OR (
                              O.SourceOrderNoMerge LIKE N'%+%'
                          AND (
                                O.SourceOrderNoMerge LIKE AO.SourceOrderNoMerge + N'+%'
                             OR O.SourceOrderNoMerge LIKE N'%+' + AO.SourceOrderNoMerge
                             OR O.SourceOrderNoMerge LIKE N'%+' + AO.SourceOrderNoMerge + N'+%'
                              )
                            )
                          )
                 )
            THEN 1
            ELSE 0
        END AS IsAfterSale
    INTO #Child
    FROM dbo.APS_Order O WITH (NOLOCK)
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    WHERE O.SourceOrderNoMerge <> ''
      AND O.DataSource = N'APS工单'
      AND O.ProductionStatus <> 25   /* 已完成不参与；待排产(26)可分配 */
      AND (
            PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/
         OR (PG.ProcessGroupName LIKE N'%包装%' AND PG.ProcessGroupName <> N'直播麦包装')
          )
      /* 底座/前加工/包装：未完工(CompletionStatus=0)才参与 */
      AND ISNULL(O.CompletionStatus, 0) = 0
      /*APS20261127被Parent挂住不分配：底座/前加工已被ParentOrderID挂住则不进需求*/
      AND NOT (
            PG.ProcessGroupName IN (N'底座', N'前加工')
        AND EXISTS (
                SELECT 1
                FROM dbo.APS_Order PX WITH (NOLOCK)
                WHERE PX.ParentOrderID = O.OrderID
                  AND PX.DataSource = N'APS工单'
              )
          )

      /*APS20261127排除结案入库0厂内*/
      AND NOT (
            PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/
        AND O.OrderType = N'厂内'
        AND O.Extend4 = N'结案'
        AND ISNULL(O.CompletionQty, 0) = 0
          )
      AND EXISTS (
            SELECT 1
            FROM #Asm A
            WHERE A.SourceOrderNoMerge = O.SourceOrderNoMerge
               OR (
                    PG.ProcessGroupName LIKE N'%包装%'
                    AND O.SourceOrderNoMerge LIKE N'%+%'
                    AND EXISTS (
                          SELECT 1
                          FROM STRING_SPLIT(O.SourceOrderNoMerge, N'+') S
                          WHERE LTRIM(RTRIM(S.value)) <> ''
                            AND (
                                  LTRIM(RTRIM(S.value)) = A.SourceOrderNoMerge
                               OR LTRIM(RTRIM(S.value)) = A.AsmSourceOrderNo
                                )
                        )
                  )
          );

    CREATE CLUSTERED INDEX IX_Child_Order ON #Child (OrderID);
    CREATE NONCLUSTERED INDEX IX_Child_FO ON #Child (SourceOrderNoMerge, ChildType);

    IF OBJECT_ID('tempdb..#PackPlusFO') IS NOT NULL DROP TABLE #PackPlusFO;
    SELECT C.OrderID,
           LTRIM(RTRIM(S.value)) AS FO
    INTO   #PackPlusFO
    FROM   #Child C
           CROSS APPLY STRING_SPLIT(C.SourceOrderNoMerge, N'+') S
    WHERE  C.ChildType = N'包装'
           AND C.SourceOrderNoMerge LIKE N'%+%'
           AND LTRIM(RTRIM(S.value)) <> '';

    CREATE NONCLUSTERED INDEX IX_PackPlusFO ON #PackPlusFO (OrderID, FO);

   /* ---------- 3) 瀑布分配：组装供应 × 子工单需求（底座/前加工/包装各自独立）----------
       例：组装 A=800 B=600；包装 C=700 D=500 E=900
       → C=700(挂A), D=100(挂A), D=400(挂B), E=200(挂B)；组装不够则后面少分/不分
       不扣已领/在制/库存；锁定/手工计划先行占用供与需
       优先复用本单已有工序计划行，不够再 INSERT */
    IF OBJECT_ID('tempdb..#Pair') IS NOT NULL DROP TABLE #Pair;
    CREATE TABLE #Pair
    (
        PairRowID            INT            IDENTITY(1, 1) NOT NULL,
        OrderID              BIGINT         NOT NULL,
        SourceOrderNoMerge   VARCHAR(100)   NULL,
        MaterialID           BIGINT         NULL,
        ProcessGroupID       VARCHAR(50)    NULL,
        ProcessGroupName     NVARCHAR(100)  NULL,
        OrderQty             DECIMAL(18, 4) NULL,
        ChildType            NVARCHAR(20)   NULL,
        ProcessPlanID        BIGINT         NULL,
        ProcessID            NVARCHAR(50)   NULL,
        LineNum              INT            NULL,
        IsLock               INT            NULL,
        LockPlanQty          INT            NULL,
        HasQty               DECIMAL(18, 4) NULL,
        LineID               BIGINT         NULL,
        LineParentID         BIGINT         NULL,
        AsmProcessPlanID     BIGINT         NULL,
        AsmPlanQty           DECIMAL(18, 4) NULL,
        AsmLineID            BIGINT         NULL,
        AsmViewSort          INT            NULL,
        AsmIsOut             BIT            NULL,
        AsmPCStartDate       DATETIME       NULL,
        AsmStartDate         DATETIME       NULL,
        AsmArea              NVARCHAR(100)  NULL,
        AsmRemark3           NVARCHAR(100)  NULL,
        AsmParentID          BIGINT         NULL,
        AllocPlanQty         DECIMAL(18, 4) NULL,
        AllocLeadDay         INT            NULL,
        AllocExtend1         NVARCHAR(30)   NULL,
        AllocPCStartDate     DATE           NULL
    );

    IF OBJECT_ID('tempdb..#Demand') IS NOT NULL DROP TABLE #Demand;
    SELECT
        C.OrderID,
        C.OrderNo,
        C.SourceOrderNoMerge,
        C.MaterialID,
        C.ProcessGroupID,
        C.ProcessGroupName,
        C.OrderQty,
        C.OrderDate,
        C.ChildType,
        C.IsAfterSale,
        Pid.ProcessID,
        ROW_NUMBER() OVER (
            PARTITION BY C.SourceOrderNoMerge, C.ChildType
            ORDER BY
                /*APS20261130：LockPlanQty=1 优先于其它需求排序*/
                CASE WHEN Pid.HasLockPlanQty = 1 THEN 0 ELSE 1 END,
                /* 底座/前加工/包装：有报工→CompletionDate空优先→数量相等→非行1→行号→MinProcessPlanID→下单日→OrderID */
                CASE WHEN Pid.HasQty > 0 THEN 0 ELSE 1 END,
                CASE WHEN O0.CompletionDate IS NULL THEN 0 ELSE 1 END,
                CASE
                    WHEN EXISTS (
                            SELECT 1
                            FROM #Asm A
                            WHERE A.SourceOrderNoMerge = C.SourceOrderNoMerge
                              AND A.AsmPlanQty = C.OrderQty
                         )
                      OR (
                            C.SourceOrderNoMerge LIKE N'%+%'
                            AND EXISTS (
                                SELECT 1
                                FROM #PackPlusFO M
                                INNER JOIN #Asm A
                                        ON (M.FO = A.SourceOrderNoMerge OR M.FO = A.AsmSourceOrderNo)
                                WHERE M.OrderID = C.OrderID
                                  AND A.AsmPlanQty = C.OrderQty
                            )
                         )
                    THEN 0
                    ELSE 1
                END,
                CASE WHEN O0.LineNum = 1 THEN 1 ELSE 0 END,
                O0.LineNum,
                CASE WHEN Pid.MinProcessPlanID IS NULL THEN 9223372036854775807 ELSE Pid.MinProcessPlanID END,
                CASE WHEN C.OrderDate IS NULL THEN '19000101' ELSE C.OrderDate END,
                C.OrderID
        ) AS DemandRn,
        /* 需求=工单量−同单 Status=26 真占用(HasQty)；空闲26(HasQty=0)不占，可进需求复活写Pre
           锁定/手工仍走后面 #Pair 预占；21 开立行本轮可重绑重写，不在此扣
           变更：2026-11-16 廖尚华-AI生成；2026-11-20 改为只扣有报工的26 */
        CAST(CASE
                 WHEN ISNULL(C.OrderQty, 0) > ISNULL(Frozen.FrozenQty, 0)
                 THEN ISNULL(C.OrderQty, 0) - ISNULL(Frozen.FrozenQty, 0)
                 ELSE 0
             END AS DECIMAL(18, 4)) AS RemainQty
    INTO #Demand
    FROM #Child C
    INNER JOIN dbo.APS_Order O0 WITH (NOLOCK)
            ON O0.OrderID = C.OrderID
           AND ISNULL(O0.CompletionStatus, 0) = 0
           AND O0.ProductionStatus <> 25
    OUTER APPLY (
        SELECT
            MIN(PPX.ProcessPlanID) AS MinProcessPlanID,
            SUM(PPX.HasQty) AS HasQty,
            (
                SELECT TOP 1 PP2.ProcessID
                FROM dbo.APS_ProcessPlan PP2 WITH (NOLOCK)
                WHERE PP2.OrderID = C.OrderID
                  AND PP2.ProcessID <> ''
                  AND PP2.ProductionStatus <> 26
                ORDER BY PP2.ProcessPlanID
            ) AS ProcessID,
            /*APS20261130：同单任一行锁计划数则需求优先*/
            CASE WHEN EXISTS (
                    SELECT 1
                    FROM dbo.APS_ProcessPlan PPL WITH (NOLOCK)
                    WHERE PPL.OrderID = C.OrderID
                      AND PPL.LockPlanQty = 1
                 ) THEN 1 ELSE 0 END AS HasLockPlanQty
        FROM dbo.APS_ProcessPlan PPX WITH (NOLOCK)
        WHERE PPX.OrderID = C.OrderID
          AND PPX.ProductionStatus <> 26
    ) Pid
    OUTER APPLY (
        /* 有报工的26才占需求；满额但无报工的空闲26不挡复活 */
        SELECT CAST(SUM(ISNULL(PPF.HasQty, 0)) AS DECIMAL(18, 4)) AS FrozenQty
        FROM dbo.APS_ProcessPlan PPF WITH (NOLOCK)
        WHERE PPF.OrderID = C.OrderID
          AND PPF.ProductionStatus = 26
          AND ISNULL(PPF.HasQty, 0) > 0
    ) Frozen
    WHERE ISNULL(C.OrderQty, 0) > ISNULL(Frozen.FrozenQty, 0);

    /* 每种 ChildType 独立复制一份组装供应（底座与包装不互相抢同一份组装数） */
    IF OBJECT_ID('tempdb..#Supply') IS NOT NULL DROP TABLE #Supply;
    SELECT
        A.AsmProcessPlanID,
        A.AsmOrderNo,
        A.AsmPlanQty,
        A.AsmLineID,
        A.AsmViewSort,
        A.AsmIsOut,
        A.AsmPCStartDate,
        A.AsmStartDate,
        A.AsmArea,
        A.AsmRemark3,        A.AsmParentID,
        A.SourceOrderNoMerge,
        A.AsmHasQty1,
        A.AsmHasQty,
        A.AsmOrderQty,
        A.AsmOrderDate,
        CT.ChildType,
        ROW_NUMBER() OVER (
            PARTITION BY A.SourceOrderNoMerge, CT.ChildType
            ORDER BY CASE
                         /* 包装已有报工优先匹配有报工的组装，避免已包装量挂到未报工组装 */
                         WHEN CT.ChildType = N'包装' AND ISNULL(A.AsmHasQty, 0) > 0 THEN 0
                         ELSE 1
                     END,
                     CASE
                         WHEN ISNULL(A.In9016, 0) = 1 THEN 0
                         WHEN ISNULL(A.AsmHasQty, 0) > 0 THEN 1
                         ELSE 2
                     END,
                     ISNULL(A.AsmHasQty, 0) DESC,
                     ISNULL(A.AsmHasQty1, 0) DESC,
                     CASE WHEN ISNULL(A.AsmPlanQty, 0) = ISNULL(A.AsmOrderQty, 0) THEN 0 ELSE 1 END,
                     ISNULL(A.AsmOrderDate, '19000101') ASC,
                     A.AsmProcessPlanID
        ) AS SupplyRn,
        CAST(ISNULL(A.AsmPlanQty, 0) AS DECIMAL(18, 4)) AS RemainQty
    INTO #Supply
    FROM #Asm A
    INNER JOIN (SELECT DISTINCT ChildType FROM #Demand) CT
            ON 1 = 1
    WHERE ISNULL(A.AsmPlanQty, 0) > 0;

    /* 瀑布 WHILE 每轮 TOP 1 配对：给供需临时表建索引（按 OrderID / 组装+工艺更新 RemainQty） */
    CREATE CLUSTERED INDEX IX_Demand_Order ON #Demand (OrderID);
    CREATE NONCLUSTERED INDEX IX_Demand_Wf ON #Demand (ChildType, SourceOrderNoMerge, DemandRn)
        INCLUDE (RemainQty, OrderQty, OrderNo);
    CREATE CLUSTERED INDEX IX_Supply_Asm ON #Supply (AsmProcessPlanID, ChildType);
    CREATE NONCLUSTERED INDEX IX_Supply_Wf ON #Supply (ChildType, SourceOrderNoMerge, SupplyRn)
        INCLUDE (RemainQty, AsmPlanQty, AsmOrderNo, AsmIsOut, AsmStartDate, AsmPCStartDate,
                 AsmArea, AsmRemark3, AsmParentID, AsmLineID, AsmViewSort);

    /* 单 FO 包装：已有报工的包装计划优先挂到同 FO 且组装报工量能覆盖包装报工量的锚点。
       仅修正关联字段，不改报工明细；后续瀑布仍按包装需求与组装供应总量分配。 */
    UPDATE PP
    SET PP.ProcessPlanIDPre = Candidate.AsmProcessPlanID,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    CROSS APPLY (
        SELECT TOP 1 S.AsmProcessPlanID
        FROM #Supply S
        WHERE S.ChildType = N'包装'
          AND S.SourceOrderNoMerge = O.SourceOrderNoMerge
          AND S.AsmPlanQty >= ISNULL(PP.HasQty, 0)
          AND S.AsmHasQty >= ISNULL(PP.HasQty, 0)
        ORDER BY CASE WHEN S.AsmProcessPlanID = PP.ProcessPlanIDPre THEN 0 ELSE 1 END,
                 ABS(S.AsmHasQty - ISNULL(PP.HasQty, 0)),
                 S.SupplyRn,
                 S.AsmProcessPlanID
    ) Candidate
    WHERE O.DataSource = N'APS工单'
      AND PG.ProcessGroupName LIKE N'%包装%'
      AND PG.ProcessGroupName <> N'直播麦包装'
      AND O.SourceOrderNoMerge NOT LIKE N'%+%'
      AND PP.ProductionStatus <> 26
      AND ISNULL(PP.HasQty, 0) > 0
      AND EXISTS (
            SELECT 1 FROM #Demand D
            WHERE D.OrderID = O.OrderID
              AND D.ChildType = N'包装'
          )
      AND ISNULL(PP.ProcessPlanIDPre, 0) <> Candidate.AsmProcessPlanID;

    /* 包装供应预占（多对多）：
       1) 本轮不进 #Demand、且已有报工的包装（含 Status=26 已报完）
       2) 若当前 Pre 组装供应盖不住报工(RemainQty/AsmPlanQty < HasQty)，整行改挂同 FO 能盖住的组装（不拆行）
       3) 按改挂后的 Pre 扣该组装 RemainQty（禁止按 FO 整池误扣多条组装）
       变更：2026-11-21 廖尚华-AI生成；原 2026-11-14 按 FO 扣已废止 */
    IF OBJECT_ID('tempdb..#PackDone') IS NOT NULL DROP TABLE #PackDone;
    SELECT PP.ProcessPlanID,
           O.SourceOrderNoMerge,
           CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)) AS OccQty,
           PP.ProcessPlanIDPre AS CurPre,
           CAST(NULL AS BIGINT) AS NewPre
    INTO   #PackDone
    FROM   dbo.APS_ProcessPlan PP WITH (NOLOCK)
           INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                   ON O.OrderID = PP.OrderID
           INNER JOIN dbo.APS_ProcessGroup G WITH (NOLOCK)
                   ON G.ProcessGroupID = O.ProcessGroupID
    WHERE  O.DataSource = N'APS工单'
           AND O.SourceOrderNoMerge <> ''
           AND G.ProcessGroupName LIKE N'%包装%'
           AND G.ProcessGroupName <> N'直播麦包装'
           AND ISNULL(PP.HasQty, 0) > 0
           AND (
                   PP.ProductionStatus = 26
                OR (
                       PP.ProductionStatus = 21
                       AND NOT EXISTS (
                               SELECT 1
                               FROM   #Demand D
                               WHERE  D.OrderID = O.OrderID
                                      AND D.ChildType = N'包装'
                           )
                   )
               );

    DECLARE @PackDoneID BIGINT;
    DECLARE @PackDoneFO NVARCHAR(100);
    DECLARE @PackDoneQty DECIMAL(18, 4);
    DECLARE @PackDoneCurPre BIGINT;
    DECLARE @PackDoneNewPre BIGINT;

    WHILE EXISTS (SELECT 1 FROM #PackDone WHERE NewPre IS NULL)
    BEGIN
        SELECT TOP 1
               @PackDoneID = ProcessPlanID,
               @PackDoneFO = SourceOrderNoMerge,
               @PackDoneQty = OccQty,
               @PackDoneCurPre = CurPre
        FROM   #PackDone
        WHERE  NewPre IS NULL
        ORDER  BY OccQty DESC, ProcessPlanID;

        SET @PackDoneNewPre = NULL;

        /* 当前 Pre 仍盖得住则保留 */
        IF @PackDoneCurPre IS NOT NULL
           AND EXISTS (
                   SELECT 1
                   FROM   #Supply S
                   WHERE  S.ChildType = N'包装'
                          AND S.SourceOrderNoMerge = @PackDoneFO
                          AND S.AsmProcessPlanID = @PackDoneCurPre
                          AND S.RemainQty >= @PackDoneQty
                          AND S.AsmPlanQty >= @PackDoneQty
               )
        BEGIN
            SET @PackDoneNewPre = @PackDoneCurPre;
        END
        ELSE
        BEGIN
            /* 改挂：同 FO 供应剩余与计划数都盖得住报工；优先数量更接近、再 SupplyRn */
            SELECT TOP 1 @PackDoneNewPre = S.AsmProcessPlanID
            FROM   #Supply S
            WHERE  S.ChildType = N'包装'
                   AND S.SourceOrderNoMerge = @PackDoneFO
                   AND S.RemainQty >= @PackDoneQty
                   AND S.AsmPlanQty >= @PackDoneQty
            ORDER  BY ABS(S.AsmPlanQty - @PackDoneQty), S.SupplyRn, S.AsmProcessPlanID;
        END

        /* 仍无盖住的：尽量挂剩余最大的组装（不拆行，后续按实际 Remain 扣到 0） */
        IF @PackDoneNewPre IS NULL
        BEGIN
            SELECT TOP 1 @PackDoneNewPre = S.AsmProcessPlanID
            FROM   #Supply S
            WHERE  S.ChildType = N'包装'
                   AND S.SourceOrderNoMerge = @PackDoneFO
                   AND S.RemainQty > 0
            ORDER  BY S.RemainQty DESC, S.SupplyRn, S.AsmProcessPlanID;
        END

        IF @PackDoneNewPre IS NULL
            SET @PackDoneNewPre = ISNULL(@PackDoneCurPre, 0);

        UPDATE #PackDone
        SET    NewPre = @PackDoneNewPre
        WHERE  ProcessPlanID = @PackDoneID;

        IF @PackDoneNewPre > 0
           AND (@PackDoneCurPre IS NULL OR @PackDoneCurPre <> @PackDoneNewPre)
        BEGIN
            UPDATE dbo.APS_ProcessPlan
            SET    ProcessPlanIDPre = @PackDoneNewPre,
                   ModifiedBy = @Account,
                   ModifiedByName = @AccountName,
                   ModifyedOn = @Now
            WHERE  ProcessPlanID = @PackDoneID
                   AND ISNULL(ProcessPlanIDPre, 0) <> @PackDoneNewPre;
        END

        IF @PackDoneNewPre > 0
        BEGIN
            UPDATE #Supply
            SET    RemainQty = CASE
                                   WHEN RemainQty > @PackDoneQty THEN RemainQty - @PackDoneQty
                                   ELSE 0
                               END
            WHERE  ChildType = N'包装'
                   AND AsmProcessPlanID = @PackDoneNewPre;
        END
    END

    /* 锁定/手工：保留原挂接，先扣减供与需 */
    INSERT INTO #Pair
    (
        OrderID, SourceOrderNoMerge, MaterialID, ProcessGroupID, ProcessGroupName, OrderQty, ChildType,
        ProcessPlanID, ProcessID, LineNum, IsLock, LockPlanQty, HasQty, LineID, LineParentID,
        AsmProcessPlanID, AsmPlanQty, AsmLineID, AsmViewSort, AsmIsOut, AsmPCStartDate, AsmStartDate,
        AsmArea, AsmRemark3, AsmParentID,
        AllocPlanQty, AllocLeadDay, AllocExtend1, AllocPCStartDate
    )
    SELECT
        C.OrderID,
        C.SourceOrderNoMerge,
        C.MaterialID,
        C.ProcessGroupID,
        C.ProcessGroupName,
        C.OrderQty,
        C.ChildType,
        PP.ProcessPlanID,
        PP.ProcessID,
        PP.LineNum,
        ISNULL(PP.IsLock, 0),
        ISNULL(PP.LockPlanQty, 0),
        CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)),
        PP.LineID,
        ISNULL(Org.ParentID, 0),
        A.AsmProcessPlanID,
        A.AsmPlanQty,
        A.AsmLineID,
        A.AsmViewSort,
        A.AsmIsOut,
        A.AsmPCStartDate,
        A.AsmStartDate,
        A.AsmArea,
        A.AsmRemark3,
        A.AsmParentID,
        /* 锁定/手工预占：包装/底座/前加工不得超过挂接组装计划数
           变更：2026-11-22 廖尚华-AI生成 */
        CAST(CASE
                 WHEN C.ChildType IN (N'包装', N'底座', N'前加工')
                      AND ISNULL(PP.PlanQty, 0) > ISNULL(A.AsmPlanQty, 0)
                 THEN ISNULL(A.AsmPlanQty, 0)
                 WHEN ISNULL(PP.PlanQty, 0) > 0 THEN PP.PlanQty
                 ELSE 0
             END AS DECIMAL(18, 4)),
        CAST(CASE
                 WHEN ISNULL(PP.IsLock, 0) = 1
                   OR PP.Extend1 = N'手工计划'
                 THEN CASE
                          WHEN PP.LeadDay IS NOT NULL THEN PP.LeadDay
                          WHEN C.ChildType = N'包装' AND C.IsAfterSale = 1 THEN 7
                          WHEN C.ChildType = N'包装' AND A.AsmIsOut = 1 THEN 5
                          WHEN C.ChildType = N'包装' THEN 4
                          WHEN C.ChildType IN (N'底座', N'前加工') THEN -3
                          ELSE NULL
                      END
                 WHEN C.ChildType = N'包装' AND C.IsAfterSale = 1 THEN 7
                 WHEN C.ChildType = N'包装' AND A.AsmIsOut = 1 THEN 5
                 WHEN C.ChildType = N'包装' THEN 4
                 WHEN C.ChildType IN (N'底座', N'前加工') THEN -3
                 ELSE NULL
             END AS INT),
        CAST(CASE
                 WHEN PP.Extend1 = N'手工计划'
                      AND EXISTS (
                             SELECT 1
                             FROM dbo.APS_Process PrMan WITH (NOLOCK)
                             WHERE PrMan.ProcessID = PP.ProcessID
                               AND PrMan.Remark2 = N'手动'
                          )
                 THEN PP.Extend1
                 WHEN C.ChildType = N'包装' THEN N'后工序计划'
                 WHEN A.AsmIsOut = 1 THEN N'联动计划'
                 ELSE N'前工序计划'
             END AS NVARCHAR(30)),
        CAST(DATEADD(DAY,
                 CASE
                     WHEN ISNULL(PP.IsLock, 0) = 1
                       OR PP.Extend1 = N'手工计划'
                     THEN CASE
                              WHEN PP.LeadDay IS NOT NULL THEN PP.LeadDay
                              WHEN C.ChildType = N'包装' AND C.IsAfterSale = 1 THEN 7
                              WHEN C.ChildType = N'包装' AND A.AsmIsOut = 1 THEN 5
                              WHEN C.ChildType = N'包装' THEN 4
                              WHEN C.ChildType IN (N'底座', N'前加工') THEN -3
                              ELSE 0
                          END
                     WHEN C.ChildType = N'包装' AND C.IsAfterSale = 1 THEN 7
                     WHEN C.ChildType = N'包装' AND A.AsmIsOut = 1 THEN 5
                     WHEN C.ChildType = N'包装' THEN 4
                     WHEN C.ChildType IN (N'底座', N'前加工') THEN -3
                     ELSE 0
                 END,
                 COALESCE(A.AsmStartDate, A.AsmPCStartDate, @Today)
             ) AS DATE)
    FROM #Child C
    INNER JOIN dbo.APS_ProcessPlan PP WITH (NOLOCK)
            ON PP.OrderID = C.OrderID
           AND PP.ProductionStatus <> 26
           AND PP.ProcessPlanIDPre IS NOT NULL
           AND (
                ISNULL(PP.IsLock, 0) = 1
             OR ISNULL(PP.Extend1, N'') = N'手工计划'
             OR (
                  ISNULL(PP.LockPlanQty, 0) = 1
              AND ISNULL(PP.PlanQty, 0) > 0
                )
               )
    INNER JOIN #Asm A
            ON A.AsmProcessPlanID = PP.ProcessPlanIDPre
           AND (
                A.SourceOrderNoMerge = C.SourceOrderNoMerge
             OR (
                  C.ChildType = N'包装'
                  AND C.SourceOrderNoMerge LIKE N'%+%'
                  AND EXISTS (
                        SELECT 1
                        FROM #PackPlusFO M
                        WHERE M.OrderID = C.OrderID
                          AND (
                                M.FO = A.SourceOrderNoMerge
                             OR M.FO = A.AsmSourceOrderNo
                              )
                      )
                )
               )
    LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
           ON Org.OrganizeID = PP.LineID
    WHERE EXISTS (SELECT 1 FROM #Demand D WHERE D.OrderID = C.OrderID);

    UPDATE D
    SET D.RemainQty = CASE
                          WHEN D.RemainQty > X.UsedQty THEN D.RemainQty - X.UsedQty
                          ELSE 0
                      END
    FROM #Demand D
    INNER JOIN (
        SELECT OrderID, CAST(SUM(ISNULL(AllocPlanQty, 0)) AS DECIMAL(18, 4)) AS UsedQty
        FROM #Pair
        GROUP BY OrderID
    ) X ON X.OrderID = D.OrderID;

    UPDATE S
    SET S.RemainQty = CASE
                          WHEN S.RemainQty > X.UsedQty THEN S.RemainQty - X.UsedQty
                          ELSE 0
                      END
    FROM #Supply S
    INNER JOIN (
        SELECT ChildType, AsmProcessPlanID,
               CAST(SUM(ISNULL(AllocPlanQty, 0)) AS DECIMAL(18, 4)) AS UsedQty
        FROM #Pair
        GROUP BY ChildType, AsmProcessPlanID
    ) X ON X.ChildType = S.ChildType
       AND X.AsmProcessPlanID = S.AsmProcessPlanID;

    /* 分配解析：记录需求/供应快照（锁定扣减后） */
    IF OBJECT_ID(N'dbo.APS_计划排产分配过程', N'U') IS NOT NULL
    BEGIN
        INSERT INTO dbo.APS_计划排产分配过程
        (
            RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
            OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
            DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
        )
        SELECT
            @RunBatchID, @Now, @Account, ROW_NUMBER() OVER (ORDER BY D.DemandRn, D.OrderID),
            N'Demand', D.ChildType, D.SourceOrderNoMerge,
            D.OrderID, O.OrderNo, O.LineNum, NULL, NULL,
            D.DemandRn, NULL, NULL, D.RemainQty, NULL, D.OrderQty, NULL, NULL,
            N'需求快照(工单量；瀑布按组装计划数)'
        FROM #Demand D
        LEFT JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = D.OrderID;

        SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0);

        INSERT INTO dbo.APS_计划排产分配过程
        (
            RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
            OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
            DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
        )
        SELECT
            @RunBatchID, @Now, @Account, @StepNo + ROW_NUMBER() OVER (ORDER BY S.ChildType, S.SupplyRn, S.AsmProcessPlanID),
            N'Supply', S.ChildType, S.SourceOrderNoMerge,
            A.AsmOrderID, O.OrderNo, O.LineNum, NULL, S.AsmProcessPlanID,
            NULL, S.SupplyRn, NULL, NULL, S.RemainQty, NULL, S.AsmPlanQty, NULL,
            N'供应快照(已扣锁定)'
        FROM #Supply S
        LEFT JOIN #Asm A ON A.AsmProcessPlanID = S.AsmProcessPlanID
        LEFT JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = A.AsmOrderID;

        SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0);

        INSERT INTO dbo.APS_计划排产分配过程
        (
            RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
            OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
            DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
        )
        SELECT
            @RunBatchID, @Now, @Account, @StepNo + ROW_NUMBER() OVER (ORDER BY P.OrderID, P.ProcessPlanID),
            N'Lock', P.ChildType, P.SourceOrderNoMerge,
            P.OrderID, O.OrderNo, O.LineNum, P.ProcessPlanID, P.AsmProcessPlanID,
            NULL, NULL, P.AllocPlanQty, NULL, NULL, P.OrderQty, P.AsmPlanQty, P.AllocPlanQty,
            N'锁定/手工/锁计划数先占'
        FROM #Pair P
        LEFT JOIN dbo.APS_Order O WITH (NOLOCK) ON O.OrderID = P.OrderID
        WHERE P.ProcessPlanID IS NOT NULL
          AND (
                ISNULL(P.IsLock, 0) = 1
             OR ISNULL(P.LockPlanQty, 0) = 1
             OR ISNULL(P.AllocExtend1, N'') = N'手工计划'
              );

        SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0);
    END

    /* 瀑布：每次取「当前 FO+类型」下仍有剩余的子单 × 仍有剩余的组装
       包装/底座/前加工：优先 需求剩余=供应剩余(数量相同) → 工单量=组装计划数 → 同委外单号 → DemandRn/SupplyRn
       变更：2026-11-22 廖尚华-AI生成 数量相同按 RemainQty 对齐，不再要求必须首轮满额才优先
       DemandRn（底座/前加工/包装同一套）：有报工→CompletionDate空优先→数量相等→非行1→行号→MinProcessPlanID→下单日→OrderID */
    DECLARE @WfOrderID BIGINT;
    DECLARE @WfChildType NVARCHAR(20);
    DECLARE @WfFO NVARCHAR(100);
    DECLARE @WfAsmID BIGINT;
    DECLARE @WfTake DECIMAL(18, 4);
    DECLARE @WfDemandRn INT;
    DECLARE @WfSupplyRn INT;
    DECLARE @WfRemainDemand DECIMAL(18, 4);
    DECLARE @WfRemainSupply DECIMAL(18, 4);
    DECLARE @WfOrderQty DECIMAL(18, 4);
    DECLARE @WfAsmPlanQty DECIMAL(18, 4);
    DECLARE @WfGuard INT = 0;

    WHILE @WfGuard < 100000
    BEGIN
        SET @WfGuard += 1;
        SET @WfOrderID = NULL;
        SET @WfTake = NULL;

        SELECT TOP 1
            @WfOrderID = D.OrderID,
            @WfChildType = D.ChildType,
            @WfFO = D.SourceOrderNoMerge,
            @WfAsmID = S.AsmProcessPlanID,
            @WfTake = CASE
                          /* 售后：包装/底座/前加工均按工单量分完，不按组装供应封顶 */
                          WHEN D.ChildType IN (N'包装', N'底座', N'前加工') AND D.IsAfterSale = 1 THEN D.RemainQty
                          WHEN D.RemainQty <= S.RemainQty THEN D.RemainQty
                          ELSE S.RemainQty
                      END,
            @WfDemandRn = D.DemandRn,
            @WfSupplyRn = S.SupplyRn,
            @WfOrderQty = D.OrderQty,
            @WfAsmPlanQty = S.AsmPlanQty
        FROM #Demand D
        INNER JOIN #Supply S
                ON S.ChildType = D.ChildType
               AND S.RemainQty > 0
               AND (
                    S.SourceOrderNoMerge = D.SourceOrderNoMerge
                 OR (
                      D.ChildType = N'包装'
                      AND D.SourceOrderNoMerge LIKE N'%+%'
                      AND EXISTS (
                            SELECT 1
                            FROM #PackPlusFO M
                            INNER JOIN #Asm A
                                    ON A.AsmProcessPlanID = S.AsmProcessPlanID
                            WHERE M.OrderID = D.OrderID
                              AND (
                                    M.FO = A.SourceOrderNoMerge
                                 OR M.FO = A.AsmSourceOrderNo
                                  )
                          )
                      /* 合并包装：允许同一 FO 下不同组装计划分别供货；
                         每条组装计划的剩余量由 #Supply.RemainQty 独立扣减，包装需求由 #Demand.RemainQty 封顶。
                         仍通过上方 #PackPlusFO 限定为该包装单列出的 FO，避免跨 FO 配对。 */
                    )
                   )
        WHERE D.RemainQty > 0
        ORDER BY D.SourceOrderNoMerge,
                 D.ChildType,
                 /*APS20261130：同FO同工艺，锁计划数需求优先吃供应*/
                 CASE WHEN EXISTS (
                         SELECT 1 FROM dbo.APS_ProcessPlan PPL WITH (NOLOCK)
                         WHERE PPL.OrderID = D.OrderID AND PPL.LockPlanQty = 1
                      ) THEN 0 ELSE 1 END,
                 /* 1) 当前剩余数量相同优先（包装/底座/前加工） */
                 CASE
                     WHEN D.ChildType IN (N'包装', N'底座', N'前加工')
                          AND ISNULL(D.RemainQty, 0) > 0
                          AND ISNULL(D.RemainQty, 0) = ISNULL(S.RemainQty, 0)
                     THEN 0
                     /* 2) 工单量=组装计划数 */
                     WHEN D.ChildType IN (N'包装', N'底座', N'前加工')
                          AND ISNULL(D.OrderQty, 0) = ISNULL(S.AsmPlanQty, 0)
                     THEN 1
                     ELSE 2
                 END,
                 CASE
                     WHEN D.ChildType IN (N'底座', N'前加工')
                          AND D.OrderNo <> ''
                          AND S.AsmOrderNo <> ''
                          AND D.OrderNo = S.AsmOrderNo
                     THEN 0
                     ELSE 1
                 END,
                 D.DemandRn,
                 S.SupplyRn;

        IF @WfOrderID IS NULL OR ISNULL(@WfTake, 0) <= 0
            BREAK;

        INSERT INTO #Pair
        (
            OrderID, SourceOrderNoMerge, MaterialID, ProcessGroupID, ProcessGroupName, OrderQty, ChildType,
            ProcessPlanID, ProcessID, LineNum, IsLock, LockPlanQty, HasQty, LineID, LineParentID,
            AsmProcessPlanID, AsmPlanQty, AsmLineID, AsmViewSort, AsmIsOut, AsmPCStartDate, AsmStartDate,
            AsmArea, AsmRemark3, AsmParentID,
            AllocPlanQty, AllocLeadDay, AllocExtend1, AllocPCStartDate
        )
        SELECT
            D.OrderID,
            D.SourceOrderNoMerge,
            D.MaterialID,
            D.ProcessGroupID,
            D.ProcessGroupName,
            D.OrderQty,
            D.ChildType,
            NULL,
            D.ProcessID,
            NULL,
            0,
            0,
            CAST(0 AS DECIMAL(18, 4)),
            NULL,
            0,
            S.AsmProcessPlanID,
            S.AsmPlanQty,
            S.AsmLineID,
            S.AsmViewSort,
            S.AsmIsOut,
            S.AsmPCStartDate,
            S.AsmStartDate,
            S.AsmArea,
            S.AsmRemark3,
            S.AsmParentID,
            @WfTake,
            CAST(CASE
                     WHEN D.ChildType = N'包装' AND D.IsAfterSale = 1 THEN 7
                     WHEN D.ChildType = N'包装' AND S.AsmIsOut = 1 THEN 5
                     WHEN D.ChildType = N'包装' THEN 4
                     WHEN D.ChildType IN (N'底座', N'前加工') THEN -3
                     ELSE NULL
                 END AS INT),
            CAST(CASE
                     WHEN D.ChildType = N'包装' THEN N'后工序计划'
                     WHEN S.AsmIsOut = 1 THEN N'联动计划'
                     ELSE N'前工序计划'
                 END AS NVARCHAR(30)),
            CAST(DATEADD(DAY,
                     CASE
                         WHEN D.ChildType = N'包装' AND D.IsAfterSale = 1 THEN 7
                         WHEN D.ChildType = N'包装' AND S.AsmIsOut = 1 THEN 5
                         WHEN D.ChildType = N'包装' THEN 4
                         WHEN D.ChildType IN (N'底座', N'前加工') THEN -3
                         ELSE 0
                     END,
                     COALESCE(S.AsmStartDate, S.AsmPCStartDate, @Today)
                 ) AS DATE)
        FROM #Demand D
        INNER JOIN #Supply S
                ON S.AsmProcessPlanID = @WfAsmID
               AND S.ChildType = @WfChildType
        WHERE D.OrderID = @WfOrderID;

        UPDATE #Demand
        SET RemainQty = RemainQty - @WfTake
        WHERE OrderID = @WfOrderID;

        UPDATE #Supply
        SET RemainQty = CASE
                            WHEN RemainQty > @WfTake THEN RemainQty - @WfTake
                            ELSE 0
                        END
        WHERE AsmProcessPlanID = @WfAsmID
          AND ChildType = @WfChildType;

        SELECT @WfRemainDemand = RemainQty FROM #Demand WHERE OrderID = @WfOrderID;
        SELECT @WfRemainSupply = RemainQty FROM #Supply WHERE AsmProcessPlanID = @WfAsmID AND ChildType = @WfChildType;

        IF OBJECT_ID(N'dbo.APS_计划排产分配过程', N'U') IS NOT NULL
        BEGIN
            SET @StepNo += 1;
            INSERT INTO dbo.APS_计划排产分配过程
            (
                RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
                OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
                DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
            )
            SELECT
                @RunBatchID, @Now, @Account, @StepNo, N'Waterfall', @WfChildType, @WfFO,
                @WfOrderID, O.OrderNo, O.LineNum, NULL, @WfAsmID,
                @WfDemandRn, @WfSupplyRn, @WfTake, @WfRemainDemand, @WfRemainSupply,
                @WfOrderQty, @WfAsmPlanQty, @WfTake,
                N'瀑布扣减'
            FROM dbo.APS_Order O WITH (NOLOCK)
            WHERE O.OrderID = @WfOrderID;
        END
    END;

    /* 包装 Merge 含+：不再把多组装瀑布行 SUM 成一行
       否则会出现「Pre=2线A拉 但 PlanQty=5170+余量」虚高；改为每组装各留 AllocPlanQty/Pre
       （同工单可多工序计划行：一边挂18541=5170，一边挂16050=余量）
       变更：2026-11-14 廖尚华-AI生成（撤销 2026-10-06 PackPlusKeep 合并） */

    /* 瀑布行绑定工序计划：
       1) 同单已挂同一组装 Pre 的行优先（组装数变更时更新原行 PlanQty）
          ——有量/有报工优先；仅当同单没有其它有量行时，才绑零量挂接行
            （避免 FO 双行：数量在行1、挂接在行2 零量时抢线；单行开工 PlanQty=0 仍可分）
       2) 其余绑到 Pre 空行；仍不够则 ProcessPlanID 空走 INSERT
       底座/前加工/包装工单状态结案/完工/结算：不绑工序计划行
       IsLock/手工计划仍参与绑行与计算；回写时 IsLock 不改线、不改已有序号 */
    UPDATE P
    SET
        P.ProcessPlanID = PP.ProcessPlanID,
        P.ProcessID = ISNULL(PP.ProcessID, P.ProcessID),
        P.LineNum = PP.LineNum,
        P.IsLock = ISNULL(PP.IsLock, 0),
        P.LockPlanQty = ISNULL(PP.LockPlanQty, 0),
        P.HasQty = CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)),
        P.LineID = PP.LineID,
        P.LineParentID = ISNULL(Org.ParentID, 0),
        P.AllocExtend1 = CASE
                             WHEN PP.Extend1 = N'手工计划'
                                  AND EXISTS (
                                         SELECT 1
                                         FROM dbo.APS_Process PrMan WITH (NOLOCK)
                                         WHERE PrMan.ProcessID = PP.ProcessID
                                           AND PrMan.Remark2 = N'手动'
                                      )
                             THEN PP.Extend1
                             ELSE P.AllocExtend1
                         END,
        P.AllocPCStartDate = CAST(DATEADD(DAY,
                                     CASE WHEN P.AllocLeadDay IS NOT NULL THEN P.AllocLeadDay ELSE 0 END,
                                     COALESCE(P.AsmStartDate, P.AsmPCStartDate, @Today)
                                 ) AS DATE)
    FROM #Pair P
    INNER JOIN dbo.APS_ProcessPlan PP WITH (NOLOCK)
            ON PP.OrderID = P.OrderID
           AND PP.ProcessPlanIDPre = P.AsmProcessPlanID
           AND PP.ProductionStatus <> 26
           AND (
                 ISNULL(PP.PlanQty, 0) > 0
              OR ISNULL(PP.HasQty, 0) > 0
              OR NOT EXISTS (
                     SELECT 1
                     FROM dbo.APS_ProcessPlan PP2 WITH (NOLOCK)
                     WHERE PP2.OrderID = PP.OrderID
                       AND PP2.ProcessPlanID <> PP.ProcessPlanID
                       AND PP2.ProductionStatus <> 26
                       AND (
                             ISNULL(PP2.PlanQty, 0) > 0
                          OR ISNULL(PP2.HasQty, 0) > 0
                           )
                 )
               )
    INNER JOIN dbo.APS_Order OrdBind WITH (NOLOCK)
            ON OrdBind.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PGBind WITH (NOLOCK)
            ON PGBind.ProcessGroupID = OrdBind.ProcessGroupID
    LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
           ON Org.OrganizeID = PP.LineID
    WHERE P.ProcessPlanID IS NULL
      AND NOT EXISTS (
              SELECT 1 FROM #Pair X
              WHERE X.ProcessPlanID = PP.ProcessPlanID
          )
       /* 包装同一组装锚点有多行时，先把有报工的计划行绑定到该锚点，避免零报工行抢占 */
       AND NOT (
                P.ChildType = N'包装'
            AND ISNULL(PP.HasQty, 0) = 0
            AND EXISTS (
                    SELECT 1
                    FROM dbo.APS_ProcessPlan PP2 WITH (NOLOCK)
                    WHERE PP2.OrderID = PP.OrderID
                      AND PP2.ProcessPlanIDPre = PP.ProcessPlanIDPre
                      AND PP2.ProcessPlanID <> PP.ProcessPlanID
                      AND PP2.ProductionStatus <> 26
                      AND ISNULL(PP2.HasQty, 0) > 0
                )
            )
      AND ISNULL(OrdBind.CompletionStatus, 0) = 0;

    ;WITH Wf AS
    (
        SELECT
            P.PairRowID,
            P.OrderID,
            ROW_NUMBER() OVER (
                PARTITION BY P.OrderID
                ORDER BY P.PairRowID
            ) AS AssignRn
        FROM #Pair P
        WHERE P.ProcessPlanID IS NULL
    ),
    FreePP AS
    (
        SELECT
            PP.OrderID,
            PP.ProcessPlanID,
            PP.ProcessID,
            PP.LineNum,
            ISNULL(PP.IsLock, 0) AS IsLock,
            ISNULL(PP.LockPlanQty, 0) AS LockPlanQty,
            CAST(ISNULL(PP.HasQty, 0) AS DECIMAL(18, 4)) AS HasQty,
            PP.LineID,
            ISNULL(Org.ParentID, 0) AS LineParentID,
            PP.LeadDay,
            PP.Extend1,
            PP.PCStartDate,
            ROW_NUMBER() OVER (
                PARTITION BY PP.OrderID
                ORDER BY
                    /*APS20261130：锁计划数行优先绑*/
                    CASE WHEN ISNULL(PP.LockPlanQty, 0) = 1 THEN 0 ELSE 1 END,
                    /* 底座/前加工：按 ProcessPlanID 排序收口多余行 */
                    CASE
                        WHEN PGFree.ProcessGroupName IN (N'底座', N'前加工')
                        THEN PP.ProcessPlanID
                        ELSE CAST(0 AS BIGINT)
                    END,
                    /* 包装等：仍有量/报工优先，避免零量行抢绑 */
                    CASE
                        WHEN PGFree.ProcessGroupName IN (N'底座', N'前加工') THEN 0
                        WHEN ISNULL(PP.PlanQty, 0) > 0 OR ISNULL(PP.HasQty, 0) > 0 THEN 0
                        ELSE 1
                    END,
                    ISNULL(PP.LineNum, 999999),
                    PP.ProcessPlanID
            ) AS FreeRn
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN dbo.APS_Order Ord WITH (NOLOCK)
                ON Ord.OrderID = PP.OrderID
               AND Ord.ProductionStatus <> 25
        INNER JOIN dbo.APS_ProcessGroup PGFree WITH (NOLOCK)
                ON PGFree.ProcessGroupID = Ord.ProcessGroupID
        LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
               ON Org.OrganizeID = PP.LineID
        WHERE (
                PP.ProductionStatus <> 26
             OR (PP.ProcessPlanIDPre IS NULL AND ISNULL(PP.HasQty, 0) = 0) /* 开工工单上空闲关闭行可复活 */
              )
          /* Pre 空行；或有量/有报工行可重绑（纠正交叉挂到错误组装）；IsLock/手工计划仍计算 */
          AND (
                PP.ProcessPlanIDPre IS NULL
             OR ISNULL(PP.PlanQty, 0) > 0
             OR ISNULL(PP.HasQty, 0) > 0
              )
          AND NOT EXISTS (SELECT 1 FROM #Pair X WHERE X.ProcessPlanID = PP.ProcessPlanID)
          AND EXISTS (SELECT 1 FROM Wf W WHERE W.OrderID = PP.OrderID)
          /* 底座/前加工/包装：结案/完工/结算不绑空闲行 */
          AND (
                ISNULL(Ord.CompletionStatus, 0) = 0
              )
    )
    UPDATE P
    SET
        P.ProcessPlanID = F.ProcessPlanID,
        P.ProcessID = ISNULL(F.ProcessID, P.ProcessID),
        P.LineNum = F.LineNum,
        P.IsLock = F.IsLock,
        P.LockPlanQty = F.LockPlanQty,
        P.HasQty = F.HasQty,
        P.LineID = F.LineID,
        P.LineParentID = F.LineParentID,
        P.AllocExtend1 = CASE
                             WHEN F.Extend1 = N'手工计划'
                                  AND EXISTS (
                                         SELECT 1
                                         FROM dbo.APS_Process PrMan WITH (NOLOCK)
                                         WHERE PrMan.ProcessID = F.ProcessID
                                           AND PrMan.Remark2 = N'手动'
                                      )
                             THEN F.Extend1
                             ELSE P.AllocExtend1
                         END,
        P.AllocPCStartDate = CAST(DATEADD(DAY,
                                     CASE WHEN P.AllocLeadDay IS NOT NULL THEN P.AllocLeadDay ELSE 0 END,
                                     COALESCE(P.AsmStartDate, P.AsmPCStartDate, @Today)
                                 ) AS DATE)
    FROM #Pair P
    INNER JOIN Wf W
            ON W.PairRowID = P.PairRowID
    INNER JOIN FreePP F
            ON F.OrderID = W.OrderID
           AND F.FreeRn = W.AssignRn;

    CREATE CLUSTERED INDEX IX_Pair_Order ON #Pair (OrderID, ProcessPlanID);

    /* 计划数：先按 HasQty 托底，再硬封顶工单 Qty；包装/底座/前加工再封顶组装计划数（售后除外）
       变更：2026-11-22 廖尚华-AI生成 */
    UPDATE P
    SET P.AllocPlanQty = CASE
                             WHEN (
                                      CASE
                                          WHEN ISNULL(P.OrderQty, 0) > 0
                                          THEN CASE
                                                   WHEN (
                                                            CASE
                                                                WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                                THEN ISNULL(P.HasQty, 0)
                                                                ELSE ISNULL(P.AllocPlanQty, 0)
                                                            END
                                                        ) > ISNULL(P.OrderQty, 0)
                                                   THEN ISNULL(P.OrderQty, 0)
                                                   ELSE CASE
                                                            WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                            THEN ISNULL(P.HasQty, 0)
                                                            ELSE ISNULL(P.AllocPlanQty, 0)
                                                        END
                                               END
                                          ELSE CASE
                                                   WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                   THEN ISNULL(P.HasQty, 0)
                                                   ELSE ISNULL(P.AllocPlanQty, 0)
                                               END
                                      END
                                  ) > ISNULL(P.AsmPlanQty, 0)
                                  AND P.ChildType IN (N'包装', N'底座', N'前加工')
                                  AND ISNULL(P.AsmPlanQty, 0) > 0
                                  /*APS20261201：售后不按组装计划数封顶，按工单量排完*/
                                  AND NOT EXISTS (
                                        SELECT 1 FROM #Demand Dx
                                        WHERE Dx.OrderID = P.OrderID
                                          AND Dx.IsAfterSale = 1
                                      )
                             THEN CASE
                                      WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AsmPlanQty, 0)
                                      THEN ISNULL(P.HasQty, 0)
                                      ELSE ISNULL(P.AsmPlanQty, 0)
                                  END
                             ELSE CASE
                                      WHEN ISNULL(P.OrderQty, 0) > 0
                                      THEN CASE
                                               WHEN (
                                                        CASE
                                                            WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                            THEN ISNULL(P.HasQty, 0)
                                                            ELSE ISNULL(P.AllocPlanQty, 0)
                                                        END
                                                    ) > ISNULL(P.OrderQty, 0)
                                               THEN ISNULL(P.OrderQty, 0)
                                               ELSE CASE
                                                        WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                        THEN ISNULL(P.HasQty, 0)
                                                        ELSE ISNULL(P.AllocPlanQty, 0)
                                                    END
                                           END
                                      ELSE CASE
                                               WHEN ISNULL(P.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                               THEN ISNULL(P.HasQty, 0)
                                               ELSE ISNULL(P.AllocPlanQty, 0)
                                           END
                                  END
                         END
    FROM #Pair P
    WHERE P.ProcessPlanID IS NOT NULL
       OR P.AllocPlanQty IS NOT NULL;

    /* ---------- 3b) 算分配线体（对齐 P_自动分配线）----------
       包装：组装 Remark3
       委外底座：同 Area + ParentID=394 + OrganizeProcessID（A→B）
       委外前加工：组装同线
       厂内底座/前加工：APS_OrganizeProcessID 候选 → 优先拉体 → 可用工时（已分配少优先）；不用历史 */
    IF OBJECT_ID('tempdb..#PairLine') IS NOT NULL DROP TABLE #PairLine;
    SELECT
        P.*,
        ROW_NUMBER() OVER (
            ORDER BY P.OrderID, P.AsmProcessPlanID, ISNULL(P.ProcessPlanID, 0)
        ) AS PairRn,
        CAST(CASE
                 WHEN P.ChildType = N'包装' THEN PackLine.OrganizeID
                 WHEN P.ChildType = N'前加工' AND P.AsmIsOut = 1 THEN ISNULL(P.AsmLineID, OutPre.OrganizeID)
                 WHEN P.ChildType = N'前加工' AND P.AsmIsOut = 0 THEN NULL /* 下方按工时最少分配 */
                 WHEN P.ChildType = N'底座' AND P.AsmIsOut = 1 THEN COALESCE(OutBase.OrganizeID, AreaOther.OrganizeID)
                 WHEN P.ChildType = N'底座' AND P.AsmIsOut = 0 THEN NULL /* 下方按工时最少分配 */
                 ELSE P.AsmLineID
             END AS BIGINT) AS AllocLineID
    INTO #PairLine
    FROM #Pair P
    OUTER APPLY (
        SELECT TOP 1 O.OrganizeID
        FROM dbo.Dev_Organize O WITH (NOLOCK)
        WHERE O.Status = 1
          AND P.ChildType = N'包装'
          AND P.AsmRemark3 <> ''
          AND O.OrganizeName = P.AsmRemark3
        ORDER BY O.OrganizeID
    ) PackLine
    OUTER APPLY (
        /* 委外底座：同区域 + 委外车间 + 组织工序可做（对齐联动计划） */
        SELECT TOP 1 O.OrganizeID
        FROM dbo.Dev_Organize O WITH (NOLOCK)
        INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                ON OP.OrganizeID = O.OrganizeID
               AND OP.ProcessID = P.ProcessID
        WHERE O.Status = 1
          AND P.ChildType = N'底座'
          AND P.AsmIsOut = 1
          AND P.ProcessID <> ''
          AND P.AsmArea <> ''
          AND O.Area = P.AsmArea
          AND ISNULL(O.ParentID, 0) = 394
        ORDER BY CASE WHEN O.OrganizeID = P.AsmLineID THEN 1 ELSE 0 END, O.OrganizeID
    ) OutBase
    OUTER APPLY (
        /* 委外底座兜底：同区域其它非包装线 */
        SELECT TOP 1 O.OrganizeID
        FROM dbo.Dev_Organize O WITH (NOLOCK)
        WHERE O.Status = 1
          AND P.ChildType = N'底座'
          AND P.AsmIsOut = 1
          AND P.AsmArea <> ''
          AND O.Area = P.AsmArea
          AND O.OrganizeID <> P.AsmLineID
          AND O.OrganizeName NOT LIKE N'%包装%'
          AND ISNULL(O.ParentID, 0) = 394
        ORDER BY O.OrganizeID
    ) AreaOther
    OUTER APPLY (
        /* 委外前加工兜底：同区域可做线 */
        SELECT TOP 1 O.OrganizeID
        FROM dbo.Dev_Organize O WITH (NOLOCK)
        INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                ON OP.OrganizeID = O.OrganizeID
               AND OP.ProcessID = P.ProcessID
        WHERE O.Status = 1
          AND P.ChildType = N'前加工'
          AND P.AsmIsOut = 1
          AND P.ProcessID <> ''
          AND P.AsmArea <> ''
          AND O.Area = P.AsmArea
          AND ISNULL(O.ParentID, 0) = 394
        ORDER BY CASE WHEN O.OrganizeID = P.AsmLineID THEN 0 ELSE 1 END, O.OrganizeID
    ) OutPre;

    CREATE CLUSTERED INDEX IX_PairLine_PP ON #PairLine (ProcessPlanID);
    CREATE NONCLUSTERED INDEX IX_PairLine_Rn ON #PairLine (PairRn);
    CREATE NONCLUSTERED INDEX IX_PairLine_Pick ON #PairLine (AllocLineID, AsmIsOut, ChildType, PairRn)
        INCLUDE (ProcessID, MaterialID, OrderID, AsmProcessPlanID);

    /* 厂内底座/前加工：候选线=APS_OrganizeProcessID；排序=优先拉体 → 可用工时（已分配少）
       工时与 V_APS_MOPlanStep4V9 同口径：
         (PlanQty - PCHasQty) / (SignleCapacity × 线上人数)
       不读 APS_ProcessPlan.ExpectTime（表字段为空）；不依赖日计划是否已重算 */
    /* 变更：2026-10-09 廖尚华-AI生成
       #LineHours 相关子查询 SUM 禁止混写外层 O.TotalPeoples 与内层 PP/OP 列
      （否则报：在包含外部引用的被聚合表达式中指定了多个列）
       人数提到 SUM 外：SUM((PlanQty-PCHasQty)/SignleCapacity) / 人数，口径不变
       变更：2026-10-09 显式建 #LineHours（勿 SELECT INTO OrganizeID，会带 IDENTITY，后续 INSERT 报错） */
    IF OBJECT_ID('tempdb..#LineHours') IS NOT NULL DROP TABLE #LineHours;
    CREATE TABLE #LineHours
    (
        OrganizeID INT            NOT NULL PRIMARY KEY,
        Hours      DECIMAL(18, 4) NOT NULL
    );
    INSERT INTO #LineHours (OrganizeID, Hours)
    SELECT
        O.OrganizeID,
        CAST(ISNULL((
                 SELECT SUM(
                            (ISNULL(PP.PlanQty, 0) - ISNULL(PP.PCHasQty, 0))
                            / OP.SignleCapacity
                        )
                 FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
                 INNER JOIN dbo.APS_OrderProcess OP WITH (NOLOCK)
                         ON OP.OrderID = PP.OrderID
                        AND OP.ProcessID = PP.ProcessID
                        AND OP.SignleCapacity > 0
                 WHERE PP.LineID = O.OrganizeID
                   AND ISNULL(PP.PlanQty, 0) > 0
                   AND ISNULL(PP.PlanQty, 0) > ISNULL(PP.PCHasQty, 0)
                   AND PP.ProductionStatus NOT IN (25, 26)
                   AND NOT EXISTS (
                           SELECT 1
                           FROM #PairLine PL0
                           WHERE PL0.ProcessPlanID = PP.ProcessPlanID
                             AND PL0.AsmIsOut = 0
                             AND PL0.ChildType IN (N'底座', N'前加工')
                       )
             ) / CASE
                     WHEN O.TotalPeoples IS NULL OR O.TotalPeoples = 0 THEN 1
                     ELSE O.TotalPeoples
                 END
             , 0) AS DECIMAL(18, 4))
    FROM dbo.Dev_Organize O WITH (NOLOCK)
    WHERE O.Status = 1
      AND (ISNULL(O.ParentID, 0) <> 394 OR O.Area LIKE N'%厂内%')
      AND EXISTS (
              SELECT 1
              FROM dbo.APS_OrganizeProcessID OPX WITH (NOLOCK)
              WHERE OPX.OrganizeID = O.OrganizeID
          );

    INSERT INTO #LineHours (OrganizeID, Hours)
    SELECT DISTINCT
        O.OrganizeID,
        CAST(0 AS DECIMAL(18, 4))
    FROM dbo.Dev_Organize O WITH (NOLOCK)
    INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
            ON OP.OrganizeID = O.OrganizeID
    WHERE O.Status = 1
      AND (ISNULL(O.ParentID, 0) <> 394 OR O.Area LIKE N'%厂内%')
      AND NOT EXISTS (
              SELECT 1 FROM #LineHours H WHERE H.OrganizeID = O.OrganizeID
          );

    DECLARE @PairRn INT;
    DECLARE @PickLineID BIGINT;
    DECLARE @AddHrs DECIMAL(18, 4);
    DECLARE @PickProcessID VARCHAR(30);
    DECLARE @PickMaterialID BIGINT;

    WHILE EXISTS (
              SELECT 1
              FROM #PairLine PL
              WHERE PL.AllocLineID IS NULL
                AND PL.AsmIsOut = 0
                AND PL.ChildType IN (N'底座', N'前加工')
                AND PL.ProcessID <> ''
          )
    BEGIN
        SELECT TOP 1
            @PairRn = PL.PairRn,
            @PickProcessID = PL.ProcessID,
            @PickMaterialID = PL.MaterialID
        FROM #PairLine PL
        WHERE PL.AllocLineID IS NULL
          AND PL.AsmIsOut = 0
          AND PL.ChildType IN (N'底座', N'前加工')
          AND PL.ProcessID <> ''
        ORDER BY PL.OrderID, PL.AsmProcessPlanID, PL.PairRn;

        SET @PickLineID = NULL;
        SELECT TOP 1
            @PickLineID = O.OrganizeID
        FROM dbo.Dev_Organize O WITH (NOLOCK)
        INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                ON OP.OrganizeID = O.OrganizeID
               AND OP.ProcessID = @PickProcessID
        LEFT JOIN dbo.APS_SchedulingSpecial SS WITH (NOLOCK)
               ON SS.MaterialID = @PickMaterialID
              AND SS.ProcessID = @PickProcessID
              AND SS.OrganizeID = O.OrganizeID
        LEFT JOIN #LineHours H
               ON H.OrganizeID = O.OrganizeID
        WHERE O.Status = 1
          AND (ISNULL(O.ParentID, 0) <> 394 OR O.Area LIKE N'%厂内%')
        ORDER BY
            CASE WHEN SS.SchedulingSpecialID IS NOT NULL THEN 0 ELSE 1 END, /* 1 优先拉体 */
            ISNULL(H.Hours, 0) ASC, /* 2 可用工时：已分配少优先 */
            O.OrganizeID ASC;

        IF @PickLineID IS NULL
        BEGIN
            /* 无候选线：跳出该行，避免死循环 */
            UPDATE #PairLine
            SET AllocLineID = -1
            WHERE PairRn = @PairRn;
        END
        ELSE
        BEGIN
            UPDATE #PairLine
            SET AllocLineID = @PickLineID
            WHERE PairRn = @PairRn;

            /* 本轮追加：分配量/(SignleCapacity×选中线人数)，与页面 ExpectTime 同口径 */
            SET @AddHrs = NULL;
            SELECT @AddHrs =
                   CASE
                       WHEN ISNULL(OP.SignleCapacity, 0) > 0
                       THEN ISNULL(PL.AllocPlanQty, 0)
                            / (
                                  OP.SignleCapacity
                                  * CASE
                                        WHEN ISNULL(Org.TotalPeoples, 0) = 0 THEN 1
                                        ELSE Org.TotalPeoples
                                    END
                              )
                       ELSE ISNULL(PL.AllocPlanQty, 0)
                   END
            FROM #PairLine PL
            LEFT JOIN dbo.APS_OrderProcess OP WITH (NOLOCK)
                   ON OP.OrderID = PL.OrderID
                  AND OP.ProcessID = PL.ProcessID
            LEFT JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                   ON Org.OrganizeID = @PickLineID
            WHERE PL.PairRn = @PairRn;

            UPDATE #LineHours
            SET Hours = Hours + ISNULL(@AddHrs, 0)
            WHERE OrganizeID = @PickLineID;

            IF @@ROWCOUNT = 0
            BEGIN
                INSERT INTO #LineHours (OrganizeID, Hours)
                VALUES (@PickLineID, ISNULL(@AddHrs, 0));
            END
        END
    END

    UPDATE #PairLine
    SET AllocLineID = NULL
    WHERE AllocLineID = -1;

    /*APS20261127Pair禁自挂：组装不能Pre挂自己*/
    DELETE PL
    FROM #PairLine PL
    WHERE PL.ProcessPlanID IS NOT NULL
      AND PL.AsmProcessPlanID = PL.ProcessPlanID;

    /* ---------- 4) UPDATE 已有工序计划
       IsLock：不改线、不改已有序号；锁定但序号空仍同步组装 ViewSort；不清退回；Pre/计划数/提前期仍计算
       未锁+委外联动(底座/前加工)：跟组装 AllocLineID（对齐旧P_自动分配线）
       未锁+厂内：已有有效线(Status=1)不改，无线/停用线才写 AllocLineID
       计划数仍只看 LockPlanQty */
    UPDATE PP
    SET
        PP.ProcessPlanIDPre = CASE WHEN P.AsmProcessPlanID = PP.ProcessPlanID THEN NULL ELSE P.AsmProcessPlanID END, /*APS20261127禁止Pre自挂改清*/
        PP.Extend1 = CASE
                         WHEN PP.Extend1 = N'手工计划'
                              AND EXISTS (
                                     SELECT 1
                                     FROM dbo.APS_Process PrMan WITH (NOLOCK)
                                     WHERE PrMan.ProcessID = PP.ProcessID
                                       AND PrMan.Remark2 = N'手动'
                                  )
                         THEN PP.Extend1
                         ELSE P.AllocExtend1
                     END,
        PP.LeadDay = P.AllocLeadDay,
        PP.PCStartDate = CASE WHEN EXISTS (SELECT 1 FROM dbo.APS_Process Pr WITH (NOLOCK) WHERE Pr.ProcessID = PP.ProcessID AND Pr.Remark2 = N'手动') THEN PP.PCStartDate ELSE P.AllocPCStartDate END,
        PP.ProductionStatus = CASE
                                  WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.ProductionStatus
                                  ELSE 21
                              END,
        PP.ViewSort = CASE
                          WHEN ISNULL(PP.IsLock, 0) = 1 AND PP.ViewSort > 0 THEN PP.ViewSort
                          WHEN P.AsmViewSort IS NOT NULL THEN P.AsmViewSort
                          ELSE PP.ViewSort
                      END,
        PP.SystemViewSort = CASE
                                WHEN 1 = 0 THEN PP.SystemViewSort
                                WHEN P.AllocExtend1 = N'联动计划' THEN AsmPP.SystemViewSort
                                ELSE PP.SystemViewSort
                            END,
        PP.LineID = CASE
                        WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.LineID
                        WHEN P.AsmIsOut = 1
                             AND P.ChildType IN (N'底座', N'前加工')
                             AND P.AllocLineID IS NOT NULL
                            THEN P.AllocLineID
                        WHEN PP.LineID > 0
                             AND EXISTS (
                                    SELECT 1
                                    FROM dbo.Dev_Organize OrgKeep WITH (NOLOCK)
                                    WHERE OrgKeep.OrganizeID = PP.LineID
                                      AND OrgKeep.Status = 1
                                 )
                            THEN PP.LineID
                        WHEN P.AllocLineID IS NULL THEN PP.LineID
                        ELSE P.AllocLineID
                    END,
        PP.WorkShopID = CASE
                            WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.WorkShopID
                            WHEN P.AsmIsOut = 1
                                 AND P.ChildType IN (N'底座', N'前加工')
                                 AND P.AllocLineID IS NOT NULL
                                THEN (
                                         SELECT Org.ParentID
                                         FROM dbo.Dev_Organize Org WITH (NOLOCK)
                                         WHERE Org.OrganizeID = P.AllocLineID
                                     )
                            WHEN PP.LineID > 0
                                 AND EXISTS (
                                        SELECT 1
                                        FROM dbo.Dev_Organize OrgKeep WITH (NOLOCK)
                                        WHERE OrgKeep.OrganizeID = PP.LineID
                                          AND OrgKeep.Status = 1
                                     )
                                THEN PP.WorkShopID
                            WHEN P.AllocLineID IS NULL THEN PP.WorkShopID
                            ELSE (
                                     SELECT Org.ParentID
                                     FROM dbo.Dev_Organize Org WITH (NOLOCK)
                                     WHERE Org.OrganizeID = P.AllocLineID
                                 )
                        END,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #PairLine P
            ON P.ProcessPlanID = PP.ProcessPlanID
    LEFT JOIN dbo.APS_ProcessPlan AsmPP WITH (NOLOCK)
           ON AsmPP.ProcessPlanID = P.AsmProcessPlanID
    WHERE P.ProcessPlanID IS NOT NULL;

    /*APS20261130：同 ProcessPlanID 多 Pair 行时取最大 Alloc，避免锁预占0盖掉瀑布8*/
    ;WITH Dup AS (
        SELECT ProcessPlanID,
               MAX(ISNULL(AllocPlanQty, 0)) AS MaxAlloc
        FROM #PairLine
        WHERE ProcessPlanID IS NOT NULL
        GROUP BY ProcessPlanID
        HAVING COUNT(*) > 1
    )
    UPDATE PL
    SET PL.AllocPlanQty = D.MaxAlloc
    FROM #PairLine PL
    INNER JOIN Dup D ON D.ProcessPlanID = PL.ProcessPlanID;

    /* PlanQty：未锁按瀑布回写；锁计划数且已有数保留；锁计划数但PlanQty=0允许重写
       HasQty 托底后再硬封顶工单 Qty；包装/底座/前加工再封顶组装计划数（售后除外）
       变更：2026-11-22；2026-11-30 廖尚华-AI生成 零量锁计划数可回写 */
    UPDATE PP
    SET
        PP.PlanQty = CASE
                         WHEN ISNULL(PP.LockPlanQty, 0) = 1
                              AND ISNULL(PP.PlanQty, 0) > 0
                         THEN PP.PlanQty
                         WHEN (
                                  CASE
                                      WHEN ISNULL(P.OrderQty, 0) > 0
                                      THEN CASE
                                               WHEN (
                                                        CASE
                                                            WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                            THEN ISNULL(PP.HasQty, 0)
                                                            ELSE ISNULL(P.AllocPlanQty, 0)
                                                        END
                                                    ) > ISNULL(P.OrderQty, 0)
                                               THEN ISNULL(P.OrderQty, 0)
                                               ELSE CASE
                                                        WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                        THEN ISNULL(PP.HasQty, 0)
                                                        ELSE ISNULL(P.AllocPlanQty, 0)
                                                    END
                                           END
                                      ELSE CASE
                                               WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                               THEN ISNULL(PP.HasQty, 0)
                                               ELSE ISNULL(P.AllocPlanQty, 0)
                                           END
                                  END
                              ) > ISNULL(P.AsmPlanQty, 0)
                              AND P.ChildType IN (N'包装', N'底座', N'前加工')
                              AND ISNULL(P.AsmPlanQty, 0) > 0
                              /*APS20261201：售后不按组装计划数封顶，按工单量排完*/
                              AND NOT EXISTS (
                                    SELECT 1 FROM #Demand Dx
                                    WHERE Dx.OrderID = P.OrderID
                                      AND Dx.IsAfterSale = 1
                                  )
                         THEN CASE
                                  WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AsmPlanQty, 0)
                                  THEN ISNULL(PP.HasQty, 0)
                                  ELSE ISNULL(P.AsmPlanQty, 0)
                              END
                         ELSE CASE
                                  WHEN ISNULL(P.OrderQty, 0) > 0
                                  THEN CASE
                                           WHEN (
                                                    CASE
                                                        WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                        THEN ISNULL(PP.HasQty, 0)
                                                        ELSE ISNULL(P.AllocPlanQty, 0)
                                                    END
                                                ) > ISNULL(P.OrderQty, 0)
                                           THEN ISNULL(P.OrderQty, 0)
                                           ELSE CASE
                                                    WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                                    THEN ISNULL(PP.HasQty, 0)
                                                    ELSE ISNULL(P.AllocPlanQty, 0)
                                                END
                                       END
                                  ELSE CASE
                                           WHEN ISNULL(PP.HasQty, 0) > ISNULL(P.AllocPlanQty, 0)
                                           THEN ISNULL(PP.HasQty, 0)
                                           ELSE ISNULL(P.AllocPlanQty, 0)
                                       END
                              END
                     END,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #PairLine P
            ON P.ProcessPlanID = PP.ProcessPlanID
    WHERE P.ProcessPlanID IS NOT NULL
      AND (
            ISNULL(PP.LockPlanQty, 0) = 0
         OR ISNULL(PP.PlanQty, 0) = 0
          );

    /* ---------- 5) INSERT：订单尚无工序计划时，按建模字段清单插入 ---------- */
    IF OBJECT_ID('tempdb..#NeedIns') IS NOT NULL DROP TABLE #NeedIns;
    ;WITH X AS
    (
        SELECT
            P.*,
            ROW_NUMBER() OVER (
                PARTITION BY P.OrderID
                ORDER BY P.AsmProcessPlanID
            ) AS Rn
        FROM #PairLine P
        WHERE P.ProcessPlanID IS NULL
          AND NOT EXISTS (
                SELECT 1
                FROM dbo.APS_ProcessPlan E WITH (NOLOCK)
                WHERE E.OrderID = P.OrderID
              )
    )
    SELECT *
    INTO #NeedIns
    FROM X
    WHERE Rn = 1;

    /* 模板：同工艺组+同物料已有计划；否则同工艺组任意一条 */
    IF OBJECT_ID('tempdb..#Tpl') IS NOT NULL DROP TABLE #Tpl;
    SELECT
        N.OrderID AS TargetOrderID,
        T.ProcessPlanID AS TplProcessPlanID
    INTO #Tpl
    FROM #NeedIns N
    OUTER APPLY (
        SELECT TOP 1 PP.ProcessPlanID
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                ON O.OrderID = PP.OrderID
        WHERE O.ProcessGroupID = N.ProcessGroupID
          AND O.MaterialID = N.MaterialID
          AND PP.LineNum = 1
        ORDER BY PP.ProcessPlanID DESC
    ) T1
    OUTER APPLY (
        SELECT TOP 1 PP.ProcessPlanID
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                ON O.OrderID = PP.OrderID
        WHERE O.ProcessGroupID = N.ProcessGroupID
          AND PP.LineNum = 1
        ORDER BY PP.ProcessPlanID DESC
    ) T2
    CROSS APPLY (
        SELECT CAST(COALESCE(T1.ProcessPlanID, T2.ProcessPlanID) AS BIGINT) AS ProcessPlanID
    ) T
    WHERE T.ProcessPlanID IS NOT NULL;

    INSERT INTO dbo.APS_ProcessPlan
    (
        ProcessPartID,
        MaterialID,
        FirstPlanID,
        OrderID,
        ProcessGroupInfoID,
        Capacity,
        HasQty,
        ExpectTime,
        ProductionStatus,
        Status,
        CreatedBy,
        CreatedByName,
        CreatedOn,
        Coefficient,
        ProcessID,
        TotalPeoples,
        ERPUpdateStatus,
        MainPlanDate,
        MainPlanQty,
        LineNum,
        LineID,
        WorkShopID,
        ViewSort,
        SystemViewSort,
        PCStartDate,
        PlanQty,
        Extend1,
        ProcessPlanIDPre,
        MasterPlanID,
        MasterQty,
        LeadDay,
        ModifiedBy,
        ModifiedByName,
        ModifyedOn
    )
    SELECT
        Tpl.ProcessPartID,
        N.MaterialID,
        Tpl.FirstPlanID,
        N.OrderID,
        Tpl.ProcessGroupInfoID,
        Tpl.Capacity,
        0,
        Tpl.ExpectTime,
        21,
        1,
        @Account,
        @AccountName,
        @Now,
        Tpl.Coefficient,
        Tpl.ProcessID,
        Tpl.TotalPeoples,
        Tpl.ERPUpdateStatus,
        Tpl.MainPlanDate,
        Tpl.MainPlanQty,
        1,
        N.AllocLineID,
        (SELECT Org.ParentID FROM dbo.Dev_Organize Org WITH (NOLOCK) WHERE Org.OrganizeID = N.AllocLineID),
        N.AsmViewSort,
        CASE
            WHEN N.AllocExtend1 = N'联动计划' THEN AsmIns.SystemViewSort
            ELSE NULL
        END,
        N.AllocPCStartDate,
        N.AllocPlanQty,
        N.AllocExtend1,
        N.AsmProcessPlanID,
        Tpl.MasterPlanID,
        Tpl.MasterQty,
        N.AllocLeadDay,
        @Account,
        @AccountName,
        @Now
    FROM #NeedIns N
    INNER JOIN #Tpl X
            ON X.TargetOrderID = N.OrderID
    INNER JOIN dbo.APS_ProcessPlan Tpl WITH (NOLOCK)
            ON Tpl.ProcessPlanID = X.TplProcessPlanID
    LEFT JOIN dbo.APS_ProcessPlan AsmIns WITH (NOLOCK)
           ON AsmIns.ProcessPlanID = N.AsmProcessPlanID
    WHERE NOT EXISTS (
              SELECT 1
              FROM dbo.APS_ProcessPlan E WITH (NOLOCK)
              WHERE E.OrderID = N.OrderID
          );

    /* 已有 LineNum=1、需按建模方式补行的场景：同 Order 多组装配对且缺行时，从 LineNum=1 复制 */
    IF OBJECT_ID('tempdb..#NeedLine') IS NOT NULL DROP TABLE #NeedLine;
    SELECT
        P.OrderID,
        P.AsmProcessPlanID,
        P.AllocPlanQty,
        P.AllocLeadDay,
        P.AllocExtend1,
        P.AllocPCStartDate,
        P.AllocLineID,
        P.AsmViewSort,
        ROW_NUMBER() OVER (PARTITION BY P.OrderID ORDER BY P.AsmProcessPlanID)
            + ISNULL((
                  SELECT MAX(ISNULL(X.LineNum, 0))
                  FROM dbo.APS_ProcessPlan X WITH (NOLOCK)
                  WHERE X.OrderID = P.OrderID
              ), 0) AS NewLineNum
    INTO #NeedLine
    FROM #PairLine P
    WHERE P.ProcessPlanID IS NULL
      AND NOT EXISTS (SELECT 1 FROM #NeedIns N WHERE N.OrderID = P.OrderID) -- 本轮新建首行的不再补行
      AND EXISTS (
            SELECT 1
            FROM dbo.APS_ProcessPlan X WITH (NOLOCK)
            WHERE X.OrderID = P.OrderID
              AND X.LineNum = 1
          )
      AND NOT EXISTS (
            SELECT 1
            FROM dbo.APS_ProcessPlan X2 WITH (NOLOCK)
            WHERE X2.OrderID = P.OrderID
              AND X2.ProcessPlanIDPre = P.AsmProcessPlanID
          );

    INSERT INTO dbo.APS_ProcessPlan
    (
        ProcessPartID,
        MaterialID,
        FirstPlanID,
        OrderID,
        ProcessGroupInfoID,
        Capacity,
        HasQty,
        ExpectTime,
        ProductionStatus,
        Status,
        CreatedBy,
        CreatedByName,
        CreatedOn,
        Coefficient,
        ProcessID,
        TotalPeoples,
        ERPUpdateStatus,
        MainPlanDate,
        MainPlanQty,
        LineNum,
        LineID,
        WorkShopID,
        ViewSort,
        SystemViewSort,
        PCStartDate,
        PlanQty,
        Extend1,
        ProcessPlanIDPre,
        MasterPlanID,
        MasterQty,
        LeadDay,
        ModifiedBy,
        ModifiedByName,
        ModifyedOn
    )
    SELECT
        Tpl.ProcessPartID,
        Tpl.MaterialID,
        Tpl.FirstPlanID,
        L.OrderID,
        Tpl.ProcessGroupInfoID,
        Tpl.Capacity,
        0,
        Tpl.ExpectTime,
        21,
        1,
        @Account,
        @AccountName,
        @Now,
        Tpl.Coefficient,
        Tpl.ProcessID,
        Tpl.TotalPeoples,
        Tpl.ERPUpdateStatus,
        Tpl.MainPlanDate,
        Tpl.MainPlanQty,
        L.NewLineNum,
        L.AllocLineID,
        (SELECT Org.ParentID FROM dbo.Dev_Organize Org WITH (NOLOCK) WHERE Org.OrganizeID = L.AllocLineID),
        L.AsmViewSort,
        CASE
            WHEN L.AllocExtend1 = N'联动计划' THEN AsmLn.SystemViewSort
            ELSE NULL
        END,
        L.AllocPCStartDate,
        L.AllocPlanQty,
        L.AllocExtend1,
        L.AsmProcessPlanID,
        Tpl.MasterPlanID,
        Tpl.MasterQty,
        L.AllocLeadDay,
        @Account,
        @AccountName,
        @Now
    FROM #NeedLine L
    INNER JOIN dbo.APS_ProcessPlan Tpl WITH (NOLOCK)
            ON Tpl.OrderID = L.OrderID
           AND Tpl.LineNum = 1
    LEFT JOIN dbo.APS_ProcessPlan AsmLn WITH (NOLOCK)
           ON AsmLn.ProcessPlanID = L.AsmProcessPlanID
    WHERE NOT EXISTS (
              SELECT 1
              FROM dbo.APS_ProcessPlan E WITH (NOLOCK)
              WHERE E.OrderID = L.OrderID
                AND E.LineNum = L.NewLineNum
          );

    /* 补行后回写 #PairLine.ProcessPlanID，避免 5b 把本轮多组装第二行当未分配清成26
       创建人：廖尚华-AI生成 2026-11-14 */
    UPDATE PL
    SET    PL.ProcessPlanID = PP.ProcessPlanID,
           PL.LineNum = PP.LineNum
    FROM   #PairLine PL
           INNER JOIN dbo.APS_ProcessPlan PP WITH (NOLOCK)
                   ON PP.OrderID = PL.OrderID
                  AND PP.ProcessPlanIDPre = PL.AsmProcessPlanID
                  AND PP.ProductionStatus = 21
    WHERE  PL.ProcessPlanID IS NULL
           AND PL.AsmProcessPlanID IS NOT NULL;

    /* 本轮分到：工单待排产(26)改为已下达(21)；不改 22/25 */
    UPDATE O
    SET O.ProductionStatus = 21,
        O.ModifyedOn = @Now,
        O.ModifiedBy = @Account,
        O.ModifiedByName = @AccountName
    FROM dbo.APS_Order O
    WHERE O.ProductionStatus = 26
      AND EXISTS (
            SELECT 1
            FROM #PairLine P
            WHERE P.OrderID = O.OrderID
              AND P.AllocPlanQty > 0
              AND P.AsmProcessPlanID IS NOT NULL
          );

    /* ---------- 5b) 未挂组装 → 退回（对齐 P_APS_I_工序计划退回）----------
       条件：Extend1∈后工序计划/前工序计划/联动计划（不含自动计划/空）
             + 工序Remark2=自动 + 未锁 + 状态<>26 + 无报工 + 工单非结案/完工/结算
       范围：①无Pre：仅同 ProcessGroupRemark2（空备注则不限）
              ②有Pre：挂本轮#Asm 且未进#PairLine；或旧Pre已不在本轮#Asm、但该需求本轮已有可用组装锚点
       禁止：借 @IsAll=1 对未进本轮锚点的其它备注（如直播麦重算清大康）全局清挂接
       不做「组装已报满」退回（会误伤尚需排产的前加工）
       动作：Status=26、清Extend1/Pre/线/序号/PCStartDate；无报工PlanQty→0；删≥今天日计划；写操作日志（LockPlanQty=1 不进本段）
       变更：2026-11-21 廖尚华-AI生成 5b按ProcessGroupRemark2/#Asm收口，禁止IsAll全局误清
       变更：2026-11-14 廖尚华-AI生成 */
    IF OBJECT_ID('tempdb..#ClearedPre') IS NOT NULL DROP TABLE #ClearedPre;
    SELECT PP.ProcessPlanID
    INTO #ClearedPre
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    INNER JOIN dbo.APS_Process Pr WITH (NOLOCK)
            ON Pr.ProcessID = PP.ProcessID
           AND Pr.Remark2 = N'自动'
    WHERE O.DataSource = N'APS工单'
      AND PP.ProductionStatus <> 26
      AND PP.Extend1 IN (N'后工序计划', N'前工序计划', N'联动计划')
      AND ISNULL(PP.IsLock, 0) = 0
      /*APS20261130：锁计划数禁止5b清Pre/清PlanQty*/
      AND ISNULL(PP.LockPlanQty, 0) = 0
      AND ISNULL(PP.HasQty, 0) = 0
      AND NOT EXISTS (
            SELECT 1
            FROM #PairLine PL
            WHERE PL.ProcessPlanID = PP.ProcessPlanID
          )
      AND (
            (
                PP.ProcessPlanIDPre IS NOT NULL
            AND EXISTS (
                    SELECT 1
                    FROM #Asm A
                    WHERE A.AsmProcessPlanID = PP.ProcessPlanIDPre
                )
            )
         OR (
                PP.ProcessPlanIDPre IS NULL
            AND (
                    @ProcessGroupRemark2 = N''
                 OR PG.Remark2 = @ProcessGroupRemark2
                )
            )
         OR (
                PP.ProcessPlanIDPre IS NOT NULL
            AND EXISTS (
                    SELECT 1
                    FROM #Child C
                    WHERE C.OrderID = PP.OrderID
                      AND EXISTS (
                            SELECT 1
                            FROM #Asm A
                            WHERE A.SourceOrderNoMerge = C.SourceOrderNoMerge
                               OR (
                                    C.ChildType = N'包装'
                                    AND C.SourceOrderNoMerge LIKE N'%+%'
                                    AND EXISTS (
                                          SELECT 1
                                          FROM #PackPlusFO M
                                          WHERE M.OrderID = C.OrderID
                                            AND (
                                                  M.FO = A.SourceOrderNoMerge
                                               OR M.FO = A.AsmSourceOrderNo
                                                )
                                        )
                                  )
                        )
                )
            )
          )
      AND (
            @ProcessGroupRemark2 = N''
         OR PG.Remark2 = @ProcessGroupRemark2
          )
      AND ISNULL(O.CompletionStatus, 0) = 0;

    IF OBJECT_ID(N'dbo.APS_OrderOperateLog', N'U') IS NOT NULL
       AND EXISTS (SELECT 1 FROM #ClearedPre)
    BEGIN
        INSERT INTO dbo.APS_OrderOperateLog
        (
            OrderID, OrderNo, OrganizeID, OperateType, OperateLog,
            Status, CreatedBy, CreatedByName, CreatedOn, SyncDatetime, DataSource, Remark1, Remark2
        )
        SELECT O.OrderID,
               O.OrderNo,
               O.MFGOrganizeID,
               N'工序计划退回',
               N'P_计划排产自动分配(自动退回)：'
               + CASE
                     WHEN PP.ProcessPlanIDPre IS NULL THEN N'未挂组装'
                     ELSE N'本轮未分到'
                 END
               + N'；行号='
               + ISNULL(CONVERT(NVARCHAR(20), O.LineNum), N'')
               + N'/计划行=' + ISNULL(CONVERT(NVARCHAR(20), PP.LineNum), N'')
               + N'；ProcessPlanID=' + CONVERT(NVARCHAR(20), PP.ProcessPlanID)
               + N'；ProductionStatus '
               + ISNULL(CONVERT(NVARCHAR(10), PP.ProductionStatus), N'NULL')
               + N' → 26'
               + N'；Extend1 '
               + ISNULL(PP.Extend1, N'空')
               + N' → 空'
               + N'；ProcessPlanIDPre '
               + ISNULL(CONVERT(NVARCHAR(20), PP.ProcessPlanIDPre), N'空')
               + N' → 空'
               + N'；LineID '
               + ISNULL(CONVERT(NVARCHAR(20), PP.LineID), N'空')
               + N' → 空'
               + N'；ViewSort '
               + ISNULL(CONVERT(NVARCHAR(20), PP.ViewSort), N'空')
               + N' → 空'
               + N'；PlanQty=' + ISNULL(CONVERT(NVARCHAR(40), CONVERT(DECIMAL(18, 4), PP.PlanQty)), N''),
               1,
               @Account,
               @AccountName,
               @Now,
               @Now,
               O.DataSource,
               NULL,
               CONVERT(NVARCHAR(50), PP.ProcessPlanID)
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN #ClearedPre C
                ON C.ProcessPlanID = PP.ProcessPlanID
        INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                ON O.OrderID = PP.OrderID;
    END

    UPDATE PP
    SET
        PP.ProductionStatus = 26,
        PP.Extend1 = NULL,
        PP.PCStartDate = NULL,
        PP.ProcessPlanIDPre = NULL,
        /*APS20261127未分到保留线体，只清ViewSort*/
        PP.ViewSort = NULL,
        /* 清挂接同时收回计划数：有报工收到 HasQty，无报工归 0，避免 Status=26 仍占满额 PlanQty 导致下次再补一行
           变更：2026-11-16 廖尚华-AI生成 */
        PP.PlanQty = ISNULL(PP.HasQty, 0),
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #ClearedPre C
            ON C.ProcessPlanID = PP.ProcessPlanID;

    DELETE DP
    FROM dbo.APS_DayPlan DP
    INNER JOIN #ClearedPre C
            ON C.ProcessPlanID = DP.ProcessPlanID
    WHERE DP.PlanDay >= @Today;

    /* 同单本轮已分到：多余系统自动补充 PlanQty→0（报工留原行，不再经5b2改挂） */
    IF OBJECT_ID('tempdb..#ClearedAutoQty') IS NOT NULL DROP TABLE #ClearedAutoQty;
    SELECT PP.ProcessPlanID
    INTO #ClearedAutoQty
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    WHERE O.DataSource = N'APS工单'
      AND PP.CreatedByName = N'系统自动补充'
      AND ISNULL(PP.LockPlanQty, 0) = 0
      AND ISNULL(PP.IsLock, 0) = 0
      AND ISNULL(PP.Extend1, N'') <> N'手工计划'
      AND (
            PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/
         OR (PG.ProcessGroupName LIKE N'%包装%' AND PG.ProcessGroupName <> N'直播麦包装')
          )
      AND NOT EXISTS (
            SELECT 1
            FROM #PairLine PL
            WHERE PL.ProcessPlanID = PP.ProcessPlanID
          )
      AND EXISTS (
            SELECT 1
            FROM #PairLine PL2
            WHERE PL2.OrderID = PP.OrderID
              AND PL2.ProcessPlanID IS NOT NULL
              AND ISNULL(PL2.AllocPlanQty, 0) > 0
          )
      AND ISNULL(PP.PlanQty, 0) > 0
      AND ISNULL(O.CompletionStatus, 0) = 0;

    UPDATE PP
    SET
        /* 已报工保留 Pre；仅无报工行清挂接 */
        PP.ProcessPlanIDPre = CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN PP.ProcessPlanIDPre ELSE NULL END,
        PP.LineID = CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN PP.LineID ELSE NULL END,
        PP.WorkShopID = CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN PP.WorkShopID ELSE NULL END,
        PP.ViewSort = CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN PP.ViewSort ELSE NULL END,
        PP.SystemViewSort = CASE WHEN ISNULL(PP.HasQty, 0) > 0 THEN PP.SystemViewSort ELSE NULL END,
        PP.PlanQty = 0,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #ClearedAutoQty C
            ON C.ProcessPlanID = PP.ProcessPlanID;

    /* 已报工且 Pre 空：同工单优先、否则同FO同工艺 回填 Pre（历史被 5b 清掉的行） */
    UPDATE PP
    SET PP.ProcessPlanIDPre = S.ProcessPlanIDPre,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    CROSS APPLY (
            SELECT TOP 1 PP2.ProcessPlanIDPre
            FROM dbo.APS_ProcessPlan PP2 WITH (NOLOCK)
            INNER JOIN dbo.APS_Order O2 WITH (NOLOCK)
                    ON O2.OrderID = PP2.OrderID
            INNER JOIN dbo.APS_ProcessGroup PG2 WITH (NOLOCK)
                    ON PG2.ProcessGroupID = O2.ProcessGroupID
            WHERE PP2.ProcessPlanIDPre IS NOT NULL
              AND PP2.ProcessPlanID <> PP.ProcessPlanID
              AND O2.DataSource = N'APS工单'
              AND (
                    (PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/ AND PG2.ProcessGroupName IN (N'底座', N'前加工'))
                 OR (
                        PG.ProcessGroupName LIKE N'%包装%' AND PG.ProcessGroupName <> N'直播麦包装'
                    AND PG2.ProcessGroupName LIKE N'%包装%' AND PG2.ProcessGroupName <> N'直播麦包装'
                    )
                  )
              AND (
                    PP2.OrderID = PP.OrderID
                 OR (
                        O.SourceOrderNoMerge <> ''
                    AND O2.SourceOrderNoMerge = O.SourceOrderNoMerge
                    )
                  )
            ORDER BY CASE WHEN PP2.OrderID = PP.OrderID THEN 0 ELSE 1 END,
                     CASE WHEN ISNULL(PP2.PlanQty, 0) > 0 THEN 0 ELSE 1 END,
                     PP2.ProcessPlanID
         ) S
    WHERE O.DataSource = N'APS工单'
      AND (
            PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/
         OR (PG.ProcessGroupName LIKE N'%包装%' AND PG.ProcessGroupName <> N'直播麦包装')
          )
      AND ISNULL(PP.HasQty, 0) > 0
      AND PP.ProcessPlanIDPre IS NULL
      AND S.ProcessPlanIDPre IS NOT NULL;

        /*APS20261127大康跳过直播麦段：ProcessGroupRemark2=大康时不跑5bm/分线收口*/
    IF @ProcessGroupRemark2 <> N'大康'
    BEGIN
/* ---------- 5bm) 直播麦：包装锚点 → UnIssuedQty-库存-在制 → 组装前工序 ----------
       创建人：廖尚华-AI生成
       创建日期：2026-10-07
       规则：厂内直播麦包装已排线；欠数=UnIssuedQty-配套库存(IsMating=1)-在制(报工-入库,<=0忽略)；
             库存/在制池递减；找组装允许跨销售单(料+组织+下单日)；组装 Extend1=前工序计划、Pre=包装工序计划；不做委外；
             组装分线用旧逻辑(OrganizeProcessID+优先拉体)，不写包装线 */
    IF OBJECT_ID('tempdb..#LiveMicPack') IS NOT NULL DROP TABLE #LiveMicPack;
    SELECT
        PP.ProcessPlanID AS PackProcessPlanID,
        PP.OrderID       AS PackOrderID,
        O.OrganizeID     AS PackOrganizeID,
        O.OrderDate      AS PackOrderDate,
        CAST(ISNULL(PP.PlanQty, 0) AS DECIMAL(18, 4)) AS PackPlanQty,
        PP.LineID        AS PackLineID,
        PP.ViewSort      AS PackViewSort,
        PP.StartDate     AS PackStartDate,
        PP.PCStartDate   AS PackPCStartDate,
        ISNULL(PP.IsLock, 0) AS PackIsLock
    INTO #LiveMicPack
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
           AND PG.ProcessGroupName = N'直播麦包装'
    INNER JOIN dbo.APS_Process P WITH (NOLOCK)
            ON P.ProcessID = PP.ProcessID
           AND P.Remark2 = N'手动'
    WHERE O.DataSource = N'APS工单'
      AND O.OrderType = N'厂内'
      AND PP.ProductionStatus = 21
      AND ISNULL(PP.LineID, 0) > 0
      AND ISNULL(PP.PlanQty, 0) > 0
      AND (PP.Extend1 IS NULL OR PP.Extend1 <> N'忽略工时')
      AND (
            @IsAll = 1
         OR ISNULL(PP.Extend2, N'') = N'待重排'
          );

    CREATE CLUSTERED INDEX IX_LiveMicPack ON #LiveMicPack (PackProcessPlanID);

    /* BOM 需求：自制 + UnIssuedQty>0 + 子件工艺=直播麦组装 */
    IF OBJECT_ID('tempdb..#LiveMicDemand') IS NOT NULL DROP TABLE #LiveMicDemand;
    SELECT
        L.PackProcessPlanID,
        L.PackOrderID,
        L.PackOrganizeID,
        L.PackOrderDate,
        L.PackPlanQty,
        L.PackLineID,
        L.PackViewSort,
        L.PackStartDate,
        L.PackPCStartDate,
        L.PackIsLock,
        B.OrderBOMID,
        B.MaterialID,
        CAST(B.UnIssuedQty AS DECIMAL(18, 4)) AS UnIssuedQty,
        CAST(B.UnIssuedQty AS DECIMAL(18, 4)) AS RemainDemandQty,
        CAST(0 AS DECIMAL(18, 4)) AS StockTakeQty,
        CAST(0 AS DECIMAL(18, 4)) AS WipTakeQty,
        CAST(0 AS DECIMAL(18, 4)) AS OweQty,
        ROW_NUMBER() OVER (
            ORDER BY L.PackOrderDate, L.PackProcessPlanID, B.OrderBOMID
        ) AS DemandRn
    INTO #LiveMicDemand
    FROM #LiveMicPack L
    /* 用料在 ERP 工单：优先同号 ERP 行，其次 APS 自身 OrderID */
    INNER JOIN dbo.APS_OrderBOM B WITH (NOLOCK)
            ON B.OrderID = COALESCE(
                   (
                       SELECT TOP 1 ERP.OrderID
                       FROM dbo.APS_Order ERP WITH (NOLOCK)
                       INNER JOIN dbo.APS_Order APS WITH (NOLOCK)
                               ON APS.OrderID = L.PackOrderID
                       WHERE ERP.OrderNo = APS.OrderNo
                         AND ERP.DataSource = N'ERP工单'
                         AND ISNULL(ERP.LineNum, 1) = ISNULL(APS.LineNum, 1)
                       ORDER BY ERP.OrderID
                   ),
                   L.PackOrderID
               )
           AND B.Extend1 = N'自制'
           AND B.UnIssuedQty > 0
    INNER JOIN dbo.APS_Material M WITH (NOLOCK)
            ON M.MaterialID = B.MaterialID
           AND M.ProcessGroupID = N'P2507310004';

    CREATE CLUSTERED INDEX IX_LiveMicDemand ON #LiveMicDemand (DemandRn);

    /* 配套库存池 */
    IF OBJECT_ID('tempdb..#LiveMicStock') IS NOT NULL DROP TABLE #LiveMicStock;
    SELECT
        S.MaterialID,
        S.OrganizeID,
        CAST(SUM(S.StockQty) AS DECIMAL(18, 4)) AS StockQty,
        CAST(SUM(S.StockQty) AS DECIMAL(18, 4)) AS RemainStockQty
    INTO #LiveMicStock
    FROM dbo.V_WMS_Stock S WITH (NOLOCK)
    WHERE S.IsMating = 1
      AND S.StockQty > 0
      AND EXISTS (
            SELECT 1 FROM #LiveMicDemand D
            WHERE D.MaterialID = S.MaterialID
              AND D.PackOrganizeID = S.OrganizeID
        )
    GROUP BY S.MaterialID, S.OrganizeID;
    CREATE CLUSTERED INDEX IX_LiveMicStock ON #LiveMicStock (MaterialID, OrganizeID);

    /* 在制池：报工-入库，<=0 忽略 */
    IF OBJECT_ID('tempdb..#LiveMicWip') IS NOT NULL DROP TABLE #LiveMicWip;
    SELECT
        O.MaterialID,
        O.OrganizeID,
        CAST(SUM(
            CASE
                WHEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0) > 0
                THEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0)
                ELSE 0
            END
        ) AS DECIMAL(18, 4)) AS WipQty,
        CAST(SUM(
            CASE
                WHEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0) > 0
                THEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0)
                ELSE 0
            END
        ) AS DECIMAL(18, 4)) AS RemainWipQty
    INTO #LiveMicWip
    FROM dbo.APS_Order O WITH (NOLOCK)
    WHERE O.DataSource = N'APS工单'
      AND EXISTS (
            SELECT 1 FROM #LiveMicDemand D
            WHERE D.MaterialID = O.MaterialID
              AND D.PackOrganizeID = O.OrganizeID
        )
    GROUP BY O.MaterialID, O.OrganizeID
    HAVING SUM(
        CASE
            WHEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0) > 0
            THEN ISNULL(O.ProducedQty, 0) - ISNULL(O.CompletionQty, 0)
            ELSE 0
        END
    ) > 0;
    CREATE CLUSTERED INDEX IX_LiveMicWip ON #LiveMicWip (MaterialID, OrganizeID);

    /* 按需求序扣库存、在制，算欠数 */
    DECLARE @LmRn INT = 1;
    DECLARE @LmMaxRn INT = ISNULL((SELECT MAX(DemandRn) FROM #LiveMicDemand), 0);
    DECLARE @LmMat BIGINT, @LmOrg BIGINT;
    DECLARE @LmUn DECIMAL(18, 4), @LmStock DECIMAL(18, 4), @LmWip DECIMAL(18, 4);
    DECLARE @LmStockTake DECIMAL(18, 4), @LmWipTake DECIMAL(18, 4);

    WHILE @LmRn <= @LmMaxRn
    BEGIN
        SELECT
            @LmMat = MaterialID,
            @LmOrg = PackOrganizeID,
            @LmUn = UnIssuedQty
        FROM #LiveMicDemand
        WHERE DemandRn = @LmRn;

        SET @LmStock = 0;
        SET @LmWip = 0;
        SELECT @LmStock = ISNULL(RemainStockQty, 0)
        FROM #LiveMicStock
        WHERE MaterialID = @LmMat AND OrganizeID = @LmOrg;

        SELECT @LmWip = ISNULL(RemainWipQty, 0)
        FROM #LiveMicWip
        WHERE MaterialID = @LmMat AND OrganizeID = @LmOrg;

        SET @LmStockTake = CASE WHEN @LmUn <= @LmStock THEN @LmUn ELSE @LmStock END;
        SET @LmWipTake = CASE
                             WHEN @LmUn - @LmStockTake <= @LmWip THEN @LmUn - @LmStockTake
                             ELSE @LmWip
                         END;

        UPDATE #LiveMicStock
        SET RemainStockQty = RemainStockQty - @LmStockTake
        WHERE MaterialID = @LmMat AND OrganizeID = @LmOrg;

        UPDATE #LiveMicWip
        SET RemainWipQty = RemainWipQty - @LmWipTake
        WHERE MaterialID = @LmMat AND OrganizeID = @LmOrg;

        UPDATE #LiveMicDemand
        SET StockTakeQty = @LmStockTake,
            WipTakeQty = @LmWipTake,
            OweQty = @LmUn - @LmStockTake - @LmWipTake,
            RemainDemandQty = @LmUn - @LmStockTake - @LmWipTake
        WHERE DemandRn = @LmRn;

        SET @LmRn += 1;
    END;

    /* 组装供应：厂内直播麦组装，可分配量=Qty-入库；工序计划含状态26可复活 */
    IF OBJECT_ID('tempdb..#LiveMicAsmSupply') IS NOT NULL DROP TABLE #LiveMicAsmSupply;
    SELECT
        O.OrderID,
        O.OrderNo,
        O.LineNum,
        O.OrderDate,
        O.OrganizeID,
        O.MaterialID,
        O.SourceOrderNo,
        O.SourceOrderNoMerge,
        CAST(O.Qty AS DECIMAL(18, 4)) AS OrderQty,
        CAST(CASE
                 WHEN ISNULL(O.Qty, 0) - ISNULL(O.CompletionQty, 0) > 0
                 THEN ISNULL(O.Qty, 0) - ISNULL(O.CompletionQty, 0)
                 ELSE 0
             END AS DECIMAL(18, 4)) AS RemainQty,
        PP.ProcessPlanID,
        PP.ProcessID,
        ISNULL(PP.IsLock, 0) AS IsLock,
        ISNULL(PP.LockPlanQty, 0) AS LockPlanQty,
        ISNULL(PP.HasQty, 0) AS HasQty,
        PP.LineID,
        PP.ViewSort,
        PP.Extend1,
        PP.LeadDay,
        PP.PCStartDate,
        PP.ProductionStatus
    INTO #LiveMicAsmSupply
    FROM dbo.APS_Order O WITH (NOLOCK)
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
           AND PG.ProcessGroupName = N'直播麦组装'
    OUTER APPLY (
        SELECT TOP 1 P1.*
        FROM dbo.APS_ProcessPlan P1 WITH (NOLOCK)
        WHERE P1.OrderID = O.OrderID
        ORDER BY CASE WHEN P1.ProductionStatus = 26 THEN 1 ELSE 0 END,
                 CASE WHEN P1.Extend1 = N'前工序计划' THEN 0 ELSE 1 END,
                 CASE WHEN ISNULL(P1.LineID, 0) > 0 THEN 0 ELSE 1 END,
                 P1.ProcessPlanID
    ) PP
    WHERE O.DataSource = N'APS工单'
      AND O.OrderType = N'厂内'
      AND O.ProductionStatus <> 25
      /* 直播麦组装：CompletionStatus=0 才参与 */
      AND ISNULL(O.CompletionStatus, 0) = 0
      AND (O.CompletionDate IS NULL OR ISNULL(O.CompletionQty, 0) < ISNULL(O.Qty, 0))
      AND ISNULL(O.Qty, 0) - ISNULL(O.CompletionQty, 0) > 0
      AND EXISTS (
            SELECT 1 FROM #LiveMicDemand D
            WHERE D.MaterialID = O.MaterialID
              AND D.PackOrganizeID = O.OrganizeID
              AND D.OweQty > 0
        );

    /* 若同工单多工序计划行，只留一行（优先已有前工序/有线） */
    IF OBJECT_ID('tempdb..#LiveMicAsmKeep') IS NOT NULL DROP TABLE #LiveMicAsmKeep;
    SELECT *
    INTO #LiveMicAsmKeep
    FROM (
        SELECT S.*,
               ROW_NUMBER() OVER (
                   PARTITION BY S.OrderID
                   ORDER BY CASE WHEN S.ProcessPlanID IS NULL THEN 1 ELSE 0 END,
                            CASE WHEN S.Extend1 = N'前工序计划' THEN 0 ELSE 1 END,
                            CASE WHEN ISNULL(S.LineID, 0) > 0 THEN 0 ELSE 1 END,
                            S.ProcessPlanID
               ) AS Rn
        FROM #LiveMicAsmSupply S
    ) T
    WHERE T.Rn = 1;

    TRUNCATE TABLE #LiveMicAsmSupply;
    INSERT INTO #LiveMicAsmSupply
    (
        OrderID, OrderNo, LineNum, OrderDate, OrganizeID, MaterialID, SourceOrderNo, SourceOrderNoMerge,
        OrderQty, RemainQty, ProcessPlanID, ProcessID, IsLock, LockPlanQty, HasQty, LineID, ViewSort,
        Extend1, LeadDay, PCStartDate, ProductionStatus
    )
    SELECT
        OrderID, OrderNo, LineNum, OrderDate, OrganizeID, MaterialID, SourceOrderNo, SourceOrderNoMerge,
        OrderQty, RemainQty, ProcessPlanID, ProcessID, IsLock, LockPlanQty, HasQty, LineID, ViewSort,
        Extend1, LeadDay, PCStartDate, ProductionStatus
    FROM #LiveMicAsmKeep;

    CREATE CLUSTERED INDEX IX_LiveMicAsm ON #LiveMicAsmSupply (OrderID);

    IF OBJECT_ID('tempdb..#LiveMicPair') IS NOT NULL DROP TABLE #LiveMicPair;
    CREATE TABLE #LiveMicPair
    (
        PairRn             INT            IDENTITY(1, 1) NOT NULL,
        PackProcessPlanID  BIGINT         NOT NULL,
        PackOrderID        BIGINT         NOT NULL,
        PackLineID         BIGINT         NULL,
        PackViewSort       INT            NULL,
        PackStartDate      DATETIME       NULL,
        AsmOrderID         BIGINT         NOT NULL,
        AsmProcessPlanID   BIGINT         NULL,
        AsmProcessID       VARCHAR(30)    NULL,
        MaterialID         BIGINT         NULL,
        OrganizeID         BIGINT         NULL,
        AllocPlanQty       DECIMAL(18, 4) NOT NULL,
        IsLock             INT            NULL,
        LockPlanQty        INT            NULL,
        HasQty             DECIMAL(18, 4) NULL,
        LineID             BIGINT         NULL,
        ViewSort           INT            NULL,
        Extend1            NVARCHAR(30)   NULL
    );

    /* 瀑布：需求序 × 组装按下单日 */
    DECLARE @LmDRn INT = 1;
    DECLARE @LmDMax INT = ISNULL((SELECT MAX(DemandRn) FROM #LiveMicDemand WHERE OweQty > 0), 0);
    DECLARE @LmOwe DECIMAL(18, 4);
    DECLARE @LmPackPP BIGINT, @LmPackOID BIGINT, @LmPackLine BIGINT, @LmPackVS INT;
    DECLARE @LmPackStart DATETIME, @LmOrg2 BIGINT, @LmMat2 BIGINT;
    DECLARE @LmAsmOID BIGINT, @LmAsmPP BIGINT, @LmAsmProc VARCHAR(30);
    DECLARE @LmAsmRemain DECIMAL(18, 4), @LmTake DECIMAL(18, 4);
    DECLARE @LmIsLock INT, @LmLockPlan INT, @LmHasQty DECIMAL(18, 4);
    DECLARE @LmLine BIGINT, @LmVS INT, @LmExt NVARCHAR(30);
    DECLARE @LmGuard INT;

    WHILE @LmDRn <= @LmDMax
    BEGIN
        SELECT
            @LmOwe = RemainDemandQty,
            @LmPackPP = PackProcessPlanID,
            @LmPackOID = PackOrderID,
            @LmPackLine = PackLineID,
            @LmPackVS = PackViewSort,
            @LmPackStart = COALESCE(PackStartDate, PackPCStartDate),
            @LmOrg2 = PackOrganizeID,
            @LmMat2 = MaterialID
        FROM #LiveMicDemand
        WHERE DemandRn = @LmDRn
          AND OweQty > 0;

        IF @LmOwe IS NOT NULL AND @LmOwe > 0
        BEGIN
            SET @LmGuard = 0;
            WHILE @LmOwe > 0 AND @LmGuard < 500
            BEGIN
                SET @LmGuard += 1;
                SET @LmAsmOID = NULL;
                SET @LmAsmPP = NULL;
                SET @LmAsmRemain = 0;

                SELECT TOP 1
                    @LmAsmOID = S.OrderID,
                    @LmAsmPP = S.ProcessPlanID,
                    @LmAsmProc = S.ProcessID,
                    @LmAsmRemain = S.RemainQty,
                    @LmIsLock = S.IsLock,
                    @LmLockPlan = S.LockPlanQty,
                    @LmHasQty = S.HasQty,
                    @LmLine = S.LineID,
                    @LmVS = S.ViewSort,
                    @LmExt = S.Extend1
                FROM #LiveMicAsmSupply S
                WHERE S.MaterialID = @LmMat2
                  AND S.OrganizeID = @LmOrg2
                  AND S.RemainQty > 0
                ORDER BY S.OrderDate ASC, S.OrderID ASC;

                IF @LmAsmOID IS NULL OR @LmAsmRemain <= 0
                    BREAK;

                SET @LmTake = CASE WHEN @LmOwe <= @LmAsmRemain THEN @LmOwe ELSE @LmAsmRemain END;

                INSERT INTO #LiveMicPair
                (
                    PackProcessPlanID, PackOrderID, PackLineID, PackViewSort, PackStartDate,
                    AsmOrderID, AsmProcessPlanID, AsmProcessID, MaterialID, OrganizeID,
                    AllocPlanQty, IsLock, LockPlanQty, HasQty, LineID, ViewSort, Extend1
                )
                VALUES
                (
                    @LmPackPP, @LmPackOID, @LmPackLine, @LmPackVS, @LmPackStart,
                    @LmAsmOID, @LmAsmPP, @LmAsmProc, @LmMat2, @LmOrg2,
                    @LmTake, @LmIsLock, @LmLockPlan, @LmHasQty, @LmLine, @LmVS, @LmExt
                );

                UPDATE #LiveMicAsmSupply
                SET RemainQty = RemainQty - @LmTake
                WHERE OrderID = @LmAsmOID;

                SET @LmOwe = @LmOwe - @LmTake;
            END

            UPDATE #LiveMicDemand
            SET RemainDemandQty = @LmOwe
            WHERE DemandRn = @LmDRn;
        END

        SET @LmDRn += 1;
    END;

    /* 同组装工单多包装分配：合并 PlanQty，Pre 取分配量最大的包装 */
    IF OBJECT_ID('tempdb..#LiveMicPairMerged') IS NOT NULL DROP TABLE #LiveMicPairMerged;
    SELECT
        P.AsmOrderID,
        MAX(P.AsmProcessPlanID) AS AsmProcessPlanID,
        MAX(P.AsmProcessID) AS AsmProcessID,
        MAX(P.MaterialID) AS MaterialID,
        MAX(P.OrganizeID) AS OrganizeID,
        SUM(P.AllocPlanQty) AS AllocPlanQty,
        MAX(P.IsLock) AS IsLock,
        MAX(P.LockPlanQty) AS LockPlanQty,
        MAX(P.HasQty) AS HasQty,
        MAX(P.LineID) AS LineID,
        MAX(P.ViewSort) AS ViewSort,
        MAX(P.Extend1) AS Extend1,
        (
            SELECT TOP 1 X.PackProcessPlanID
            FROM #LiveMicPair X
            WHERE X.AsmOrderID = P.AsmOrderID
            ORDER BY X.AllocPlanQty DESC, X.PackProcessPlanID
        ) AS PackProcessPlanID,
        (
            SELECT TOP 1 X.PackLineID
            FROM #LiveMicPair X
            WHERE X.AsmOrderID = P.AsmOrderID
            ORDER BY X.AllocPlanQty DESC, X.PackProcessPlanID
        ) AS PackLineID,
        (
            SELECT TOP 1 X.PackViewSort
            FROM #LiveMicPair X
            WHERE X.AsmOrderID = P.AsmOrderID
            ORDER BY X.AllocPlanQty DESC, X.PackProcessPlanID
        ) AS PackViewSort,
        (
            SELECT TOP 1 X.PackStartDate
            FROM #LiveMicPair X
            WHERE X.AsmOrderID = P.AsmOrderID
            ORDER BY X.AllocPlanQty DESC, X.PackProcessPlanID
        ) AS PackStartDate
    INTO #LiveMicPairMerged
    FROM #LiveMicPair P
    GROUP BY P.AsmOrderID;

    /* 计划数：HasQty 托底后再封顶组装工单 Qty */
    UPDATE M
    SET M.AllocPlanQty = CASE
                             WHEN ISNULL(O.Qty, 0) > 0
                             THEN CASE
                                      WHEN (
                                               CASE
                                                   WHEN ISNULL(M.HasQty, 0) > ISNULL(M.AllocPlanQty, 0)
                                                   THEN ISNULL(M.HasQty, 0)
                                                   ELSE ISNULL(M.AllocPlanQty, 0)
                                               END
                                           ) > ISNULL(O.Qty, 0)
                                      THEN ISNULL(O.Qty, 0)
                                      ELSE CASE
                                               WHEN ISNULL(M.HasQty, 0) > ISNULL(M.AllocPlanQty, 0)
                                               THEN ISNULL(M.HasQty, 0)
                                               ELSE ISNULL(M.AllocPlanQty, 0)
                                           END
                                  END
                             ELSE CASE
                                      WHEN ISNULL(M.HasQty, 0) > ISNULL(M.AllocPlanQty, 0)
                                      THEN ISNULL(M.HasQty, 0)
                                      ELSE ISNULL(M.AllocPlanQty, 0)
                                  END
                         END
    FROM #LiveMicPairMerged M
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = M.AsmOrderID;

    /* UPDATE 已有组装工序计划 */
    UPDATE PP
    SET
        PP.ProcessPlanIDPre = M.PackProcessPlanID,
        PP.Extend1 = CASE
                         WHEN PP.Extend1 = N'手工计划'
                              AND EXISTS (
                                     SELECT 1
                                     FROM dbo.APS_Process PrMan WITH (NOLOCK)
                                     WHERE PrMan.ProcessID = PP.ProcessID
                                       AND PrMan.Remark2 = N'手动'
                                  )
                         THEN PP.Extend1
                         ELSE N'前工序计划'
                     END,
        PP.LeadDay = -3,
        PP.PCStartDate = CASE
                             WHEN M.PackStartDate IS NULL THEN PP.PCStartDate
                             ELSE CAST(DATEADD(DAY, -3, M.PackStartDate) AS DATE)
                         END,
        PP.ProductionStatus = CASE WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.ProductionStatus ELSE 21 END,
        PP.ViewSort = CASE
                          WHEN ISNULL(PP.IsLock, 0) = 1 AND PP.ViewSort > 0 THEN PP.ViewSort
                          WHEN M.PackViewSort IS NOT NULL THEN M.PackViewSort
                          ELSE PP.ViewSort
                      END,
        PP.SystemViewSort = CASE
                                WHEN 1 = 0 THEN PP.SystemViewSort
                                WHEN M.PackViewSort IS NOT NULL THEN M.PackViewSort
                                ELSE PP.SystemViewSort
                            END,
        /* 直播麦组装线：本单Extend15 → 优先拉体 → 同料历史Extend15 → 可做线；禁止抄包装线 */
        PP.LineID = CASE
                        WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.LineID
                        ELSE ISNULL(LmLine.OrganizeID, PP.LineID)
                    END,
        PP.WorkShopID = CASE
                            WHEN ISNULL(PP.IsLock, 0) = 1 THEN PP.WorkShopID
                            ELSE ISNULL(LmLine.ParentID, PP.WorkShopID)
                        END,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #LiveMicPairMerged M
            ON M.AsmProcessPlanID = PP.ProcessPlanID
    OUTER APPLY (
        SELECT TOP 1 X.OrganizeID, X.ParentID
        FROM (
            SELECT 1 AS OrdPri, Org.OrganizeID, Org.ParentID
            FROM dbo.APS_Order Ord WITH (NOLOCK)
            INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                    ON Org.OrganizeName = Ord.Extend15
                   AND ISNULL(Org.Status, 0) = 1
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
            WHERE Ord.OrderID = PP.OrderID
              AND Ord.Extend15 <> ''
            UNION ALL
            SELECT 2, Org.OrganizeID, Org.ParentID
            FROM dbo.APS_SchedulingSpecial SS WITH (NOLOCK)
            INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                    ON Org.OrganizeID = SS.OrganizeID
                   AND ISNULL(Org.Status, 0) = 1
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
            WHERE SS.MaterialID = M.MaterialID
              AND SS.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
            UNION ALL
            SELECT 3, B.OrganizeID, B.ParentID
            FROM (
                SELECT TOP 1 Org.OrganizeID, Org.ParentID
                FROM dbo.APS_Order A WITH (NOLOCK)
                INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                        ON Org.OrganizeName = A.Extend15
                       AND ISNULL(Org.Status, 0) = 1
                INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                        ON OP.OrganizeID = Org.OrganizeID
                       AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                WHERE A.DataSource = N'APS工单'
                  AND A.MaterialID = M.MaterialID
                  AND A.Extend15 <> ''
                ORDER BY A.OrderDate DESC, A.OrderID DESC
            ) B
            UNION ALL
            SELECT 4, Org.OrganizeID, Org.ParentID
            FROM dbo.Dev_Organize Org WITH (NOLOCK)
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
            WHERE ISNULL(Org.Status, 0) = 1
        ) X
        ORDER BY X.OrdPri, X.OrganizeID
    ) LmLine
    WHERE M.AsmProcessPlanID IS NOT NULL;

    UPDATE PP
    SET
        PP.PlanQty = CASE
                         WHEN ISNULL(PP.LockPlanQty, 0) = 1
                              AND ISNULL(PP.PlanQty, 0) > 0
                         THEN PP.PlanQty
                         ELSE M.AllocPlanQty
                     END,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #LiveMicPairMerged M
            ON M.AsmProcessPlanID = PP.ProcessPlanID
    WHERE M.AsmProcessPlanID IS NOT NULL
      AND (
            ISNULL(PP.LockPlanQty, 0) = 0
         OR ISNULL(PP.PlanQty, 0) = 0
          );

    /* INSERT：无工序计划的组装工单 */
    INSERT INTO dbo.APS_ProcessPlan
    (
        OrderID, MaterialID, ProcessID, LineNum, LineID, WorkShopID,
        PlanQty, ViewSort, SystemViewSort, ProductionStatus,
        Extend1, ProcessPlanIDPre, LeadDay, PCStartDate,
        CreatedBy, CreatedByName, CreatedOn, ModifiedBy, ModifiedByName, ModifyedOn
    )
    SELECT
        M.AsmOrderID,
        M.MaterialID,
        ISNULL(NULLIF(M.AsmProcessID, ''), N'P2507310004'),
        ISNULL(O.LineNum, 1),
        LmIns.OrganizeID,
        LmIns.ParentID,
        M.AllocPlanQty,
        M.PackViewSort,
        M.PackViewSort,
        21,
        N'前工序计划',
        M.PackProcessPlanID,
        -3,
        CASE WHEN M.PackStartDate IS NULL THEN NULL ELSE CAST(DATEADD(DAY, -3, M.PackStartDate) AS DATE) END,
        @Account,
        @AccountName,
        @Now,
        @Account,
        @AccountName,
        @Now
    FROM #LiveMicPairMerged M
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = M.AsmOrderID
    OUTER APPLY (
        SELECT TOP 1 X.OrganizeID, X.ParentID
        FROM (
            SELECT 1 AS OrdPri, Org.OrganizeID, Org.ParentID
            FROM dbo.Dev_Organize Org WITH (NOLOCK)
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(M.AsmProcessID, N''), N'P2507310004')
            WHERE Org.OrganizeName = O.Extend15
              AND ISNULL(Org.Status, 0) = 1
              AND O.Extend15 <> ''
            UNION ALL
            SELECT 2, Org.OrganizeID, Org.ParentID
            FROM dbo.APS_SchedulingSpecial SS WITH (NOLOCK)
            INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                    ON Org.OrganizeID = SS.OrganizeID
                   AND ISNULL(Org.Status, 0) = 1
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(M.AsmProcessID, N''), N'P2507310004')
            WHERE SS.MaterialID = M.MaterialID
              AND SS.ProcessID = ISNULL(NULLIF(M.AsmProcessID, N''), N'P2507310004')
            UNION ALL
            SELECT 3, B.OrganizeID, B.ParentID
            FROM (
                SELECT TOP 1 Org.OrganizeID, Org.ParentID
                FROM dbo.APS_Order A WITH (NOLOCK)
                INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                        ON Org.OrganizeName = A.Extend15
                       AND ISNULL(Org.Status, 0) = 1
                INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                        ON OP.OrganizeID = Org.OrganizeID
                       AND OP.ProcessID = ISNULL(NULLIF(M.AsmProcessID, N''), N'P2507310004')
                WHERE A.DataSource = N'APS工单'
                  AND A.MaterialID = M.MaterialID
                  AND A.Extend15 <> ''
                ORDER BY A.OrderDate DESC, A.OrderID DESC
            ) B
            UNION ALL
            SELECT 4, Org.OrganizeID, Org.ParentID
            FROM dbo.Dev_Organize Org WITH (NOLOCK)
            INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                    ON OP.OrganizeID = Org.OrganizeID
                   AND OP.ProcessID = ISNULL(NULLIF(M.AsmProcessID, N''), N'P2507310004')
            WHERE ISNULL(Org.Status, 0) = 1
        ) X
        ORDER BY X.OrdPri, X.OrganizeID
    ) LmIns
    WHERE M.AsmProcessPlanID IS NULL
      AND NOT EXISTS (
            SELECT 1 FROM dbo.APS_ProcessPlan X WITH (NOLOCK)
            WHERE X.OrderID = M.AsmOrderID
              AND X.ProductionStatus <> 26
        );


    /* ---------- 直播麦组装分线收口：本单Extend15→优先拉体→历史Extend15→可做线（全量）----------
       对齐 APS20260821/P_自动分配线；禁止抄包装线
       创建人：廖尚华-AI生成 2026-11-21 */
    UPDATE PP
    SET    PP.LineID = Pick.OrganizeID,
           PP.WorkShopID = Pick.ParentID,
           PP.ModifyedOn = @Now,
           PP.ModifiedBy = @Account,
           PP.ModifiedByName = @AccountName
    FROM   dbo.APS_ProcessPlan PP
           INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                   ON O.OrderID = PP.OrderID
                  AND O.DataSource = N'APS工单'
           INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
                   ON PG.ProcessGroupID = O.ProcessGroupID
                  AND PG.ProcessGroupName = N'直播麦组装'
           CROSS APPLY (
               SELECT TOP 1 X.OrganizeID, X.ParentID
               FROM (
                   SELECT 1 AS OrdPri, Org.OrganizeID, Org.ParentID
                   FROM dbo.Dev_Organize Org WITH (NOLOCK)
                   INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)                           ON OP.OrganizeID = Org.OrganizeID
                          AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                   WHERE Org.OrganizeName = O.Extend15
                     AND ISNULL(Org.Status, 0) = 1
                     AND O.Extend15 <> ''
                   UNION ALL
                   SELECT 2, Org.OrganizeID, Org.ParentID
                   FROM dbo.APS_SchedulingSpecial SS WITH (NOLOCK)
                   INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                           ON Org.OrganizeID = SS.OrganizeID
                          AND ISNULL(Org.Status, 0) = 1
                   INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                           ON OP.OrganizeID = Org.OrganizeID
                          AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                   WHERE SS.MaterialID = O.MaterialID
                     AND SS.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                   UNION ALL
                   SELECT 3, B.OrganizeID, B.ParentID
                   FROM (
                       SELECT TOP 1 Org.OrganizeID, Org.ParentID
                       FROM dbo.APS_Order A WITH (NOLOCK)
                       INNER JOIN dbo.Dev_Organize Org WITH (NOLOCK)
                               ON Org.OrganizeName = A.Extend15
                              AND ISNULL(Org.Status, 0) = 1
                       INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                               ON OP.OrganizeID = Org.OrganizeID
                              AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                       WHERE A.DataSource = N'APS工单'
                         AND A.MaterialID = O.MaterialID
                         AND A.Extend15 <> ''
                       ORDER BY A.OrderDate DESC, A.OrderID DESC
                   ) B
                   UNION ALL
                   SELECT 4, Org.OrganizeID, Org.ParentID
                   FROM dbo.Dev_Organize Org WITH (NOLOCK)
                   INNER JOIN dbo.APS_OrganizeProcessID OP WITH (NOLOCK)
                           ON OP.OrganizeID = Org.OrganizeID
                          AND OP.ProcessID = ISNULL(NULLIF(PP.ProcessID, N''), N'P2507310004')
                   WHERE ISNULL(Org.Status, 0) = 1
               ) X
               ORDER BY X.OrdPri, X.OrganizeID
           ) Pick
    WHERE  ISNULL(PP.IsLock, 0) = 0
           AND PP.ProductionStatus <> 26
           AND ISNULL(PP.PlanQty, 0) > 0
           AND Pick.OrganizeID IS NOT NULL
           AND ISNULL(PP.LineID, 0) <> Pick.OrganizeID;
    /* 直播麦组装本轮分到：工单 26→21 */
    UPDATE O
    SET O.ProductionStatus = 21,
        O.ModifyedOn = @Now,
        O.ModifiedBy = @Account,
        O.ModifiedByName = @AccountName
    FROM dbo.APS_Order O
    WHERE O.ProductionStatus = 26
      AND EXISTS (
            SELECT 1
            FROM #LiveMicPairMerged M
            WHERE M.AsmOrderID = O.OrderID
              AND M.AllocPlanQty > 0
          );

    /* 本轮未分到的直播麦组装：同 5b 退回口径（仅 Remark2=自动 才退）
       变更：2026-11-21 廖尚华-AI生成 仅备注2为空或直播麦且本轮有#LiveMicPack时才清；禁止大康重算借IsAll清直播麦 */
    IF OBJECT_ID('tempdb..#LiveMicCleared') IS NOT NULL DROP TABLE #LiveMicCleared;
    SELECT PP.ProcessPlanID
    INTO #LiveMicCleared
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
           AND PG.ProcessGroupName = N'直播麦组装'
    INNER JOIN dbo.APS_Process Pr WITH (NOLOCK)
            ON Pr.ProcessID = PP.ProcessID
           AND Pr.Remark2 = N'自动'
    WHERE PP.ProductionStatus <> 26
      AND O.DataSource = N'APS工单'
      AND PP.Extend1 IN (N'后工序计划', N'前工序计划', N'联动计划')
      AND ISNULL(PP.IsLock, 0) = 0
      AND ISNULL(PP.HasQty, 0) = 0
      AND (
            PP.ProcessPlanIDPre IS NULL
         OR (
                PP.ProcessPlanIDPre IS NOT NULL
            AND NOT EXISTS (
                    SELECT 1 FROM #LiveMicPairMerged M
                    WHERE M.AsmProcessPlanID = PP.ProcessPlanID
                       OR (M.AsmProcessPlanID IS NULL AND M.AsmOrderID = PP.OrderID)
                )
            )
          )
      AND (
            @ProcessGroupRemark2 = N''
         OR @ProcessGroupRemark2 = N'直播麦'
          )
      AND EXISTS (SELECT 1 FROM #LiveMicPack)
      AND ISNULL(O.CompletionStatus, 0) = 0;

    IF OBJECT_ID(N'dbo.APS_OrderOperateLog', N'U') IS NOT NULL
       AND EXISTS (SELECT 1 FROM #LiveMicCleared)
    BEGIN
        INSERT INTO dbo.APS_OrderOperateLog
        (
            OrderID, OrderNo, OrganizeID, OperateType, OperateLog,
            Status, CreatedBy, CreatedByName, CreatedOn, SyncDatetime, DataSource, Remark1, Remark2
        )
        SELECT O.OrderID,
               O.OrderNo,
               O.MFGOrganizeID,
               N'工序计划退回',
               N'P_计划排产自动分配(自动退回-直播麦)：未挂组装；行号='
               + ISNULL(CONVERT(NVARCHAR(20), O.LineNum), N'')
               + N'/计划行=' + ISNULL(CONVERT(NVARCHAR(20), PP.LineNum), N'')
               + N'；ProcessPlanID=' + CONVERT(NVARCHAR(20), PP.ProcessPlanID)
               + N'；ProductionStatus '
               + ISNULL(CONVERT(NVARCHAR(10), PP.ProductionStatus), N'NULL')
               + N' → 26'
               + N'；Extend1 '
               + ISNULL(PP.Extend1, N'空')
               + N' → 空'
               + N'；ProcessPlanIDPre '
               + ISNULL(CONVERT(NVARCHAR(20), PP.ProcessPlanIDPre), N'空')
               + N' → 空'
               + N'；LineID '
               + ISNULL(CONVERT(NVARCHAR(20), PP.LineID), N'空')
               + N' → 空'
               + N'；ViewSort '
               + ISNULL(CONVERT(NVARCHAR(20), PP.ViewSort), N'空')
               + N' → 空'
               + N'；PlanQty=' + ISNULL(CONVERT(NVARCHAR(40), CONVERT(DECIMAL(18, 4), PP.PlanQty)), N''),
               1,
               @Account,
               @AccountName,
               @Now,
               @Now,
               O.DataSource,
               NULL,
               CONVERT(NVARCHAR(50), PP.ProcessPlanID)
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN #LiveMicCleared C
                ON C.ProcessPlanID = PP.ProcessPlanID
        INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                ON O.OrderID = PP.OrderID;
    END

    UPDATE PP
    SET
        PP.ProductionStatus = 26,
        PP.Extend1 = NULL,
        PP.PCStartDate = NULL,
        PP.ProcessPlanIDPre = NULL,
        /*APS20261127未分到保留线体，只清ViewSort*/
        PP.ViewSort = NULL,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN #LiveMicCleared C
            ON C.ProcessPlanID = PP.ProcessPlanID;

    DELETE DP
    FROM dbo.APS_DayPlan DP
    INNER JOIN #LiveMicCleared C
            ON C.ProcessPlanID = DP.ProcessPlanID
    WHERE DP.PlanDay >= @Today;

    /* 分配过程日志：配对成功 + 跳过原因（未领=0 / 欠数被库存在制抵完 / 无组装供应） */
    IF OBJECT_ID(N'dbo.APS_计划排产分配过程', N'U') IS NOT NULL
       AND (
            EXISTS (SELECT 1 FROM #LiveMicPair)
         OR EXISTS (SELECT 1 FROM #LiveMicPack)
          )
    BEGIN
        SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0);

        IF EXISTS (SELECT 1 FROM #LiveMicPair)
        BEGIN
            INSERT INTO dbo.APS_计划排产分配过程
            (
                RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
                OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
                DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
            )
            SELECT
                @RunBatchID, @Now, @Account,
                @StepNo + ROW_NUMBER() OVER (ORDER BY P.PairRn),
                N'LiveMic',
                N'直播麦组装',
                O.SourceOrderNoMerge,
                P.AsmOrderID,
                O.OrderNo,
                O.LineNum,
                P.AsmProcessPlanID,
                P.PackProcessPlanID,
                P.PairRn,
                NULL,
                P.AllocPlanQty,
                NULL,
                NULL,
                O.Qty,
                NULL,
                P.AllocPlanQty,
                N'欠数=UnIssuedQty-库存-在制；跨销售单按料+组织+下单日'
            FROM #LiveMicPair P
            INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                    ON O.OrderID = P.AsmOrderID;

            SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0);
        END;

        /* 已进包装锚点但本轮未分到组装的包装：写跳过说明（过程页可见） */
        IF OBJECT_ID('tempdb..#LiveMicSkip') IS NOT NULL DROP TABLE #LiveMicSkip;
        SELECT
            L.PackProcessPlanID,
            L.PackOrderID,
            L.PackPlanQty,
            CASE
                WHEN NOT EXISTS (
                         SELECT 1 FROM #LiveMicDemand D
                         WHERE D.PackProcessPlanID = L.PackProcessPlanID
                     )
                    THEN N'跳过：组装料BOM未领UnIssuedQty=0（已领完/无未领/无自制组装料）'
                WHEN ISNULL((
                         SELECT SUM(ISNULL(D.OweQty, 0))
                         FROM #LiveMicDemand D
                         WHERE D.PackProcessPlanID = L.PackProcessPlanID
                     ), 0) <= 0
                    THEN N'跳过：未领已被配套库存/在制抵完，欠数=0'
                ELSE N'跳过：有欠数但无可用组装供应（料+组织+下单日）'
            END AS SkipRemark
        INTO #LiveMicSkip
        FROM #LiveMicPack L
        WHERE NOT EXISTS (
                  SELECT 1 FROM #LiveMicPair P
                  WHERE P.PackProcessPlanID = L.PackProcessPlanID
              );

        IF EXISTS (SELECT 1 FROM #LiveMicSkip)
        BEGIN
            INSERT INTO dbo.APS_计划排产分配过程
            (
                RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
                OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
                DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
            )
            SELECT
                @RunBatchID, @Now, @Account,
                @StepNo + ROW_NUMBER() OVER (ORDER BY S.PackProcessPlanID),
                N'LiveMic',
                N'直播麦跳过',
                O.SourceOrderNoMerge,
                S.PackOrderID,
                O.OrderNo,
                O.LineNum,
                S.PackProcessPlanID,
                S.PackProcessPlanID,
                NULL,
                NULL,
                0,
                0,
                NULL,
                O.Qty,
                NULL,
                0,
                S.SkipRemark
            FROM #LiveMicSkip S
            INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                    ON O.OrderID = S.PackOrderID;
        END;
    END


    /* 变更：2026-10-11 廖尚华-AI生成 底座/前加工/包装/直播麦组装：Pre 有值则 ViewSort 跟 Pre；锁定仅当已有序号才跳过 */
    UPDATE PP
    SET    PP.ViewSort = PrePP.ViewSort,
           PP.ModifyedOn = @Now,
           PP.ModifiedBy = @Account,
           PP.ModifiedByName = @AccountName
    FROM   dbo.APS_ProcessPlan PP
           INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                   ON O.OrderID = PP.OrderID
           INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
                   ON PG.ProcessGroupID = O.ProcessGroupID
           INNER JOIN dbo.APS_ProcessPlan PrePP WITH (NOLOCK)
                   ON PrePP.ProcessPlanID = PP.ProcessPlanIDPre
    WHERE  O.DataSource = N'APS工单'
           AND PP.ProcessPlanIDPre IS NOT NULL
           AND PrePP.ViewSort IS NOT NULL
           AND (ISNULL(PP.IsLock, 0) = 0 OR PP.ViewSort IS NULL OR PP.ViewSort <= 0)
           AND (
                 PG.ProcessGroupName IN (N'底座', N'前加工', N'直播麦组装')
              OR PG.ProcessGroupName LIKE N'%包装%'
               );
        END

/* ---------- 5b2) 已撤销(2026-11-22)：不再把系统自动补充行的日产改挂到保留行 ----------
       报工明细留在原 ProcessPlanID；避免计划/报工分行错位与 HasQty 虚挂。 */

    /* ---------- 厂内转委外(分配后)：子工序 Pre 仍挂已结案厂内组装 → 改挂唯一委外组装 ----------
       瀑布写 Pre 后可能仍指向旧厂内；二次改挂后再进其他计划重算。
       创建人：廖尚华-AI生成 2026-11-21 */
    UPDATE Rel
    SET    Rel.ProcessPlanIDPre = Asm.NewAsmPlanID,
           Rel.MasterPlanID     = Asm.NewAsmPlanID,
           Rel.Extend7 = CASE
                             WHEN Rel.Extend7 IS NULL OR Rel.Extend7 = N''
                               THEN CAST(Asm.NewAsmPlanID AS NVARCHAR(50))
                             WHEN ISNUMERIC(Rel.Extend7) = 1
                              AND CONVERT(BIGINT, Rel.Extend7) IN (
                                    Asm.OldAsmPlanID,
                                    ISNULL(Rel.ProcessPlanIDPre, -1),
                                    ISNULL(Rel.MasterPlanID, -1)
                                  )
                               THEN CAST(Asm.NewAsmPlanID AS NVARCHAR(50))
                             ELSE Rel.Extend7
                         END,
           Rel.ModifyedOn       = @Now,
           Rel.ModifiedBy       = @Account,
           Rel.ModifiedByName   = @AccountName
    FROM   dbo.APS_ProcessPlan Rel
           INNER JOIN dbo.APS_Order ORel WITH (NOLOCK)
                   ON ORel.OrderID = Rel.OrderID
                  AND ORel.DataSource = N'APS工单'
                  AND ISNULL(ORel.CompletionStatus, 0) = 0
                  AND ORel.ProcessGroupID IN (
                         N'P2507310001',
                         N'P2507310003',
                         N'P2507310005'
                      )
           INNER JOIN dbo.APS_ProcessPlan OldAsm WITH (NOLOCK)
                   ON OldAsm.ProcessPlanID = Rel.ProcessPlanIDPre
           INNER JOIN dbo.APS_Order OOld WITH (NOLOCK)
                   ON OOld.OrderID = OldAsm.OrderID
                  AND OOld.DataSource = N'APS工单'
                  AND OOld.OrderType = N'厂内'
                  AND ISNULL(OOld.CompletionStatus, 0) = 1
           CROSS APPLY (
               SELECT
                   MIN(ww.ProcessPlanID) AS NewAsmPlanID,
                   OldAsm.ProcessPlanID  AS OldAsmPlanID,
                   COUNT(*)              AS HitCnt
               FROM dbo.APS_ProcessPlan ww WITH (NOLOCK)
               INNER JOIN dbo.APS_Order oww WITH (NOLOCK)
                       ON oww.OrderID = ww.OrderID
                      AND oww.DataSource = N'APS工单'
                      AND oww.OrderType = N'委外'
                      AND ISNULL(oww.CompletionStatus, 0) = 0
                      AND oww.ProcessGroupID IN (
                             N'P2507310006',
                             N'P2508210001',
                             N'P2508210002'
                          )
               WHERE ww.ProcessPlanID <> Rel.ProcessPlanID
                 AND ISNULL(ww.PlanQty, 0) > 0
                 AND (
                       (ww.ParentPlanID IS NOT NULL AND ww.ParentPlanID = OldAsm.ProcessPlanID)
                    OR (ww.ERPID IS NOT NULL AND ww.ERPID <> N''
                        AND ISNUMERIC(ww.ERPID) = 1
                        AND CONVERT(BIGINT, ww.ERPID) = OldAsm.ProcessPlanID)
                     )
           ) Asm
    WHERE  ISNULL(Rel.IsLock, 0) = 0
           AND Rel.ProcessPlanIDPre IS NOT NULL
           AND Asm.HitCnt = 1
           AND Asm.NewAsmPlanID IS NOT NULL
           AND ISNULL(Rel.ProcessPlanIDPre, -1) <> Asm.NewAsmPlanID;
    /* ---------- 5c) 分配完成后：先压缩/补齐 PlanQty，再其他计划重算 ----------
       必须先 EXEC P_自动把没有排完的订单生成计划（压缩系统自动补充行 PlanQty），
       再重算日计划；否则日计划按压缩前虚高 OweQty 写出（如 19196：日 2500、计划后压到 400）。
       变更：2026-11-22 廖尚华-AI生成 */
    EXEC [dbo].[P_自动把没有排完的订单生成计划];

    EXEC [dbo].[P_新组装计划自动重算含前后工序]
        /*APS20261127性能IsAll跟随*/ 
        1,
        'system',
        N'其他计划',
        0,
        '',
        @ProcessGroupRemark2;

    /* ---------- 5d) 售后日计划分完为止（包装/底座/前加工）----------
       工序计划 PlanQty 已按工单量；5c 重算日计划仍按组装日平移，只写出组装那天的量。
       售后：未完成 − 已有日计划，尾数加在最后一天。
       变更：2026-11-16 廖尚华-AI生成 底座/前加工与包装同口径 */
    IF OBJECT_ID('tempdb..#PackAfterSaleDay') IS NOT NULL DROP TABLE #PackAfterSaleDay;
    SELECT
        PP.ProcessPlanID,
        PP.OrderID,
        PP.MaterialID,
        PP.LineID,
        PP.Capacity,
        PP.Extend1,
        CAST(CASE
                 WHEN ISNULL(PP.PlanQty, 0) > ISNULL(PP.HasQty, 0)
                 THEN ISNULL(PP.PlanQty, 0) - ISNULL(PP.HasQty, 0)
                 ELSE 0
             END AS DECIMAL(18, 4)) AS OweQty
    INTO #PackAfterSaleDay
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
            ON PG.ProcessGroupID = O.ProcessGroupID
    LEFT JOIN dbo.APS_ProcessPlan Asm WITH (NOLOCK)
           ON Asm.ProcessPlanID = PP.ProcessPlanIDPre
    WHERE O.DataSource = N'APS工单'
      AND (
            (PG.ProcessGroupName LIKE N'%包装%' AND PG.ProcessGroupName <> N'直播麦包装')
         OR PG.ProcessGroupName IN (N'底座', N'前加工') /*APS20261127组装不进Child*/
          )
      AND PP.ProductionStatus <> 26
      AND ISNULL(PP.LockDayPlanQty, 0) = 0
      AND ISNULL(PP.NoScheduling, 0) = 0
      AND ISNULL(PP.PlanQty, 0) > ISNULL(PP.HasQty, 0)
      AND (
            PP.Remark1 LIKE N'%售后%'
         OR PP.Remark2 LIKE N'%售后%'
         OR Asm.Remark1 LIKE N'%售后%'
         OR Asm.Remark2 LIKE N'%售后%'
          )
      AND (
            @IsAll = 1
         OR O.SourceOrderNoMerge IN (SELECT A.SourceOrderNoMerge FROM #Asm A)
          );

    IF EXISTS (SELECT 1 FROM #PackAfterSaleDay)
    BEGIN
        IF OBJECT_ID('tempdb..#PackAfterSaleTail') IS NOT NULL DROP TABLE #PackAfterSaleTail;
        SELECT
            T.ProcessPlanID,
            T.OrderID,
            T.MaterialID,
            T.LineID,
            T.Capacity,
            T.Extend1,
            T.OweQty,
            CAST(ISNULL(P.Placed, 0) AS DECIMAL(18, 4)) AS Placed,
            CAST(T.OweQty - ISNULL(P.Placed, 0) AS DECIMAL(18, 4)) AS TailQty,
            D.LastDay
        INTO #PackAfterSaleTail
        FROM #PackAfterSaleDay T
        OUTER APPLY (
            SELECT SUM(DP.PlanQty) AS Placed
            FROM dbo.APS_DayPlan DP WITH (NOLOCK)
            WHERE DP.ProcessPlanID = T.ProcessPlanID
              AND CAST(DP.PlanDay AS DATE) >= @Today
        ) P
        OUTER APPLY (
            SELECT MAX(CAST(DP.PlanDay AS DATE)) AS LastDay
            FROM dbo.APS_DayPlan DP WITH (NOLOCK)
            WHERE DP.ProcessPlanID = T.ProcessPlanID
              AND CAST(DP.PlanDay AS DATE) >= @Today
        ) D
        WHERE T.OweQty > ISNULL(P.Placed, 0);

        UPDATE DP
        SET DP.PlanQty = DP.PlanQty + T.TailQty,
            DP.ModifyedOn = @Now,
            DP.ModifiedBy = @Account,
            DP.ModifiedByName = @AccountName
        FROM dbo.APS_DayPlan DP
        INNER JOIN #PackAfterSaleTail T
                ON T.ProcessPlanID = DP.ProcessPlanID
               AND CAST(DP.PlanDay AS DATE) = T.LastDay
        WHERE T.TailQty > 0
          AND T.LastDay IS NOT NULL;

        INSERT INTO dbo.APS_DayPlan
        (
            OrderID, MaterialID, ProcessPlanID, LineID, PlanQty, Status,
            CreatedBy, CreatedByName, ModifiedBy, ModifiedByName, CreatedOn, ModifyedOn,
            Capacity, ExpectTime, PlanDay, StartTime, EndTime, WorkingTimesID, Extend2
        )
        SELECT
            T.OrderID,
            T.MaterialID,
            T.ProcessPlanID,
            T.LineID,
            T.TailQty,
            1,
            @Account,
            @AccountName,
            @Account,
            @AccountName,
            @Now,
            @Now,
            T.Capacity,
            NULL,
            ISNULL(T.LastDay, @Today),
            ISNULL(T.LastDay, @Today),
            ISNULL(T.LastDay, @Today),
            N'',
            ISNULL(T.Extend1, N'后工序计划')
        FROM #PackAfterSaleTail T
        WHERE T.TailQty > 0
          AND NOT EXISTS (
                SELECT 1
                FROM dbo.APS_DayPlan DP WITH (NOLOCK)
                WHERE DP.ProcessPlanID = T.ProcessPlanID
                  AND CAST(DP.PlanDay AS DATE) = ISNULL(T.LastDay, @Today)
              );
    END

        /*APS20261127联动跟抄末尾*/
/* ---------- 5b) 联动计划日数量：跟组装同日同量 ----------
       目标量 TargetQty：
         - 联动未完成 <= 组装日计划合计 → 按未完成
         - 联动未完成 > 组装合计：组装 Remark1 含售后 → 排满未完成；否则按组装合计
       逐日从组装日计划（>=今天）扣放；售后仍有尾数则加在最后一天
    */
    IF OBJECT_ID('tempdb..#LinkDay') IS NOT NULL DROP TABLE #LinkDay;
    SELECT
        PP.ProcessPlanID,
        PP.OrderID,
        PP.MaterialID,
        PP.LineID,
        PP.Capacity,
        PP.ProcessPlanIDPre AS AsmProcessPlanID,
        CAST(CASE
                 WHEN ISNULL(PP.PlanQty, 0) > ISNULL(PP.HasQty, 0)
                 THEN ISNULL(PP.PlanQty, 0) - ISNULL(PP.HasQty, 0)
                 ELSE 0
             END AS DECIMAL(18, 4)) AS ChildOwe,
        CASE WHEN Asm.Remark1 LIKE N'%售后%' THEN 1 ELSE 0 END AS AsmIsAfterSale
    INTO #LinkDay
    FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
    INNER JOIN dbo.APS_ProcessPlan Asm WITH (NOLOCK)
            ON Asm.ProcessPlanID = PP.ProcessPlanIDPre
    INNER JOIN dbo.APS_Order O WITH (NOLOCK)
            ON O.OrderID = PP.OrderID
    WHERE PP.Extend1 = N'联动计划'
      AND PP.ProcessPlanIDPre IS NOT NULL
      AND ISNULL(PP.LockDayPlanQty, 0) = 0
      AND ISNULL(PP.NoScheduling, 0) = 0
      AND PP.ProductionStatus <> 26
      AND O.DataSource = N'APS工单'
      /*APS20261127联动跟抄末尾*/
            /*APS20261127联动按IsAll收口*/
      AND (
            @IsAll = 1
         OR O.SourceOrderNoMerge IN (SELECT A.SourceOrderNoMerge FROM #Asm A)
         OR PP.ProcessPlanIDPre IN (SELECT A.AsmProcessPlanID FROM #Asm A)
          )
AND ISNULL(PP.PlanQty, 0) > ISNULL(PP.HasQty, 0);

    IF EXISTS (SELECT 1 FROM #LinkDay)
    BEGIN
        /* 清今天及以后的联动日计划，重写 */
        DELETE DP
        FROM dbo.APS_DayPlan DP
        INNER JOIN #LinkDay L
                ON L.ProcessPlanID = DP.ProcessPlanID
        WHERE CAST(DP.PlanDay AS DATE) >= @Today;

        IF OBJECT_ID('tempdb..#AsmDay') IS NOT NULL DROP TABLE #AsmDay;
        SELECT
            DP.ProcessPlanID AS AsmProcessPlanID,
            CAST(DP.PlanDay AS DATE) AS PlanDay,
            CAST(SUM(DP.PlanQty) AS DECIMAL(18, 4)) AS DayQty,
            CAST(MAX(DP.ExpectTime) AS DECIMAL(18, 4)) AS ExpectTime
        INTO #AsmDay
        FROM dbo.APS_DayPlan DP WITH (NOLOCK)
        WHERE DP.ProcessPlanID IN (SELECT DISTINCT AsmProcessPlanID FROM #LinkDay)
          AND CAST(DP.PlanDay AS DATE) >= @Today
          AND ISNULL(DP.PlanQty, 0) > 0
        GROUP BY DP.ProcessPlanID, CAST(DP.PlanDay AS DATE);

        IF OBJECT_ID('tempdb..#AsmDayCum') IS NOT NULL DROP TABLE #AsmDayCum;
        SELECT
            A.AsmProcessPlanID,
            A.PlanDay,
            A.DayQty,
            A.ExpectTime,
            SUM(A.DayQty) OVER (
                PARTITION BY A.AsmProcessPlanID
                ORDER BY A.PlanDay
                ROWS UNBOUNDED PRECEDING
            ) AS CumQty,
            SUM(A.DayQty) OVER (PARTITION BY A.AsmProcessPlanID) AS AsmTotal
        INTO #AsmDayCum
        FROM #AsmDay A;

        IF OBJECT_ID('tempdb..#LinkTarget') IS NOT NULL DROP TABLE #LinkTarget;
        SELECT
            L.ProcessPlanID,
            L.OrderID,
            L.MaterialID,
            L.LineID,
            L.Capacity,
            L.AsmProcessPlanID,
            L.ChildOwe,
            L.AsmIsAfterSale,
            ISNULL(T.AsmTotal, 0) AS AsmTotal,
            CAST(CASE
                     WHEN L.ChildOwe <= ISNULL(T.AsmTotal, 0) THEN L.ChildOwe
                     WHEN L.AsmIsAfterSale = 1 THEN L.ChildOwe
                     ELSE ISNULL(T.AsmTotal, 0)
                 END AS DECIMAL(18, 4)) AS TargetQty
        INTO #LinkTarget
        FROM #LinkDay L
        OUTER APPLY (
            SELECT TOP 1 C.AsmTotal
            FROM #AsmDayCum C
            WHERE C.AsmProcessPlanID = L.AsmProcessPlanID
        ) T
        WHERE L.ChildOwe > 0;

        /* 按组装日计划逐日投放 */
        INSERT INTO dbo.APS_DayPlan
        (
            OrderID, MaterialID, ProcessPlanID, LineID, PlanQty, Status,
            CreatedBy, CreatedByName, ModifiedBy, ModifiedByName, CreatedOn, ModifyedOn,
            Capacity, ExpectTime, PlanDay, StartTime, EndTime, WorkingTimesID, Extend2
        )
        SELECT
            T.OrderID,
            T.MaterialID,
            T.ProcessPlanID,
            T.LineID,
            X.PlaceQty,
            1,
            @Account,
            @AccountName,
            @Account,
            @AccountName,
            @Now,
            @Now,
            T.Capacity,
            C.ExpectTime,
            C.PlanDay,
            C.PlanDay,
            C.PlanDay,
            N'',
            N'联动计划'
        FROM #LinkTarget T
        INNER JOIN #AsmDayCum C
                ON C.AsmProcessPlanID = T.AsmProcessPlanID
        CROSS APPLY (
            SELECT CAST(CASE
                            WHEN (C.CumQty - C.DayQty) >= T.TargetQty THEN 0
                            WHEN C.CumQty <= T.TargetQty THEN C.DayQty
                            ELSE T.TargetQty - (C.CumQty - C.DayQty)
                        END AS DECIMAL(18, 4)) AS PlaceQty
        ) X
        WHERE T.TargetQty > 0
          AND X.PlaceQty > 0;

        /* 售后：组装日计划用完仍有尾数 → 加在最后一天；无组装日则落今天 */
        IF OBJECT_ID('tempdb..#LinkTail') IS NOT NULL DROP TABLE #LinkTail;
        SELECT
            T.ProcessPlanID,
            T.OrderID,
            T.MaterialID,
            T.LineID,
            T.Capacity,
            T.TargetQty,
            CAST(ISNULL(P.Placed, 0) AS DECIMAL(18, 4)) AS Placed,
            CAST(T.TargetQty - ISNULL(P.Placed, 0) AS DECIMAL(18, 4)) AS TailQty,
            D.LastDay
        INTO #LinkTail
        FROM #LinkTarget T
        OUTER APPLY (
            SELECT SUM(DP.PlanQty) AS Placed
            FROM dbo.APS_DayPlan DP WITH (NOLOCK)
            WHERE DP.ProcessPlanID = T.ProcessPlanID
              AND CAST(DP.PlanDay AS DATE) >= @Today
        ) P
        OUTER APPLY (
            SELECT MAX(C.PlanDay) AS LastDay
            FROM #AsmDayCum C
            WHERE C.AsmProcessPlanID = T.AsmProcessPlanID
        ) D
        WHERE T.AsmIsAfterSale = 1
          AND T.TargetQty > ISNULL(P.Placed, 0);

        UPDATE DP
        SET DP.PlanQty = DP.PlanQty + T.TailQty,
            DP.ModifyedOn = @Now,
            DP.ModifiedBy = @Account,
            DP.ModifiedByName = @AccountName,
            DP.Extend2 = N'联动计划'
        FROM dbo.APS_DayPlan DP
        INNER JOIN #LinkTail T
                ON T.ProcessPlanID = DP.ProcessPlanID
               AND CAST(DP.PlanDay AS DATE) = T.LastDay
        WHERE T.TailQty > 0
          AND T.LastDay IS NOT NULL;

        INSERT INTO dbo.APS_DayPlan
        (
            OrderID, MaterialID, ProcessPlanID, LineID, PlanQty, Status,
            CreatedBy, CreatedByName, ModifiedBy, ModifiedByName, CreatedOn, ModifyedOn,
            Capacity, ExpectTime, PlanDay, StartTime, EndTime, WorkingTimesID, Extend2
        )
        SELECT
            T.OrderID,
            T.MaterialID,
            T.ProcessPlanID,
            T.LineID,
            T.TailQty,
            1,
            @Account,
            @AccountName,
            @Account,
            @AccountName,
            @Now,
            @Now,
            T.Capacity,
            NULL,
            ISNULL(T.LastDay, @Today),
            ISNULL(T.LastDay, @Today),
            ISNULL(T.LastDay, @Today),
            N'',
            N'联动计划'
        FROM #LinkTail T
        WHERE T.TailQty > 0
          AND NOT EXISTS (
                SELECT 1
                FROM dbo.APS_DayPlan DP WITH (NOLOCK)
                WHERE DP.ProcessPlanID = T.ProcessPlanID
                  AND CAST(DP.PlanDay AS DATE) = ISNULL(T.LastDay, @Today)
              );
    END

        -- 变更：2026-10-16 廖尚华-AI生成 锚点组装不写 PCStartDate


/* ---------- 5e) 包装 SystemViewSort：最后按 StartDate、原 SystemViewSort 排序后走号 ---------- */
    ;WITH PackSort AS
    (
        SELECT
            PP.ProcessPlanID,
            ROW_NUMBER() OVER (
                PARTITION BY CASE WHEN PP.LineID IS NULL THEN 0 ELSE PP.LineID END
                ORDER BY CASE WHEN PP.StartDate IS NULL THEN CONVERT(datetime, '99991231') ELSE PP.StartDate END,
                         CASE WHEN PP.SystemViewSort IS NULL THEN 2147483647 ELSE PP.SystemViewSort END,
                         PP.ProcessPlanID
            ) AS NewSort
        FROM dbo.APS_ProcessPlan PP WITH (NOLOCK)
        INNER JOIN dbo.APS_Order O WITH (NOLOCK)
                ON O.OrderID = PP.OrderID
        INNER JOIN dbo.APS_ProcessGroup PG WITH (NOLOCK)
                ON PG.ProcessGroupID = O.ProcessGroupID
        WHERE O.DataSource = N'APS工单'
          AND PG.ProcessGroupName LIKE N'%包装%'
          AND PG.ProcessGroupName <> N'直播麦包装'
          AND PP.ProductionStatus <> 26
          AND PP.ViewSort > 0
          AND (
                @IsAll = 1
             OR O.SourceOrderNoMerge IN (SELECT A.SourceOrderNoMerge FROM #Asm A)
              )
    )
    UPDATE PP
    SET PP.SystemViewSort = S.NewSort,
        PP.ModifyedOn = @Now,
        PP.ModifiedBy = @Account,
        PP.ModifiedByName = @AccountName
    FROM dbo.APS_ProcessPlan PP
    INNER JOIN PackSort S
            ON S.ProcessPlanID = PP.ProcessPlanID
    WHERE PP.SystemViewSort IS NULL
       OR PP.SystemViewSort <> S.NewSort;

    /* ---------- 6) 回报 ---------- */
    IF OBJECT_ID(N'dbo.APS_计划排产分配过程', N'U') IS NOT NULL
    BEGIN
        SET @StepNo = ISNULL((SELECT MAX(StepNo) FROM dbo.APS_计划排产分配过程 WHERE RunBatchID = @RunBatchID), 0) + 1;
        INSERT INTO dbo.APS_计划排产分配过程
        (
            RunBatchID, RunOn, Account, StepNo, StepType, ChildType, SourceOrderNoMerge,
            OrderID, OrderNo, LineNum, ProcessPlanID, AsmProcessPlanID,
            DemandRn, SupplyRn, TakeQty, RemainDemand, RemainSupply, OrderQty, AsmPlanQty, AllocPlanQty, Remark
        )
        VALUES
        (
            @RunBatchID, @Now, @Account, @StepNo, N'Summary', NULL, NULL,
            NULL, NULL, NULL, NULL, NULL,
            NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
            N'Asm=' + CAST((SELECT COUNT(*) FROM #Asm) AS NVARCHAR(20))
            + N';Pair=' + CAST((SELECT COUNT(*) FROM #Pair) AS NVARCHAR(20))
            + N';Clear=' + CAST((
                    (SELECT COUNT(*) FROM #ClearedPre)
                  + (SELECT COUNT(*) FROM #ClearedAutoQty)
                ) AS NVARCHAR(20))
            + N';Batch=' + CAST(@RunBatchID AS NVARCHAR(40))
        );
    END

    SELECT
        N'OK' AS ResultCode,
        N'底座/前加工/包装已按组装分配；直播麦包装已推组装' AS ResultMsg,
        @Today AS RunDate,
        (SELECT COUNT(*) FROM #Asm) AS AsmCnt,
        (SELECT COUNT(*) FROM #Pair) AS PairCnt,
        (SELECT COUNT(*) FROM #Pair WHERE ProcessPlanID IS NOT NULL) AS UpdateCnt,
        (SELECT COUNT(*) FROM #NeedIns) AS InsertOrderCnt,
        (SELECT COUNT(*) FROM #NeedLine) AS InsertLineCnt,
        (SELECT COUNT(*) FROM #ClearedPre)
      + (SELECT COUNT(*) FROM #ClearedAutoQty) AS ClearCnt,
        @RunBatchID AS RunBatchID;
END





