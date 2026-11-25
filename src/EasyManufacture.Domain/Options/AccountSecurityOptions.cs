namespace EasyManufacture.Domain.Options;

/// <summary>账号密码 AES 加密（Dev_Account.Pwd）。未配置或 Enabled=false 时完全不处理。</summary>
public sealed class AccountSecurityOptions
{
    public const string SectionName = "AccountSecurity";

    /// <summary>是否启用。须同时配置合法 AesKey/AesIV 才真正生效。</summary>
    public bool Enabled { get; set; }

    /// <summary>启动时批量把明文密码写成 AES Base64（已是密文的跳过；历史 AES: 前缀会去掉）。默认 true。</summary>
    public bool MigrateOnStartup { get; set; } = true;

    /// <summary>AES-128 Key，恰好 16 个字符（必填，无默认）。</summary>
    public string AesKey { get; set; } = "";

    /// <summary>AES IV，恰好 16 个字符（必填，无默认）。</summary>
    public string AesIV { get; set; } = "";

    /// <summary>appsettings 已正确配置并启用。</summary>
    public bool IsConfigured =>
        Enabled
        && !string.IsNullOrWhiteSpace(AesKey)
        && !string.IsNullOrWhiteSpace(AesIV)
        && AesKey.Trim().Length == 16
        && AesIV.Trim().Length == 16;
}
