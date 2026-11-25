namespace EasyManufacture.Domain.Data;

/// <summary>
/// 内网 SQL Server 常用自签名/无 TLS；Microsoft.Data.SqlClient 默认 Encrypt=True 会在预登录被远端掐断。
/// </summary>
public static class SqlConnectionStringHelper
{
    public static string Normalize(string? connectionString)
    {
        if (string.IsNullOrWhiteSpace(connectionString))
            return string.Empty;

        var value = connectionString.Trim();

        // TrustServerCertificate：未配或非 true 时强制 True（与自签名证书兼容）
        if (TryGetKeyValue(value, "TrustServerCertificate", out var trustValue))
        {
            if (!IsTrue(trustValue))
                value = ReplaceKeyValue(value, "TrustServerCertificate", "True");
        }
        else
        {
            value = value.EndsWith(';')
                ? value + "TrustServerCertificate=True"
                : value + ";TrustServerCertificate=True";
        }

        // Encrypt：未显式配置时默认 False，避免内网 SQL 预登录 TLS 被强制关闭连接
        if (!TryGetKeyValue(value, "Encrypt", out _))
        {
            value = value.EndsWith(';')
                ? value + "Encrypt=False"
                : value + ";Encrypt=False";
        }

        return value;
    }

    private static bool TryGetKeyValue(string connectionString, string key, out string value)
    {
        foreach (var part in connectionString.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var idx = part.IndexOf('=');
            if (idx <= 0)
                continue;
            if (part[..idx].Trim().Equals(key, StringComparison.OrdinalIgnoreCase))
            {
                value = part[(idx + 1)..].Trim();
                return true;
            }
        }

        value = string.Empty;
        return false;
    }

    private static string ReplaceKeyValue(string connectionString, string key, string newValue)
    {
        var parts = connectionString.Split(';', StringSplitOptions.RemoveEmptyEntries);
        for (var i = 0; i < parts.Length; i++)
        {
            var idx = parts[i].IndexOf('=');
            if (idx <= 0)
                continue;
            if (parts[i][..idx].Trim().Equals(key, StringComparison.OrdinalIgnoreCase))
            {
                parts[i] = $"{key}={newValue}";
                return string.Join(';', parts);
            }
        }

        return connectionString;
    }

    private static bool IsTrue(string value) =>
        value.Equals("true", StringComparison.OrdinalIgnoreCase)
        || value.Equals("yes", StringComparison.OrdinalIgnoreCase)
        || value == "1";
}
