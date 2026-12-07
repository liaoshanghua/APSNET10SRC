using EasyManufacture.Application.Security;
using EasyManufacture.Domain.Options;
using EasyManufacture.Infrastructure.Services;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Options;

namespace EasyManufacture.Infrastructure.Scheduling;

/// <summary>启动时按配置批量将账号明文密码升级为 AES。</summary>
public sealed class AccountPasswordMigrateHostedService : IHostedService
{
    private readonly AccountPasswordMigrator _migrator;
    private readonly AccountSecurityOptions _options;
    private readonly ILogger<AccountPasswordMigrateHostedService> _logger;

    public AccountPasswordMigrateHostedService(
        AccountPasswordMigrator migrator,
        IOptions<AccountSecurityOptions> options,
        ILogger<AccountPasswordMigrateHostedService> logger)
    {
        _migrator = migrator;
        _options = options.Value;
        _logger = logger;
    }

    public Task StartAsync(CancellationToken cancellationToken)
    {
        AesPasswordHelper.Configure(_options);
        if (!_options.IsConfigured || !_options.MigrateOnStartup)
        {
            if (!_options.IsConfigured)
                _logger.LogInformation("未配置 AccountSecurity（Enabled+16位AesKey+16位AesIV），不处理账号密码加密");
            else
                _logger.LogInformation("MigrateOnStartup=false，跳过启动批量加密");
            return Task.CompletedTask;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                await _migrator.MigrateAsync(cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex)
            {
                _logger.LogError(ex, "启动批量加密账号密码失败（不影响 APS 继续启动）");
            }
        }, cancellationToken);

        return Task.CompletedTask;
    }

    public Task StopAsync(CancellationToken cancellationToken) => Task.CompletedTask;
}
