using System.Data;
using Dapper;
using EasyManufacture.Application.Abstractions;
using EasyManufacture.Application.Security;
using EasyManufacture.Domain.Models;
using EasyManufacture.Domain.Options;
using EasyManufacture.Infrastructure.Data;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Options;

namespace EasyManufacture.Infrastructure.Services;

/// <summary>
/// 账号数据访问（Dapper）。
/// 查库逻辑移植自 <c>EasyManufacture.Entitys.Ex.V_Dev_Account.CheckDev_Account</c>；
/// 登录外壳（限流、日志）在 <see cref="LicenceLoginService"/>。
/// </summary>
public sealed class AccountService : IAccountService
{
    private readonly ISqlConnectionFactory _factory;
    private readonly AccountSecurityOptions _security;

    private const string AccountSelectColumns =
        "Account, Name, Pwd, Status, OrganizeID, WorkFlowInstanceID, Extend1, Extend2, Extend3";

    public AccountService(ISqlConnectionFactory factory, IOptions<AccountSecurityOptions> security)
    {
        _factory = factory;
        _security = security.Value;
        AesPasswordHelper.Configure(_security);
    }

    /// <inheritdoc />
    public async Task<DevAccount?> CheckAccountAsync(string account, string pwd, bool isAutoLogin = false, CancellationToken cancellationToken = default)
    {
        account = account.Trim().TrimEnd('.');
        pwd = pwd.Trim();
        AesPasswordHelper.Configure(_security);

        await using var conn = _factory.CreateConnection();
        await conn.OpenAsync(cancellationToken);

        // 未配置 AES：保持旧逻辑（SQL 明文/MD5 匹配；MD5 登录后写回明文）
        if (!_security.IsConfigured)
            return await CheckAccountLegacyAsync(conn, account, pwd, isAutoLogin, cancellationToken);

        var sql = $@"
SELECT TOP 1 {AccountSelectColumns}
FROM V_Dev_Account WITH (NOLOCK)
WHERE (Account = @account OR Name = @account)
  AND Status = 1";

        var user = await conn.QueryFirstOrDefaultAsync<DevAccount>(
            new CommandDefinition(sql, new { account }, cancellationToken: cancellationToken));

        if (user == null && isAutoLogin)
        {
            user = await conn.QueryFirstOrDefaultAsync<DevAccount>(
                new CommandDefinition(
                    $"SELECT TOP 1 {AccountSelectColumns} FROM V_Dev_Account WITH (NOLOCK) WHERE Account = @account",
                    new { account },
                    cancellationToken: cancellationToken));
        }

        if (user == null)
            return null;

        if (!isAutoLogin)
        {
            if (!AesPasswordHelper.Verify(user.Pwd, pwd, _security))
                return null;

            if (AesPasswordHelper.ShouldUpgradeToAes(user.Pwd, pwd, _security))
            {
                var cipher = AesPasswordHelper.Encrypt(pwd, _security);
                await conn.ExecuteAsync(
                    new CommandDefinition(
                        "UPDATE Dev_Account SET Pwd = @cipher, ModifyedOn = GETDATE() WHERE Account = @account",
                        new { cipher, account = user.Account },
                        cancellationToken: cancellationToken));
                user.Pwd = cipher;
            }
        }

        await FillOrganizeIdsAsync(conn, user, cancellationToken);
        return user;
    }

    /// <summary>未启用 AccountSecurity 时的原登录逻辑。</summary>
    private static async Task<DevAccount?> CheckAccountLegacyAsync(
        SqlConnection conn,
        string account,
        string pwd,
        bool isAutoLogin,
        CancellationToken cancellationToken)
    {
        var md5Pwd = Md5Helper.Encrypt(pwd);
        var sql = $@"
SELECT TOP 1 {AccountSelectColumns}
FROM V_Dev_Account WITH (NOLOCK)
WHERE (Account = @account OR Name = @account)
  AND (Pwd = @pwd OR Pwd = @md5Pwd)
  AND Status = 1";

        var user = await conn.QueryFirstOrDefaultAsync<DevAccount>(
            new CommandDefinition(sql, new { account, pwd, md5Pwd }, cancellationToken: cancellationToken));

        if (user == null && isAutoLogin)
        {
            user = await conn.QueryFirstOrDefaultAsync<DevAccount>(
                new CommandDefinition(
                    $"SELECT TOP 1 {AccountSelectColumns} FROM V_Dev_Account WITH (NOLOCK) WHERE Account = @account",
                    new { account },
                    cancellationToken: cancellationToken));
        }

        if (user != null && !string.IsNullOrEmpty(pwd) && Md5Helper.IsMd5Hash(user.Pwd))
        {
            await conn.ExecuteAsync(
                new CommandDefinition(
                    "UPDATE Dev_Account SET Pwd = @pwd, ModifyedOn = GETDATE() WHERE Account = @account",
                    new { pwd, account = user.Account },
                    cancellationToken: cancellationToken));
            user.Pwd = pwd;
        }

        if (user != null)
            await FillOrganizeIdsAsync(conn, user, cancellationToken);

        return user;
    }

    /// <inheritdoc />
    public async Task<DevAccount?> GetByAccountAsync(string account, CancellationToken cancellationToken = default)
    {
        await using var conn = _factory.CreateConnection();
        await conn.OpenAsync(cancellationToken);
        var user = await conn.QueryFirstOrDefaultAsync<DevAccount>(
            new CommandDefinition(
                $"SELECT TOP 1 {AccountSelectColumns} FROM V_Dev_Account WITH (NOLOCK) WHERE Account = @account AND Status = 1",
                new { account },
                cancellationToken: cancellationToken));

        if (user != null)
            await FillOrganizeIdsAsync(conn, user, cancellationToken);

        return user;
    }

    /// <inheritdoc />
    public async Task<IReadOnlyList<RoleMapItem>> GetRoleMapsAsync(string account, CancellationToken cancellationToken = default)
    {
        await using var conn = _factory.CreateConnection();
        await conn.OpenAsync(cancellationToken);
        var list = await conn.QueryAsync<RoleMapItem>(
            new CommandDefinition(
                @"SELECT Account, Email, Name, RoleName, ID, RoleID
FROM V_Dev_RoleMap WITH (NOLOCK)
WHERE Account = @account",
                new { account },
                cancellationToken: cancellationToken));
        return list.ToList();
    }

    /// <inheritdoc />
    public async Task<IReadOnlyList<object>> GetButtonMenuRoleMapAsync(string account, CancellationToken cancellationToken = default)
    {
        await using var conn = _factory.CreateConnection();
        await conn.OpenAsync(cancellationToken);
        var rows = await conn.QueryAsync(
            new CommandDefinition(@"
SELECT *, ButtonName AS BtnName, OnClick AS Methods, ButtonType AS Type
FROM V_Dev_ButtonMenuRoleMapRead WITH (NOLOCK)
WHERE RoleID IN (
    SELECT RoleID FROM Dev_RoleMap WITH (NOLOCK) WHERE Account = @account
    UNION ALL
    SELECT C.RoleID FROM Dev_RoleMap A WITH (NOLOCK)
    INNER JOIN Dev_Role B WITH (NOLOCK) ON A.RoleID = B.RoleID
    INNER JOIN Dev_Role C WITH (NOLOCK) ON C.ParentID = B.RoleID
    WHERE A.Account = @account
)
ORDER BY ViewSort", new { account }, cancellationToken: cancellationToken));

        return rows.Cast<object>().ToList();
    }

    private static async Task FillOrganizeIdsAsync(SqlConnection conn, DevAccount user, CancellationToken cancellationToken)
    {
        if (user.OrganizeID is not > 0)
            return;

        var organizeId = user.OrganizeID.Value;

        var centerParams = new DynamicParameters();
        centerParams.Add("OrganizeID", organizeId, DbType.Int32, ParameterDirection.InputOutput);
        centerParams.Add("organizeTypeID", 2, DbType.Int32);
        await conn.ExecuteAsync(
            new CommandDefinition(
                "P_GetOrganizeID",
                centerParams,
                commandType: CommandType.StoredProcedure,
                cancellationToken: cancellationToken));
        user.CenterID = centerParams.Get<int>("OrganizeID");

        var groupParams = new DynamicParameters();
        groupParams.Add("OrganizeID", user.CenterID.Value, DbType.Int32, ParameterDirection.InputOutput);
        groupParams.Add("organizeTypeID", 0, DbType.Int32);
        await conn.ExecuteAsync(
            new CommandDefinition(
                "P_GetOrganizeID",
                groupParams,
                commandType: CommandType.StoredProcedure,
                cancellationToken: cancellationToken));
        user.GroupID = groupParams.Get<int>("OrganizeID");
    }
}
