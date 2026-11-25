using Dapper;
using EasyManufacture.Application.Security;
using EasyManufacture.Domain.Options;
using EasyManufacture.Infrastructure.Data;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace EasyManufacture.Infrastructure.Services;

/// <summary>启动时将 Dev_Account 明文密码批量升级为 AES。</summary>
public sealed class AccountPasswordMigrator
{
    private readonly ISqlConnectionFactory _factory;
    private readonly AccountSecurityOptions _options;
    private readonly ILogger<AccountPasswordMigrator> _logger;

    public AccountPasswordMigrator(
        ISqlConnectionFactory factory,
        IOptions<AccountSecurityOptions> options,
        ILogger<AccountPasswordMigrator> logger)
    {
        _factory = factory;
        _options = options.Value;
        _logger = logger;
    }

    public async Task<(int Updated, int SkippedMd5, int SkippedEmpty)> MigrateAsync(CancellationToken cancellationToken = default)
    {
        AesPasswordHelper.Configure(_options);
        if (!_options.IsConfigured)
        {
            _logger.LogInformation("账号密码 AES 未配置（AccountSecurity），跳过批量升级");
            return (0, 0, 0);
        }

        await using var conn = _factory.CreateConnection();
        await conn.OpenAsync(cancellationToken);

        var rows = (await conn.QueryAsync<(string Account, string? Pwd)>(
            new CommandDefinition(
                """
                SELECT Account, Pwd
                FROM dbo.Dev_Account WITH (NOLOCK)
                WHERE Pwd IS NOT NULL
                  AND Pwd <> ''
                """,
                cancellationToken: cancellationToken))).ToList();

        var updated = 0;
        var skippedMd5 = 0;
        var skippedEmpty = 0;

        foreach (var row in rows)
        {
            cancellationToken.ThrowIfCancellationRequested();
            var pwd = row.Pwd?.Trim() ?? "";
            if (pwd.Length == 0)
            {
                skippedEmpty++;
                continue;
            }

            // MD5 不可逆，无法在启动时转 AES，等用户明文登录后再升
            if (Md5Helper.IsMd5Hash(pwd))
            {
                skippedMd5++;
                continue;
            }

            // 已是无前缀密文：跳过；带历史 AES: 前缀：解出后重写成无前缀
            if (AesPasswordHelper.IsAesCipher(pwd, _options))
            {
                if (!pwd.StartsWith(AesPasswordHelper.Prefix, StringComparison.Ordinal))
                    continue;

                var plain = AesPasswordHelper.TryDecrypt(pwd, _options);
                if (plain == null)
                    continue;
                pwd = plain;
            }

            var cipher = AesPasswordHelper.Encrypt(pwd, _options);
            var n = await conn.ExecuteAsync(
                new CommandDefinition(
                    """
                    UPDATE dbo.Dev_Account
                    SET Pwd = @cipher, ModifyedOn = GETDATE()
                    WHERE Account = @account
                      AND Pwd = @oldPwd
                    """,
                    new { cipher, account = row.Account, oldPwd = row.Pwd },
                    cancellationToken: cancellationToken));
            if (n > 0)
                updated++;
        }

        _logger.LogInformation(
            "账号密码 AES 批量升级完成：更新 {Updated}，跳过 MD5 {SkippedMd5}，跳过空 {SkippedEmpty}，扫描 {Total}",
            updated, skippedMd5, skippedEmpty, rows.Count);
        return (updated, skippedMd5, skippedEmpty);
    }
}
