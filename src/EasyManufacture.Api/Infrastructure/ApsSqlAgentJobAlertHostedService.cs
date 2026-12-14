using System.Collections.Concurrent;
using System.Text;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Hosting;

namespace EasyManufacture.Api.Infrastructure;

/// <summary>
/// 轮询 SQL Agent 作业失败、作业超时、存储过程超时，推企业微信（超时/失败用 markdown warning 橙红）。
/// 防重：同一告警键 20 分钟内只推一次；满 20 分钟后若仍满足条件可再推。
/// 每天 11 点推上午汇报、16 点推下午汇报。
/// </summary>
internal sealed class ApsSqlAgentJobAlertHostedService : BackgroundService
{
    /// <summary>同一作业失败 / 同一超时过程，两次推送的最小间隔（分钟）。</summary>
    private const int RedupeMinutes = 20;
    /// <summary>上午汇报起始本地小时。</summary>
    private const int MorningReportHour = 11;
    /// <summary>下午汇报起始本地小时。</summary>
    private const int AfternoonReportHour = 16;

    private readonly IHttpClientFactory _httpClientFactory;
    private readonly ILogger<ApsSqlAgentJobAlertHostedService> _logger;
    /// <summary>告警键 → 上次成功推送 UTC。</summary>
    private readonly ConcurrentDictionary<string, DateTime> _lastPushUtc = new();

    public ApsSqlAgentJobAlertHostedService(
        IHttpClientFactory httpClientFactory,
        ILogger<ApsSqlAgentJobAlertHostedService> logger)
    {
        _httpClientFactory = httpClientFactory;
        _logger = logger;
    }

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        await Task.Delay(TimeSpan.FromSeconds(15), stoppingToken).ConfigureAwait(false);

        while (!stoppingToken.IsCancellationRequested)
        {
            var wait = TimeSpan.FromSeconds(60);
            try
            {
                var cfg = ApsSqlAgentJobAlertStore.Load();
                wait = TimeSpan.FromSeconds(cfg.PollSeconds);
                if (cfg.Enabled && ApsWeComRobot.IsValidWebhookUrl(cfg.WebhookUrl))
                    await CheckOnceAsync(cfg, stoppingToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "检测 SQL Agent 作业失败告警时出错");
            }

            try
            {
                await Task.Delay(wait, stoppingToken).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                break;
            }
        }
    }

    private async Task CheckOnceAsync(ApsSqlAgentJobAlertConfig cfg, CancellationToken stoppingToken)
    {
        string cs;
        try
        {
            cs = ApsDatabaseRestoreService.ReadConnectionString();
        }
        catch (Exception ex)
        {
            _logger.LogWarning("作业告警未启动：{Message}", ex.Message);
            return;
        }

        var (server, database) = ApsDatabaseRestoreService.ParseServerDatabase(cs);

        await using var conn = new SqlConnection(cs);
        await conn.OpenAsync(stoppingToken).ConfigureAwait(false);

        var organizeName = await ApsSqlAgentJobAlertStore.ReadCompanyOrganizeNameAsync(conn, stoppingToken)
            .ConfigureAwait(false);
        var project = ApsSqlAgentJobAlertStore.ResolveProjectName(cfg, server, database, organizeName);

        var http = _httpClientFactory.CreateClient("WeComWebhook");
        http.Timeout = TimeSpan.FromSeconds(15);

        // 即时告警任一步失败都不能挡住 11/16 点日报
        try
        {
            if (cfg.LastInstanceId <= 0)
            {
                var maxId = await ReadMaxInstanceIdAsync(conn, stoppingToken).ConfigureAwait(false);
                ApsSqlAgentJobAlertStore.UpdateLastInstanceId(maxId);
                cfg.LastInstanceId = maxId;
                _logger.LogInformation("作业告警已启用，从当前历史 instance_id={Id} 之后开始检测失败作业", maxId);
            }
            else
            {
                await PushJobFailuresAsync(cfg, conn, http, project, server, database, stoppingToken)
                    .ConfigureAwait(false);
            }

            await PushSapInterfaceFailureAsync(cfg, conn, http, project, server, database, stoppingToken)
                .ConfigureAwait(false);

            await PushLongRunningAsync(cfg, conn, http, project, server, database, stoppingToken)
                .ConfigureAwait(false);

            await PushLongRunningSqlAgentJobsAsync(cfg, conn, http, project, server, database, stoppingToken)
                .ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "作业告警即时检测失败，仍尝试日报");
        }

        await PushDailyReportAsync(cfg, conn, http, project, server, database, stoppingToken)
            .ConfigureAwait(false);
    }

    private async Task PushDailyReportAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        CancellationToken stoppingToken)
    {
        var now = DateTime.Now;
        if (now.Hour < MorningReportHour)
            return;

        var today = now.ToString("yyyy-MM-dd");
        // 11 点起可发上午；16 点起可发下午（若上午漏发则先补上午再发下午）
        var needMorning = now.Hour >= MorningReportHour
            && !string.Equals(cfg.LastMorningReportDate?.Trim(), today, StringComparison.Ordinal);
        var needAfternoon = now.Hour >= AfternoonReportHour
            && !string.Equals(cfg.LastAfternoonReportDate?.Trim(), today, StringComparison.Ordinal);
        if (!needMorning && !needAfternoon)
            return;

        if (needMorning)
        {
            var okAm = await SendOneDailyReportAsync(
                cfg, conn, http, project, server, database, now, periodLabel: "上午", stoppingToken)
                .ConfigureAwait(false);
            if (okAm)
            {
                ApsSqlAgentJobAlertStore.UpdateLastMorningReportDate(today);
                cfg.LastMorningReportDate = today;
            }
            // 上午失败不 return：16 点后仍应尝试下午汇报
        }

        if (needAfternoon)
        {
            // 下午点再取一次时间与数据
            now = DateTime.Now;
            var okPm = await SendOneDailyReportAsync(
                cfg, conn, http, project, server, database, now, periodLabel: "下午", stoppingToken)
                .ConfigureAwait(false);
            if (okPm)
            {
                ApsSqlAgentJobAlertStore.UpdateLastAfternoonReportDate(today);
                cfg.LastAfternoonReportDate = today;
            }
        }
    }

    private async Task<bool> SendOneDailyReportAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        DateTime now,
        string periodLabel,
        CancellationToken stoppingToken)
    {
        int failCountToday;
        try
        {
            failCountToday = await ReadFailCountTodayAsync(conn, now, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取今日作业失败次数失败");
            failCountToday = -1;
        }

        List<string> pendingJobs;
        try
        {
            pendingJobs = await ReadPendingFailedJobsAsync(conn, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取待处理失败作业失败");
            pendingJobs = [];
        }

        var longRunMinutes = cfg.LongRunMinutes < 1 ? 10 : cfg.LongRunMinutes;
        List<string> pendingTimeouts = [];
        try
        {
            var longJobs = await ReadLongRunningSqlAgentJobsAsync(conn, longRunMinutes, stoppingToken)
                .ConfigureAwait(false);
            pendingTimeouts.AddRange(
                longJobs
                    .Select(j => (j.JobName ?? "").Trim())
                    .Where(n => n != "")
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .Select(n => n + "作业超时"));
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取超时作业失败");
        }

        try
        {
            var longRows = await ReadLongRunningProcsAsync(conn, longRunMinutes, stoppingToken).ConfigureAwait(false);
            pendingTimeouts.AddRange(
                longRows
                    .Select(r =>
                    {
                        var name = string.IsNullOrWhiteSpace(r.SchemaName)
                            ? r.ProcName
                            : r.SchemaName + "." + r.ProcName;
                        return string.IsNullOrWhiteSpace(name) ? "" : name.Trim() + "超时";
                    })
                    .Where(x => x != "")
                    .Distinct(StringComparer.OrdinalIgnoreCase));
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取超时过程失败");
        }

        var pendingParts = new List<string>();
        pendingParts.AddRange(pendingJobs.Select(j => j + "失败"));
        pendingParts.AddRange(pendingTimeouts);
        var pendingText = pendingParts.Count == 0 ? "无" : string.Join("；", pendingParts);

        string slowPagesText;
        try
        {
            var slowPages = await ReadSlowPagesTodayAsync(conn, now, stoppingToken).ConfigureAwait(false);
            slowPagesText = slowPages.Count == 0
                ? "无"
                : string.Join("；", slowPages.Select(p => p.ObjectName + "(" + p.RunSeconds.ToString("0.###") + "秒)"));
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取慢页面失败");
            slowPagesText = "无";
        }

        List<string> visitUserNames;
        try
        {
            visitUserNames = await ReadVisitUserNamesTodayAsync(conn, now, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取今日访问人员失败");
            visitUserNames = new List<string>();
        }

        var appDisk = ReadAppServerDiskSummary();
        string dbDisk;
        try
        {
            dbDisk = await ReadDbServerDiskSummaryAsync(conn, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取数据库服务器磁盘失败");
            dbDisk = "无法获取";
        }

        var failCountLabel = failCountToday < 0 ? "无法获取" : failCountToday.ToString();
        var failCountShow = failCountToday > 0
            ? ApsWeComRobot.Warning("【" + failCountLabel + "】")
            : "【" + failCountLabel + "】";
        var pendingShow = pendingText != "无"
            ? ApsWeComRobot.Warning("【" + pendingText + "】")
            : "【无】";
        var slowShow = slowPagesText != "无"
            ? ApsWeComRobot.Warning("【" + slowPagesText + "】")
            : "【无】";
        string topTablesBlock;
        try
        {
            var topTables = await ReadTopTableSizesAsync(conn, topN: 5, stoppingToken).ConfigureAwait(false);
            topTablesBlock = FormatTopTablesMarkdownTable(topTables);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "日报读取容量最大表失败");
            topTablesBlock = "容量最大前5表：无法获取";
        }

        var visitCountShow = "【" + visitUserNames.Count + "】";
        var visitNamesShow = "【" + (visitUserNames.Count == 0 ? "无" : string.Join("、", visitUserNames)) + "】";
        var appDiskShow = FormatDiskLineForMarkdown(appDisk);
        var dbDiskShow = FormatDiskLineForMarkdown(dbDisk);

        // 与业务消息推送一致：优先 markdown_v2 渲染真表格；失败再回退普通 markdown（与「发送测试」同通道）
        var content =
            "# APS项目今日汇报-" + periodLabel + "\n\n"
            + "项目：" + project + "\n\n"
            + "应用服务器：" + Environment.MachineName + "；磁盘：" + StripMarkdownFont(appDiskShow) + "\n\n"
            + "数据库服务器：" + server + "；数据库：" + database + "；磁盘：" + StripMarkdownFont(dbDiskShow) + "\n\n"
            + "时间：" + now.ToString("yyyy-MM-dd HH:mm:ss") + "\n\n"
            + "今天系统访问人数：" + visitCountShow + "；访问人员：" + visitNamesShow + "\n\n"
            + "今日错误发生次数:" + StripMarkdownFont(failCountShow)
            + "，目前待处理的问题：" + StripMarkdownFont(pendingShow) + "\n\n"
            + "页面查询超过5秒的表/视图：" + StripMarkdownFont(slowShow) + "\n\n"
            + topTablesBlock;

        var (ok, message) = await ApsWeComRobot.SendMarkdownV2Async(http, cfg.WebhookUrl, content, stoppingToken)
            .ConfigureAwait(false);
        if (!ok)
        {
            _logger.LogWarning("{Period}汇报 markdown_v2 失败，改用 markdown：{Msg}", periodLabel, message);
            (ok, message) = await ApsWeComRobot.SendMarkdownAsync(http, cfg.WebhookUrl, content, stoppingToken)
                .ConfigureAwait(false);
        }

        if (!ok)
        {
            _logger.LogWarning("{Period}汇报推送企业微信失败：{Msg}", periodLabel, message);
            return false;
        }

        _logger.LogInformation("已推送{Period}汇报：项目={Project} 失败次数={Count}", periodLabel, project, failCountLabel);
        return true;
    }

    private static async Task<int> ReadFailCountTodayAsync(
        SqlConnection conn,
        DateTime now,
        CancellationToken cancellationToken)
    {
        var runDate = now.Year * 10000 + now.Month * 100 + now.Day;
        await using var cmd = conn.CreateCommand();
        cmd.CommandTimeout = 30;
        cmd.CommandText = """
            SELECT COUNT(*)
            FROM msdb.dbo.sysjobhistory h WITH (NOLOCK)
            WHERE h.step_id = 0
              AND h.run_status = 0
              AND h.run_date = @runDate
            """;
        cmd.Parameters.Add(new SqlParameter("@runDate", runDate));
        var result = await cmd.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return result == null || result is DBNull ? 0 : Convert.ToInt32(result);
    }

    /// <summary>应用服务器（本机）固定盘：盘符剩余GB(共GB)。</summary>
    private static string ReadAppServerDiskSummary()
    {
        try
        {
            var parts = DriveInfo.GetDrives()
                .Where(d => d.IsReady && d.DriveType == DriveType.Fixed)
                .Select(d =>
                {
                    var name = d.Name.TrimEnd('\\', '/');
                    var freeGb = d.AvailableFreeSpace / 1024d / 1024d / 1024d;
                    var totalGb = d.TotalSize / 1024d / 1024d / 1024d;
                    var low = freeGb < 10 || (totalGb > 0 && freeGb / totalGb < 0.1);
                    return (Text: $"{name}剩余{freeGb:0.#}GB(共{totalGb:0.#}GB)", Low: low);
                })
                .ToList();
            if (parts.Count == 0)
                return "无固定盘";
            return string.Join("；", parts.Select(p => p.Low ? "LOW:" + p.Text : p.Text));
        }
        catch (Exception)
        {
            return "无法获取";
        }
    }

    /// <summary>
    /// markdown_v2 GFM 表格（与 WeChatWebhookPushJob 表格推送同写法）。
    /// </summary>
    private static string FormatTopTablesMarkdownTable(List<TopTableSizeRow> rows)
    {
        if (rows == null || rows.Count == 0)
            return "**容量最大前5表：** 无";

        var sb = new StringBuilder();
        sb.AppendLine("**容量最大前5表：**");
        sb.AppendLine();
        sb.AppendLine("| 表 | 容量(MB) | 累计访问 |");
        sb.AppendLine("| :--- | ---: | ---: |");
        foreach (var t in rows)
        {
            var name = string.IsNullOrWhiteSpace(t.TableName) ? "-" : t.TableName.Trim();
            if (name.Length > 48)
                name = name[..45] + "...";
            // 单元格内 | 会拆列
            name = name.Replace("|", "｜", StringComparison.Ordinal);
            sb.Append("| ")
                .Append(name)
                .Append(" | ")
                .Append(t.TotalMb.ToString("0.#"))
                .Append(" | ")
                .Append(t.Visits.ToString("N0"))
                .AppendLine(" |");
        }

        return sb.ToString().TrimEnd();
    }

    /// <summary>markdown_v2 下去掉旧版 markdown 的 font 标签，保留纯文本。</summary>
    private static string StripMarkdownFont(string? text)
    {
        if (string.IsNullOrEmpty(text))
            return "";
        return text
            .Replace("<font color=\"warning\">", "", StringComparison.OrdinalIgnoreCase)
            .Replace("<font color=\"info\">", "", StringComparison.OrdinalIgnoreCase)
            .Replace("<font color=\"comment\">", "", StringComparison.OrdinalIgnoreCase)
            .Replace("</font>", "", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// 当前库占用空间最大的前 N 张用户表；访问次数按 Dev_Dictionary.TabelName 汇总 Visits。
    /// </summary>
    private static async Task<List<TopTableSizeRow>> ReadTopTableSizesAsync(
        SqlConnection conn,
        int topN,
        CancellationToken cancellationToken)
    {
        if (topN < 1)
            topN = 5;

        var sql = $"""
            ;WITH SizeRank AS
            (
                SELECT TOP ({topN})
                    t.object_id,
                    OBJECT_SCHEMA_NAME(t.object_id) + N'.' + t.name AS TableName,
                    t.name AS ShortName,
                    CAST(SUM(a.total_pages) * 8.0 / 1024 AS decimal(18, 1)) AS TotalMb
                FROM sys.tables t WITH (NOLOCK)
                INNER JOIN sys.indexes i WITH (NOLOCK)
                  ON t.object_id = i.object_id
                INNER JOIN sys.partitions p WITH (NOLOCK)
                  ON i.object_id = p.object_id AND i.index_id = p.index_id
                INNER JOIN sys.allocation_units a WITH (NOLOCK)
                  ON p.partition_id = a.container_id
                WHERE t.is_ms_shipped = 0
                GROUP BY t.object_id, t.name
                ORDER BY SUM(a.total_pages) DESC
            )
            SELECT
                s.TableName,
                s.TotalMb,
                ISNULL((
                    SELECT SUM(ISNULL(d.Visits, 0))
                    FROM dbo.Dev_Dictionary d WITH (NOLOCK)
                    WHERE d.TabelName = s.ShortName
                       OR d.TabelName = s.TableName
                       OR d.ObjectName = s.ShortName
                       OR d.ObjectName = s.TableName
                ), 0) AS Visits
            FROM SizeRank s
            ORDER BY s.TotalMb DESC
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 60;

        var list = new List<TopTableSizeRow>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var name = reader.IsDBNull(0) ? "" : reader.GetString(0).Trim();
            if (string.IsNullOrWhiteSpace(name))
                continue;
            list.Add(new TopTableSizeRow(
                name,
                Convert.ToDouble(reader.GetValue(1)),
                Convert.ToInt64(reader.GetValue(2))));
        }

        return list;
    }

    /// <summary>数据库服务器磁盘：SQL 可见卷（NOLOCK / DMV）。</summary>
    private static async Task<string> ReadDbServerDiskSummaryAsync(
        SqlConnection conn,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT
                RTRIM(vs.volume_mount_point) AS MountPoint,
                CAST(MAX(vs.total_bytes) / 1024.0 / 1024 / 1024 AS decimal(18, 1)) AS TotalGb,
                CAST(MAX(vs.available_bytes) / 1024.0 / 1024 / 1024 AS decimal(18, 1)) AS FreeGb
            FROM sys.master_files AS f WITH (NOLOCK)
            CROSS APPLY sys.dm_os_volume_stats(f.database_id, f.file_id) AS vs
            GROUP BY RTRIM(vs.volume_mount_point)
            ORDER BY MountPoint
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 30;

        var parts = new List<string>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var mount = reader.IsDBNull(0) ? "" : reader.GetString(0).Trim();
            if (string.IsNullOrWhiteSpace(mount))
                continue;
            var totalGb = Convert.ToDouble(reader.GetValue(1));
            var freeGb = Convert.ToDouble(reader.GetValue(2));
            var low = freeGb < 10 || (totalGb > 0 && freeGb / totalGb < 0.1);
            var text = $"{mount}剩余{freeGb:0.#}GB(共{totalGb:0.#}GB)";
            parts.Add(low ? "LOW:" + text : text);
        }

        return parts.Count == 0 ? "无" : string.Join("；", parts);
    }

    /// <summary>磁盘摘要转 markdown；前缀 LOW: 的条目用 warning 标橙红。</summary>
    private static string FormatDiskLineForMarkdown(string raw)
    {
        if (string.IsNullOrWhiteSpace(raw) || raw is "无" or "无法获取" or "无固定盘")
            return raw;

        return string.Join("；", raw.Split('；', StringSplitOptions.RemoveEmptyEntries)
            .Select(seg =>
            {
                var s = seg.Trim();
                if (s.StartsWith("LOW:", StringComparison.Ordinal))
                    return ApsWeComRobot.Warning(s[4..]);
                return s;
            }));
    }

    /// <summary>
    /// 今日系统访问人员：Dev_SysLog 中登录成功/接口访问/页面被访问的去重账号，优先显示姓名（NOLOCK）。
    /// </summary>
    private static async Task<List<string>> ReadVisitUserNamesTodayAsync(
        SqlConnection conn,
        DateTime now,
        CancellationToken cancellationToken)
    {
        await using var cmd = conn.CreateCommand();
        cmd.CommandTimeout = 30;
        cmd.CommandText = """
            SELECT CreatedBy, MAX(NULLIF(LTRIM(RTRIM(CreatedByName)), '')) AS CreatedByName
            FROM dbo.Dev_SysLog WITH (NOLOCK)
            WHERE CreatedOn >= @dayStart
              AND CreatedOn < @dayEnd
              AND CreatedBy <> ''
              AND Title IN (N'登录成功', N'接口访问', N'页面被访问')
            GROUP BY CreatedBy
            ORDER BY CreatedBy
            """;
        var dayStart = now.Date;
        cmd.Parameters.Add(new SqlParameter("@dayStart", dayStart));
        cmd.Parameters.Add(new SqlParameter("@dayEnd", dayStart.AddDays(1)));
        var names = new List<string>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var account = reader.IsDBNull(0) ? "" : reader.GetString(0).Trim();
            var name = reader.IsDBNull(1) ? "" : reader.GetString(1).Trim();
            var displayName = string.IsNullOrWhiteSpace(name) ? account : name;
            if (!string.IsNullOrWhiteSpace(displayName))
                names.Add(displayName);
        }
        return names;
    }

    /// <summary>
    /// 今日访问过且 RunSeconds&gt;5 的字典页（表/视图名取 ObjectName）。
    /// </summary>
    private static async Task<List<SlowPageRow>> ReadSlowPagesTodayAsync(
        SqlConnection conn,
        DateTime now,
        CancellationToken cancellationToken)
    {
        await using var cmd = conn.CreateCommand();
        cmd.CommandTimeout = 30;
        cmd.CommandText = """
            SELECT
                CASE
                    WHEN ObjectName <> '' THEN ObjectName
                    WHEN TabelName <> '' THEN TabelName
                    ELSE CAST(DictionaryID AS nvarchar(20))
                END AS ObjName,
                RunSeconds
            FROM dbo.Dev_Dictionary WITH (NOLOCK)
            WHERE RunSeconds > 5
              AND VisitDatetime IS NOT NULL
              AND CAST(VisitDatetime AS date) = @today
            ORDER BY RunSeconds DESC
            """;
        cmd.Parameters.Add(new SqlParameter("@today", now.Date));

        var list = new List<SlowPageRow>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            var name = reader.IsDBNull(0) ? "" : reader.GetString(0)?.Trim() ?? "";
            if (string.IsNullOrWhiteSpace(name))
                continue;
            list.Add(new SlowPageRow(name, Convert.ToDouble(reader.GetValue(1))));
        }

        return list;
    }

    /// <summary>最新一次作业结果仍为失败的作业名（待处理）。</summary>
    private static async Task<List<string>> ReadPendingFailedJobsAsync(
        SqlConnection conn,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT j.name
            FROM msdb.dbo.sysjobs j WITH (NOLOCK)
            CROSS APPLY (
                SELECT TOP (1) h.run_status
                FROM msdb.dbo.sysjobhistory h WITH (NOLOCK)
                WHERE h.job_id = j.job_id
                  AND h.step_id = 0
                ORDER BY h.instance_id DESC
            ) lastRun
            WHERE lastRun.run_status = 0
            ORDER BY j.name
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 30;

        var list = new List<string>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            if (!reader.IsDBNull(0))
            {
                var name = reader.GetString(0)?.Trim();
                if (!string.IsNullOrWhiteSpace(name))
                    list.Add(name);
            }
        }

        return list;
    }

    private async Task PushJobFailuresAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        CancellationToken stoppingToken)
    {
        var failures = await ReadNewFailuresAsync(conn, cfg.LastInstanceId, stoppingToken).ConfigureAwait(false);
        if (failures.Count == 0)
            return;

        var nowUtc = DateTime.UtcNow;
        long pushedUpTo = cfg.LastInstanceId;
        foreach (var row in failures)
        {
            stoppingToken.ThrowIfCancellationRequested();

            var alertKey = "job:" + (string.IsNullOrWhiteSpace(row.JobName) ? row.InstanceId.ToString() : row.JobName.Trim());
            if (IsWithinRedupeWindow(alertKey, nowUtc))
            {
                // 20 分钟内同作业已推过：吞掉本条，只推进游标不刷屏
                pushedUpTo = row.InstanceId;
                continue;
            }

            var when = FormatRunAt(row.RunDate, row.RunTime);
            // 短摘要：步骤失败原文 + 疑似原因；控制长度避免企微刷屏
            var stepBrief = "";
            try
            {
                stepBrief = await ReadFailedStepBriefAsync(conn, row.JobId, row.InstanceId, stoppingToken)
                    .ConfigureAwait(false);
            }
            catch (Exception ex)
            {
                _logger.LogWarning(ex, "读取作业失败步骤失败 Job={Job}", row.JobName);
            }

            var outcomeBrief = ClipText(
                string.IsNullOrWhiteSpace(row.Message) ? "" : row.Message.Trim(),
                120);
            var causeHint = ClassifyFailureHint(outcomeBrief + " " + stepBrief);
            string deadlockNear = "";
            try
            {
                var n = await CountRecentDeadlocksAsync(conn, minutes: 15, stoppingToken).ConfigureAwait(false);
                if (n > 0)
                    deadlockNear = "近15分钟死锁约" + n + "次（供参考）";
            }
            catch
            {
                // 无 VIEW SERVER STATE / XE 权限时跳过
            }

            var content =
                ApsWeComRobot.Warning("【APS 数据库作业失败】") + "\n"
                + "项目：" + project + "\n"
                + "服务器：" + server + "\n"
                + "数据库：" + database + "\n"
                + "作业：" + ApsWeComRobot.Warning(row.JobName) + "\n"
                + "错误次数：今日 " + row.FailCountToday + " 次，连续 " + row.FailCountConsecutive + " 次\n"
                + "时间：" + when + "\n"
                + "疑似原因：" + ApsWeComRobot.Warning(causeHint) + "\n"
                + (string.IsNullOrWhiteSpace(stepBrief)
                    ? ""
                    : "失败步骤：" + ApsWeComRobot.Warning(stepBrief) + "\n")
                + (string.IsNullOrWhiteSpace(outcomeBrief)
                    ? ""
                    : "结果摘要：" + ClipText(outcomeBrief, 100) + "\n")
                + (string.IsNullOrWhiteSpace(deadlockNear)
                    ? ""
                    : "补充：" + ApsWeComRobot.Warning(deadlockNear));

            var (ok, message) = await ApsWeComRobot.SendMarkdownAsync(http, cfg.WebhookUrl, content.Trim(), stoppingToken)
                .ConfigureAwait(false);
            if (!ok)
            {
                _logger.LogWarning("作业 {Job} 失败推送企业微信失败：{Msg}", row.JobName, message);
                break;
            }

            MarkPushed(alertKey, nowUtc);
            pushedUpTo = row.InstanceId;
            _logger.LogInformation("已推送作业失败：项目={Project} 作业={Job} instance_id={Id}", project, row.JobName, row.InstanceId);
        }

        if (pushedUpTo > cfg.LastInstanceId)
            ApsSqlAgentJobAlertStore.UpdateLastInstanceId(pushedUpTo);
    }

    private async Task PushSapInterfaceFailureAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        CancellationToken stoppingToken)
    {
        try
        {
            await using var cmd = conn.CreateCommand();
            cmd.CommandTimeout = 30;
            cmd.CommandText = """
                SELECT FID, CONVERT(nvarchar(500), InterfaceName), CONVERT(nvarchar(max), ErrorMsg)
                FROM dbo.APS_InterfaceSAP WITH (NOLOCK)
                WHERE Status = 1
                  AND ISNULL(SyncResult, N'') <> N'成功';
                """;

            var rows = new List<(long Fid, string InterfaceName, string Error)>();
            await using (var reader = await cmd.ExecuteReaderAsync(stoppingToken).ConfigureAwait(false))
            {
                while (await reader.ReadAsync(stoppingToken).ConfigureAwait(false))
                {
                    var fid = reader.GetInt64(0);
                    var interfaceName = reader.IsDBNull(1) ? "" : reader.GetString(1);
                    var error = reader.IsDBNull(2) ? "" : reader.GetString(2);
                    rows.Add((fid, string.IsNullOrWhiteSpace(interfaceName) ? "未填写" : ClipText(interfaceName, 200),
                        string.IsNullOrWhiteSpace(error) ? "ErrorMsg 为空" : ClipText(error, 1500)));
                }
            }

            foreach (var row in rows)
            {
                stoppingToken.ThrowIfCancellationRequested();
                var alertKey = "sap-interface:" + row.Fid;
                var nowUtc = DateTime.UtcNow;
                if (IsWithinRedupeWindow(alertKey, nowUtc))
                    continue;

                var content =
                    ApsWeComRobot.Warning("【APS SAP接口同步异常】") + "\n"
                    + "项目：" + project + "\n"
                    + "服务器：" + server + "\n"
                    + "数据库：" + database + "\n"
                    + "对象：APS_InterfaceSAP（字典ID=9030）\n"
                    + "接口名称：" + ApsWeComRobot.Warning(row.InterfaceName) + "\n"
                    + "接口FID：" + row.Fid + "\n"
                    + "错误信息：" + ApsWeComRobot.Warning(row.Error);

                var (ok, message) = await ApsWeComRobot.SendMarkdownAsync(http, cfg.WebhookUrl, content, stoppingToken)
                    .ConfigureAwait(false);
                if (!ok)
                {
                    _logger.LogWarning("SAP 接口 FID={Fid} 错误推送失败：{Msg}", row.Fid, message);
                    break;
                }

                MarkPushed(alertKey, nowUtc);
                _logger.LogInformation("已推送 SAP 接口错误：FID={Fid}", row.Fid);
            }
        }
        catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "查询或推送 APS_InterfaceSAP 同步错误时失败");
        }
    }


    private async Task PushLongRunningAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        CancellationToken stoppingToken)
    {
        var minutes = cfg.LongRunMinutes < 1 ? 10 : cfg.LongRunMinutes;
        var currentKeys = new HashSet<string>(StringComparer.Ordinal);
        var nowUtc = DateTime.UtcNow;

        List<LongRunRow> rows;
        try
        {
            rows = await ReadLongRunningProcsAsync(conn, minutes, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "读取运行中的存储过程失败（需要 VIEW SERVER STATE）");
            rows = [];
        }

        foreach (var row in rows)
        {
            stoppingToken.ThrowIfCancellationRequested();
            var procName = string.IsNullOrWhiteSpace(row.SchemaName)
                ? row.ProcName
                : row.SchemaName + "." + row.ProcName;
            if (string.IsNullOrWhiteSpace(procName))
                continue;

            var key = "proc:" + row.SessionId + ":" + row.StartTime.ToString("o");
            currentKeys.Add(key);
            // 仍超时：满 20 分钟可再推；20 分钟内跳过
            if (IsWithinRedupeWindow(key, nowUtc))
                continue;

            var elapsed = row.ElapsedMs / 60000.0;
            var content =
                ApsWeComRobot.Warning("【APS 存储过程超时】") + "\n"
                + "项目：" + project + "\n"
                + "服务器：" + server + "\n"
                + "数据库：" + database + "\n"
                + "过程：" + ApsWeComRobot.Warning(procName) + "\n"
                + "已运行：" + ApsWeComRobot.Warning(elapsed.ToString("0.0") + " 分钟") + "（阈值 " + minutes + " 分钟）\n"
                + "会话：" + row.SessionId + "\n"
                + "开始：" + row.StartTime.ToString("yyyy-MM-dd HH:mm:ss");

            var (ok, message) = await ApsWeComRobot.SendMarkdownAsync(http, cfg.WebhookUrl, content, stoppingToken)
                .ConfigureAwait(false);
            if (!ok)
            {
                _logger.LogWarning("存储过程 {Proc} 超时推送失败：{Msg}", procName, message);
                break;
            }

            MarkPushed(key, nowUtc);
            _logger.LogInformation("已推送存储过程超时：项目={Project} 过程={Proc} 会话={Sid}", project, procName, row.SessionId);
        }

        foreach (var old in _lastPushUtc.Keys)
        {
            if (!old.StartsWith("proc:", StringComparison.Ordinal))
                continue;
            if (!currentKeys.Contains(old))
                _lastPushUtc.TryRemove(old, out _);
        }
    }

    /// <summary>SQL Agent 作业仍在执行且超过阈值 → 企微 markdown warning（橙红）。</summary>
    private async Task PushLongRunningSqlAgentJobsAsync(
        ApsSqlAgentJobAlertConfig cfg,
        SqlConnection conn,
        HttpClient http,
        string project,
        string server,
        string database,
        CancellationToken stoppingToken)
    {
        var minutes = cfg.LongRunMinutes < 1 ? 10 : cfg.LongRunMinutes;
        var currentKeys = new HashSet<string>(StringComparer.Ordinal);
        var nowUtc = DateTime.UtcNow;

        List<LongRunSqlJobRow> rows;
        try
        {
            rows = await ReadLongRunningSqlAgentJobsAsync(conn, minutes, stoppingToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            _logger.LogWarning(ex, "读取运行中的 SQL Agent 作业失败");
            rows = [];
        }

        foreach (var row in rows)
        {
            stoppingToken.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(row.JobName))
                continue;

            var key = "sqljob:" + row.JobName.Trim() + ":" + row.StartTime.ToString("o");
            currentKeys.Add(key);
            if (IsWithinRedupeWindow(key, nowUtc))
                continue;

            var elapsed = (DateTime.Now - row.StartTime).TotalMinutes;
            var content =
                ApsWeComRobot.Warning("【APS 数据库作业超时】") + "\n"
                + "项目：" + project + "\n"
                + "服务器：" + server + "\n"
                + "数据库：" + database + "\n"
                + "作业：" + ApsWeComRobot.Warning(row.JobName.Trim()) + "\n"
                + "已运行：" + ApsWeComRobot.Warning(elapsed.ToString("0.0") + " 分钟") + "（阈值 " + minutes + " 分钟）\n"
                + "开始：" + row.StartTime.ToString("yyyy-MM-dd HH:mm:ss");

            var (ok, message) = await ApsWeComRobot.SendMarkdownAsync(http, cfg.WebhookUrl, content, stoppingToken)
                .ConfigureAwait(false);
            if (!ok)
            {
                _logger.LogWarning("作业 {Job} 超时推送失败：{Msg}", row.JobName, message);
                break;
            }

            MarkPushed(key, nowUtc);
            _logger.LogInformation("已推送作业超时：项目={Project} 作业={Job}", project, row.JobName);
        }

        foreach (var old in _lastPushUtc.Keys)
        {
            if (!old.StartsWith("sqljob:", StringComparison.Ordinal))
                continue;
            if (!currentKeys.Contains(old))
                _lastPushUtc.TryRemove(old, out _);
        }
    }

    private static async Task<List<LongRunSqlJobRow>> ReadLongRunningSqlAgentJobsAsync(
        SqlConnection conn,
        int minutes,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT
                j.name,
                a.start_execution_date
            FROM msdb.dbo.sysjobactivity a WITH (NOLOCK)
            INNER JOIN msdb.dbo.sysjobs j WITH (NOLOCK) ON j.job_id = a.job_id
            WHERE a.session_id = (SELECT MAX(session_id) FROM msdb.dbo.syssessions WITH (NOLOCK))
              AND a.stop_execution_date IS NULL
              AND a.start_execution_date IS NOT NULL
              AND DATEDIFF(MINUTE, a.start_execution_date, GETDATE()) >= @minutes
            ORDER BY a.start_execution_date
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 30;
        cmd.Parameters.Add(new SqlParameter("@minutes", minutes));

        var list = new List<LongRunSqlJobRow>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            list.Add(new LongRunSqlJobRow(
                reader.IsDBNull(0) ? "" : reader.GetString(0),
                reader.GetDateTime(1)));
        }

        return list;
    }

    private bool IsWithinRedupeWindow(string alertKey, DateTime nowUtc)
    {
        if (!_lastPushUtc.TryGetValue(alertKey, out var lastUtc))
            return false;
        return (nowUtc - lastUtc).TotalMinutes < RedupeMinutes;
    }

    private void MarkPushed(string alertKey, DateTime nowUtc) =>
        _lastPushUtc[alertKey] = nowUtc;

    private static async Task<long> ReadMaxInstanceIdAsync(SqlConnection conn, CancellationToken cancellationToken)
    {
        await using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT MAX(instance_id) FROM msdb.dbo.sysjobhistory WITH (NOLOCK)";
        cmd.CommandTimeout = 30;
        var result = await cmd.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return result == null || result is DBNull ? 0 : Convert.ToInt64(result);
    }

    private static async Task<List<FailedJobRow>> ReadNewFailuresAsync(
        SqlConnection conn,
        long lastInstanceId,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT TOP (20)
                h.instance_id,
                j.job_id,
                j.name,
                h.run_date,
                h.run_time,
                h.message,
                (
                    SELECT COUNT(*)
                    FROM msdb.dbo.sysjobhistory t WITH (NOLOCK)
                    WHERE t.job_id = h.job_id
                      AND t.step_id = 0
                      AND t.run_status = 0
                      AND t.run_date = h.run_date
                      AND t.instance_id <= h.instance_id
                ) AS FailCountToday,
                (
                    SELECT COUNT(*)
                    FROM msdb.dbo.sysjobhistory c WITH (NOLOCK)
                    WHERE c.job_id = h.job_id
                      AND c.step_id = 0
                      AND c.run_status = 0
                      AND c.instance_id <= h.instance_id
                      AND c.instance_id > (
                            SELECT COALESCE(MAX(s.instance_id), 0)
                            FROM msdb.dbo.sysjobhistory s WITH (NOLOCK)
                            WHERE s.job_id = h.job_id
                              AND s.step_id = 0
                              AND s.run_status = 1
                              AND s.instance_id < h.instance_id
                      )
                ) AS FailCountConsecutive,
                (
                    SELECT COUNT(*)
                    FROM msdb.dbo.sysjobhistory a WITH (NOLOCK)
                    WHERE a.job_id = h.job_id
                      AND a.step_id = 0
                      AND a.run_status = 0
                      AND a.instance_id <= h.instance_id
                ) AS FailCountTotal
            FROM msdb.dbo.sysjobhistory h WITH (NOLOCK)
            INNER JOIN msdb.dbo.sysjobs j WITH (NOLOCK) ON j.job_id = h.job_id
            WHERE h.run_status = 0
              AND h.step_id = 0
              AND h.instance_id > @lastId
            ORDER BY h.instance_id
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 30;
        cmd.Parameters.Add(new SqlParameter("@lastId", lastInstanceId));

        var list = new List<FailedJobRow>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            list.Add(new FailedJobRow(
                reader.GetInt32(0),
                reader.GetGuid(1),
                reader.IsDBNull(2) ? "" : reader.GetString(2),
                reader.GetInt32(3),
                reader.GetInt32(4),
                reader.IsDBNull(5) ? "" : reader.GetString(5),
                Convert.ToInt32(reader.GetValue(6)),
                Convert.ToInt32(reader.GetValue(7)),
                Convert.ToInt32(reader.GetValue(8))));
        }

        return list;
    }

    /// <summary>取本次失败前最近一条失败步骤原文（短）。</summary>
    private static async Task<string> ReadFailedStepBriefAsync(
        SqlConnection conn,
        Guid jobId,
        int outcomeInstanceId,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT TOP (1)
                h.step_id,
                ISNULL(s.step_name, N'') AS StepName,
                h.message
            FROM msdb.dbo.sysjobhistory h WITH (NOLOCK)
            LEFT JOIN msdb.dbo.sysjobsteps s WITH (NOLOCK)
              ON s.job_id = h.job_id AND s.step_id = h.step_id
            WHERE h.job_id = @jobId
              AND h.instance_id < @outcomeId
              AND h.instance_id > (
                    SELECT COALESCE(MAX(p.instance_id), 0)
                    FROM msdb.dbo.sysjobhistory p WITH (NOLOCK)
                    WHERE p.job_id = @jobId
                      AND p.step_id = 0
                      AND p.instance_id < @outcomeId
              )
              AND h.step_id > 0
              AND h.run_status = 0
            ORDER BY h.instance_id DESC
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 15;
        cmd.Parameters.Add(new SqlParameter("@jobId", jobId));
        cmd.Parameters.Add(new SqlParameter("@outcomeId", outcomeInstanceId));

        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        if (!await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
            return "";

        var stepId = Convert.ToInt32(reader.GetValue(0));
        var stepName = reader.IsDBNull(1) ? "" : reader.GetString(1).Trim();
        var msg = reader.IsDBNull(2) ? "" : reader.GetString(2).Trim();
        var head = "步骤" + stepId + (string.IsNullOrWhiteSpace(stepName) ? "" : "(" + ClipText(stepName, 40) + ")");
        if (string.IsNullOrWhiteSpace(msg))
            return head;
        return head + "：" + ClipText(msg, 160);
    }

    /// <summary>根据错误文本打短标签（非定罪）。</summary>
    private static string ClassifyFailureHint(string text)
    {
        var t = text ?? "";
        var lower = t.ToLowerInvariant();
        if (t.Contains("1205", StringComparison.Ordinal) || lower.Contains("deadlock") || t.Contains("死锁", StringComparison.Ordinal))
            return "疑似死锁(1205)";
        if (t.Contains("1222", StringComparison.Ordinal) || lower.Contains("lock request time out") || t.Contains("锁超时", StringComparison.Ordinal))
            return "疑似锁等待超时(1222)";
        if (lower.Contains("timeout") || t.Contains("超时", StringComparison.Ordinal) || lower.Contains("has timed out"))
            return "疑似执行/命令超时";
        if (lower.Contains("login failed") || t.Contains("登录失败", StringComparison.Ordinal) || t.Contains("权限", StringComparison.Ordinal))
            return "疑似登录/权限问题";
        if (lower.Contains("out of memory") || t.Contains("内存不足", StringComparison.Ordinal))
            return "疑似内存不足";
        if (lower.Contains("disk") && (lower.Contains("full") || t.Contains("空间", StringComparison.Ordinal)))
            return "疑似磁盘空间不足";
        if (string.IsNullOrWhiteSpace(t))
            return "原因不明（无明细）";
        return "见失败步骤/摘要";
    }

    /// <summary>system_health 环形缓冲：近 N 分钟死锁条数（查不到则抛错由调用方忽略）。</summary>
    private static async Task<int> CountRecentDeadlocksAsync(
        SqlConnection conn,
        int minutes,
        CancellationToken cancellationToken)
    {
        const string sql = """
            DECLARE @x xml =
            (
                SELECT CAST(st.target_data AS xml)
                FROM sys.dm_xe_sessions s WITH (NOLOCK)
                INNER JOIN sys.dm_xe_session_targets st WITH (NOLOCK)
                  ON s.address = st.event_session_address
                WHERE s.name = N'system_health'
                  AND st.target_name = N'ring_buffer'
            );
            SELECT COUNT(*)
            FROM @x.nodes('RingBufferTarget/event[@name="xml_deadlock_report"]') AS e(ev)
            WHERE e.ev.value('(@timestamp)[1]', 'datetime2') >= DATEADD(MINUTE, -@minutes, SYSUTCDATETIME());
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 10;
        cmd.Parameters.Add(new SqlParameter("@minutes", minutes));
        var result = await cmd.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false);
        return result == null || result is DBNull ? 0 : Convert.ToInt32(result);
    }

    private static string ClipText(string? text, int maxChars)
    {
        var s = (text ?? "").Replace("\r", " ").Replace("\n", " ").Trim();
        while (s.Contains("  ", StringComparison.Ordinal))
            s = s.Replace("  ", " ", StringComparison.Ordinal);
        if (s.Length <= maxChars)
            return s;
        return s[..maxChars] + "…";
    }

    private static async Task<List<LongRunRow>> ReadLongRunningProcsAsync(
        SqlConnection conn,
        int minutes,
        CancellationToken cancellationToken)
    {
        const string sql = """
            SELECT
                r.session_id,
                r.start_time,
                r.total_elapsed_time,
                OBJECT_SCHEMA_NAME(st.objectid, DB_ID()) AS SchemaName,
                OBJECT_NAME(st.objectid, DB_ID()) AS ProcName
            FROM sys.dm_exec_requests r
            CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) st
            WHERE r.session_id <> @@SPID
              AND r.total_elapsed_time >= @elapsedMs
              AND st.objectid IS NOT NULL
              AND EXISTS (
                    SELECT 1
                    FROM sys.procedures p
                    WHERE p.object_id = st.objectid
                )
            """;

        await using var cmd = conn.CreateCommand();
        cmd.CommandText = sql;
        cmd.CommandTimeout = 30;
        cmd.Parameters.Add(new SqlParameter("@elapsedMs", minutes * 60 * 1000));

        var list = new List<LongRunRow>();
        await using var reader = await cmd.ExecuteReaderAsync(cancellationToken).ConfigureAwait(false);
        while (await reader.ReadAsync(cancellationToken).ConfigureAwait(false))
        {
            list.Add(new LongRunRow(
                Convert.ToInt32(reader.GetValue(0)),
                reader.GetDateTime(1),
                Convert.ToInt64(reader.GetValue(2)),
                reader.IsDBNull(3) ? "" : reader.GetString(3),
                reader.IsDBNull(4) ? "" : reader.GetString(4)));
        }

        return list;
    }

    private static string FormatRunAt(int runDate, int runTime)
    {
        try
        {
            var y = runDate / 10000;
            var m = runDate / 100 % 100;
            var d = runDate % 100;
            var hh = runTime / 10000;
            var mm = runTime / 100 % 100;
            var ss = runTime % 100;
            return new DateTime(y, m, d, hh, mm, ss).ToString("yyyy-MM-dd HH:mm:ss");
        }
        catch
        {
            return runDate + " " + runTime;
        }
    }

    private readonly record struct FailedJobRow(
        int InstanceId,
        Guid JobId,
        string JobName,
        int RunDate,
        int RunTime,
        string Message,
        int FailCountToday,
        int FailCountConsecutive,
        int FailCountTotal);

    private readonly record struct LongRunRow(
        int SessionId,
        DateTime StartTime,
        long ElapsedMs,
        string SchemaName,
        string ProcName);

    private readonly record struct LongRunSqlJobRow(string JobName, DateTime StartTime);

    private readonly record struct SlowPageRow(string ObjectName, double RunSeconds);

    private readonly record struct TopTableSizeRow(string TableName, double TotalMb, long Visits);
}
