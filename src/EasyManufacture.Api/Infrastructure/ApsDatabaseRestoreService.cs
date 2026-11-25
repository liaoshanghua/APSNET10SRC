using Microsoft.Data.SqlClient;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace EasyManufacture.Api.Infrastructure;

/// <summary>数据库还原 / 按前缀清空 APS 业务表。</summary>
internal static class ApsDatabaseRestoreService
{
    public static readonly string[] TablePrefixes =
    [
        "APS_Order",
        "APS_Material",
        "APS_PO",
        "APS_ProcessMaterial",
        "APS_ProcessPlan",
        "APS_SalesOrder"
    ];

    public static string BaseDirectory => AppContext.BaseDirectory;

    public static string AppSettingsPath => Path.Combine(BaseDirectory, "appsettings.json");

    public static string RestoreScriptPath => Path.Combine(BaseDirectory, "Restore-ApsDatabase.ps1");

    public static string TruncateProcScriptPath => Path.Combine(BaseDirectory, "P_APS_TruncateCoreTablesAfterRestore.sql");

    public static string PrefixDescription =>
        string.Join(", ", TablePrefixes.Select(p => p + "*"));

    public static string ReadConnectionString()
    {
        if (!File.Exists(AppSettingsPath))
            throw new FileNotFoundException("找不到 appsettings.json", AppSettingsPath);

        using var doc = JsonDocument.Parse(File.ReadAllText(AppSettingsPath));
        var cs = doc.RootElement
            .GetProperty("ConnectionStrings")
            .GetProperty("MSSQLConnectionString")
            .GetString();

        if (string.IsNullOrWhiteSpace(cs))
            throw new InvalidOperationException("appsettings.json 中未配置 ConnectionStrings:MSSQLConnectionString");

        return cs;
    }

    public static (string Server, string Database) ParseServerDatabase(string connectionString)
    {
        var builder = new SqlConnectionStringBuilder(connectionString);
        return (builder.DataSource, builder.InitialCatalog);
    }

    public static string ReadConfiguredMaintenancePassword()
    {
        if (!File.Exists(AppSettingsPath))
            throw new FileNotFoundException("找不到 appsettings.json", AppSettingsPath);

        using var doc = JsonDocument.Parse(File.ReadAllText(AppSettingsPath));
        if (!doc.RootElement.TryGetProperty("DatabaseMaintenance", out var section)
            || !section.TryGetProperty("Password", out var pwdEl))
        {
            throw new InvalidOperationException("未配置 DatabaseMaintenance:Password。请在 appsettings.json 中设置维护密码。");
        }

        var pwd = pwdEl.GetString();
        if (string.IsNullOrWhiteSpace(pwd))
            throw new InvalidOperationException("未配置 DatabaseMaintenance:Password。请在 appsettings.json 中设置维护密码。");

        return pwd;
    }

    public static void EnsureMaintenancePassword(string inputPassword)
    {
        var configured = ReadConfiguredMaintenancePassword();
        if (!string.Equals(inputPassword, configured, StringComparison.Ordinal))
            throw new InvalidOperationException("维护密码错误，已拒绝操作。");
    }

    public static IReadOnlyList<string> TruncatePrefixTables(string maintenancePassword)
    {
        EnsureMaintenancePassword(maintenancePassword);

        var connectionString = ReadConnectionString();
        if (!File.Exists(TruncateProcScriptPath))
            throw new FileNotFoundException("找不到清空表 SQL 脚本", TruncateProcScriptPath);

        var script = File.ReadAllText(TruncateProcScriptPath);
        ExecuteSqlBatches(connectionString, script);

        using var conn = new SqlConnection(connectionString);
        conn.Open();
        using (var sync = new SqlCommand(@"
IF OBJECT_ID(N'dbo.APS_DatabaseMaintenance', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.APS_DatabaseMaintenance (
        Id int NOT NULL CONSTRAINT PK_APS_DatabaseMaintenance PRIMARY KEY,
        PasswordHash varbinary(32) NOT NULL
    );
    INSERT dbo.APS_DatabaseMaintenance (Id, PasswordHash) VALUES (1, 0x0);
END
IF EXISTS (SELECT 1 FROM dbo.APS_DatabaseMaintenance WHERE Id = 1)
    UPDATE dbo.APS_DatabaseMaintenance SET PasswordHash = HASHBYTES('SHA2_256', @pwd) WHERE Id = 1;
ELSE
    INSERT dbo.APS_DatabaseMaintenance (Id, PasswordHash) VALUES (1, HASHBYTES('SHA2_256', @pwd));
", conn))
        {
            sync.Parameters.AddWithValue("@pwd", maintenancePassword);
            sync.ExecuteNonQuery();
        }

        using var cmd = new SqlCommand("EXEC dbo.P_APS_TruncateCoreTablesAfterRestore @ConfirmPassword=@pwd", conn)
        {
            CommandTimeout = 0
        };
        cmd.Parameters.AddWithValue("@pwd", maintenancePassword);
        using var reader = cmd.ExecuteReader();
        var list = new List<string>();
        while (reader.Read())
            list.Add(reader.GetString(0));
        return list;
    }

    public static void LaunchRestoreScript(string backupPath, bool truncateAfterRestore, string maintenancePassword)
    {
        EnsureMaintenancePassword(maintenancePassword);

        if (!File.Exists(RestoreScriptPath))
            throw new FileNotFoundException("找不到还原脚本", RestoreScriptPath);

        backupPath = Path.GetFullPath(backupPath);
        if (!File.Exists(backupPath))
            throw new FileNotFoundException("备份文件不存在", backupPath);

        var args = new List<string>
        {
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-NoExit",
            "-File", Quote(RestoreScriptPath),
            "-BackupPath", Quote(backupPath),
            "-AppSettingsPath", Quote(AppSettingsPath),
            "-TruncateProcScript", Quote(TruncateProcScriptPath),
            "-MaintenancePassword", Quote(maintenancePassword),
            "-Confirm"
        };
        if (!truncateAfterRestore)
            args.Add("-SkipTruncate");

        var psi = new System.Diagnostics.ProcessStartInfo
        {
            FileName = "powershell.exe",
            Arguments = string.Join(" ", args),
            WorkingDirectory = BaseDirectory,
            UseShellExecute = true
        };
        if (System.Diagnostics.Process.Start(psi) == null)
            throw new InvalidOperationException("无法启动 PowerShell，请确认已安装并可用。");
    }

    private static string Quote(string path) => "\"" + path.Replace("\"", "\\\"") + "\"";

    private static void ExecuteSqlBatches(string connectionString, string script)
    {
        var batches = Regex.Split(script, @"^\s*GO\s*;?\s*$", RegexOptions.Multiline | RegexOptions.IgnoreCase);
        using var conn = new SqlConnection(connectionString);
        conn.Open();
        foreach (var batch in batches)
        {
            var text = batch.Trim();
            if (string.IsNullOrEmpty(text))
                continue;
            using var cmd = new SqlCommand(text, conn) { CommandTimeout = 0 };
            cmd.ExecuteNonQuery();
        }
    }
}
