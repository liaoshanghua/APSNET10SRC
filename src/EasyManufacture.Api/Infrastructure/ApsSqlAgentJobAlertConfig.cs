using System.Text.Json;
using Microsoft.Data.SqlClient;

namespace EasyManufacture.Api.Infrastructure;

internal sealed class ApsSqlAgentJobAlertConfig
{
    public const string DefaultWebhookUrl =
        "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=6850aa2d-cec0-4cfa-b86f-d165d1afacb2";

    /// <summary>默认启用推送；无配置文件或新建时为 true。</summary>
    public bool Enabled { get; set; } = true;
    public string WebhookUrl { get; set; } = DefaultWebhookUrl;
    public string ProjectName { get; set; } = "";
    public int PollSeconds { get; set; } = 60;
    public int LongRunMinutes { get; set; } = 10;
    public long LastInstanceId { get; set; }
    /// <summary>已推送上午汇报的日期（yyyy-MM-dd）。</summary>
    public string LastMorningReportDate { get; set; } = "";
    /// <summary>已推送下午汇报的日期（yyyy-MM-dd）。</summary>
    public string LastAfternoonReportDate { get; set; } = "";
}

internal static class ApsSqlAgentJobAlertStore
{
    private static readonly object Gate = new();
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true
    };

    public static string FilePath => Path.Combine(AppContext.BaseDirectory, "wecom-job-alert.json");

    public static ApsSqlAgentJobAlertConfig Load()
    {
        lock (Gate)
            return LoadUnlocked();
    }

    public static void Save(ApsSqlAgentJobAlertConfig config)
    {
        ArgumentNullException.ThrowIfNull(config);
        if (config.PollSeconds < 15)
            config.PollSeconds = 15;
        config.ProjectName ??= "";
        lock (Gate)
            WriteUnlocked(config);
    }

    public static void UpdateLastInstanceId(long instanceId)
    {
        lock (Gate)
        {
            var cfg = LoadUnlocked();
            if (instanceId <= cfg.LastInstanceId)
                return;
            cfg.LastInstanceId = instanceId;
            WriteUnlocked(cfg);
        }
    }

    public static void UpdateLastMorningReportDate(string yyyyMmDd)
    {
        if (string.IsNullOrWhiteSpace(yyyyMmDd))
            return;
        lock (Gate)
        {
            var cfg = LoadUnlocked();
            cfg.LastMorningReportDate = yyyyMmDd.Trim();
            WriteUnlocked(cfg);
        }
    }

    public static void UpdateLastAfternoonReportDate(string yyyyMmDd)
    {
        if (string.IsNullOrWhiteSpace(yyyyMmDd))
            return;
        lock (Gate)
        {
            var cfg = LoadUnlocked();
            cfg.LastAfternoonReportDate = yyyyMmDd.Trim();
            WriteUnlocked(cfg);
        }
    }

    /// <summary>推送用的项目名：手工填写优先，否则取组织表 OrganizeTypeID=2 第一条。</summary>
    public static string ResolveProjectName(
        ApsSqlAgentJobAlertConfig cfg,
        string server,
        string database,
        string? organizeName = null)
    {
        if (!string.IsNullOrWhiteSpace(organizeName))
            return organizeName.Trim();
        if (!string.IsNullOrWhiteSpace(cfg.ProjectName))
            return cfg.ProjectName.Trim();

        var host = (server ?? "").ToLowerInvariant();
        if (host.Contains("172.16.1.21"))
            return "大叶";
        if (host.Contains("192.168.1.72"))
            return "富来";
        if (host.Contains("192.168.1.88"))
            return "盈瑞丰";

        try
        {
            if (File.Exists(ApsDatabaseRestoreService.AppSettingsPath))
            {
                using var doc = JsonDocument.Parse(File.ReadAllText(ApsDatabaseRestoreService.AppSettingsPath));
                if (doc.RootElement.TryGetProperty("Tray", out var tray)
                    && tray.TryGetProperty("Title", out var titleEl))
                {
                    var title = titleEl.GetString()?.Trim();
                    if (!string.IsNullOrWhiteSpace(title)
                        && !string.Equals(title, "APS 排产服务", StringComparison.Ordinal))
                        return title;
                }
            }
        }
        catch
        {
            // ignored
        }

        var folder = Path.GetFileName(AppContext.BaseDirectory.TrimEnd('\\', '/'));
        if (!string.IsNullOrWhiteSpace(folder)
            && !folder.Equals("api", StringComparison.OrdinalIgnoreCase)
            && !folder.Equals("publish", StringComparison.OrdinalIgnoreCase))
            return folder;

        if (!string.IsNullOrWhiteSpace(server) && !string.IsNullOrWhiteSpace(database))
            return server + " / " + database;
        return server;
    }

    /// <summary>Dev_Organize 中 OrganizeTypeID=2（公司）且启用的第一条组织名称。</summary>
    public static string? TryReadCompanyOrganizeName(string connectionString)
    {
        try
        {
            using var conn = new SqlConnection(connectionString);
            conn.Open();
            return ReadCompanyOrganizeName(conn);
        }
        catch
        {
            return null;
        }
    }

    public static string? ReadCompanyOrganizeName(SqlConnection conn)
    {
        using var cmd = conn.CreateCommand();
        cmd.CommandTimeout = 15;
        cmd.CommandText = """
            SELECT TOP (1) OrganizeName
            FROM dbo.Dev_Organize WITH (NOLOCK)
            WHERE OrganizeTypeID = 2
              AND Status = 1
              AND OrganizeName <> ''
            ORDER BY OrganizeID
            """;
        var value = cmd.ExecuteScalar() as string;
        return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    }

    public static async Task<string?> ReadCompanyOrganizeNameAsync(SqlConnection conn, CancellationToken cancellationToken)
    {
        await using var cmd = conn.CreateCommand();
        cmd.CommandTimeout = 15;
        cmd.CommandText = """
            SELECT TOP (1) OrganizeName
            FROM dbo.Dev_Organize WITH (NOLOCK)
            WHERE OrganizeTypeID = 2
              AND Status = 1
              AND OrganizeName <> ''
            ORDER BY OrganizeID
            """;
        var value = await cmd.ExecuteScalarAsync(cancellationToken).ConfigureAwait(false) as string;
        return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    }

    private static ApsSqlAgentJobAlertConfig LoadUnlocked()
    {
        if (!File.Exists(FilePath))
            return new ApsSqlAgentJobAlertConfig();

        try
        {
            var cfg = JsonSerializer.Deserialize<ApsSqlAgentJobAlertConfig>(File.ReadAllText(FilePath));
            if (cfg == null)
                return new ApsSqlAgentJobAlertConfig();
            if (string.IsNullOrWhiteSpace(cfg.WebhookUrl))
                cfg.WebhookUrl = ApsSqlAgentJobAlertConfig.DefaultWebhookUrl;
            cfg.ProjectName ??= "";
            if (cfg.PollSeconds < 15)
                cfg.PollSeconds = 15;
            if (cfg.PollSeconds > 3600)
                cfg.PollSeconds = 3600;
            if (cfg.LongRunMinutes < 1)
                cfg.LongRunMinutes = 10;
            if (cfg.LongRunMinutes > 1440)
                cfg.LongRunMinutes = 1440;
            cfg.LastMorningReportDate ??= "";
            cfg.LastAfternoonReportDate ??= "";
            return cfg;
        }
        catch
        {
            return new ApsSqlAgentJobAlertConfig();
        }
    }

    private static void WriteUnlocked(ApsSqlAgentJobAlertConfig config)
    {
        File.WriteAllText(FilePath, JsonSerializer.Serialize(config, JsonOptions));
    }
}
