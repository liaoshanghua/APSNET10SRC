using System.Net;
using System.Text;
using EasyManufacture.Licence;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace EasyManufacture.Infrastructure.SystemInterface.K3Cloud;

/// <summary>
/// Net10 下金蝶 WebAPI（HttpClient），避免 Framework 版 Kingdee.CDP.WebApi.SDK 依赖 System.Web.HttpException。
/// </summary>
internal static class K3CloudHttp
{
    private static readonly object Sync = new();
    private static CookieContainer? Cookies;
    private static HttpClient? Http;
    private static string? ServerUrl;
    private static string? _loginUser;
    private static DateTime LoginAt = DateTime.MinValue;

    public static string ExcuteOperation(string formId, string opNumber, string dataJson)
    {
        EnsureLogin();
        var url = Combine(ServerUrl!, "Kingdee.BOS.WebApi.ServicesStub.DynamicFormService.ExcuteOperation.common.kdsvc");
        // 与官方 SDK 一致：parameters = [formid, opNumber, data]
        var body = JsonConvert.SerializeObject(new { parameters = new object[] { formId, opNumber, dataJson } });
        return PostJson(url, body);
    }

    public static string Save(string formId, string dataJson)
    {
        EnsureLogin();
        var url = Combine(ServerUrl!, "Kingdee.BOS.WebApi.ServicesStub.DynamicFormService.Save.common.kdsvc");
        var body = JsonConvert.SerializeObject(new { parameters = new object[] { formId, dataJson } });
        return PostJson(url, body);
    }

    private static void EnsureLogin(bool force = false)
    {
        var cfg = LicenceRuntime.Configuration;
        var acctId = FirstNonEmpty(cfg["App:X-KDApi-AcctID"], cfg["X-KDApi-AcctID"]);
        var appId = FirstNonEmpty(cfg["App:X-KDApi-AppID"], cfg["X-KDApi-AppID"]);
        var appSec = FirstNonEmpty(cfg["App:X-KDApi-AppSec"], cfg["X-KDApi-AppSec"]);
        // 第三方应用必须用金蝶代理用户，禁止用 APS 当前登录账号（否则会变成 liaoshanghua 等）
        var userName = FirstNonEmpty(cfg["App:X-KDApi-UserName"], cfg["X-KDApi-UserName"]);
        var orgNum = FirstNonEmpty(cfg["App:X-KDApi-OrgNum"], cfg["X-KDApi-OrgNum"]);
        var serverUrl = FirstNonEmpty(cfg["App:X-KDApi-ServerUrl"], cfg["X-KDApi-ServerUrl"])?.Trim() ?? "";

        if (string.IsNullOrWhiteSpace(serverUrl))
            throw new InvalidOperationException("未配置金蝶地址 App:X-KDApi-ServerUrl");
        if (string.IsNullOrWhiteSpace(acctId) || string.IsNullOrWhiteSpace(appId) || string.IsNullOrWhiteSpace(appSec))
            throw new InvalidOperationException("未配置金蝶账套/AppID/AppSec（App:X-KDApi-*）");
        if (string.IsNullOrWhiteSpace(userName))
            throw new InvalidOperationException("未配置金蝶用户 App:X-KDApi-UserName（须为金蝶已授权的第三方代理用户，勿用 APS 账号）");

        lock (Sync)
        {
            if (!force
                && Http != null
                && string.Equals(ServerUrl, serverUrl, StringComparison.OrdinalIgnoreCase)
                && string.Equals(_loginUser, userName, StringComparison.OrdinalIgnoreCase)
                && (DateTime.Now - LoginAt).TotalMinutes < 20)
                return;

            Cookies = new CookieContainer();
            Http?.Dispose();
            Http = new HttpClient(new HttpClientHandler
            {
                CookieContainer = Cookies,
                UseCookies = true,
                AutomaticDecompression = DecompressionMethods.All
            })
            {
                Timeout = TimeSpan.FromMinutes(10)
            };
            ServerUrl = serverUrl.TrimEnd('/') + "/";
            _loginUser = userName;

            var loginUrl = Combine(ServerUrl, "Kingdee.BOS.WebApi.ServicesStub.AuthService.LoginByAppSecret.common.kdsvc");
            // 优先对象体；失败再试 parameters 数组（部分私有云/版本只认数组）
            var loginBodies = new[]
            {
                JsonConvert.SerializeObject(new
                {
                    acctID = acctId,
                    username = userName,
                    appId,
                    appSecret = appSec,
                    lcid = 2052
                }),
                JsonConvert.SerializeObject(new
                {
                    parameters = new object[] { acctId, userName, appId, appSec, 2052 }
                }),
                // 部分环境 LoginByAppSecret 还要组织编码
                string.IsNullOrWhiteSpace(orgNum)
                    ? null
                    : JsonConvert.SerializeObject(new
                    {
                        acctID = acctId,
                        username = userName,
                        appId,
                        appSecret = appSec,
                        lcid = 2052,
                        orgNum
                    })
            }.Where(x => x != null).Cast<string>().ToArray();

            string? res = null;
            JObject? jo = null;
            var ok = false;
            foreach (var loginBody in loginBodies)
            {
                res = PostJson(loginUrl, loginBody);
                jo = JObject.Parse(res);
                var loginType = jo["LoginResultType"]?.ToString();
                ok = loginType == "1"
                     || string.Equals(jo["IsSuccessByAPI"]?.ToString(), "True", StringComparison.OrdinalIgnoreCase)
                     || string.Equals(jo["IsSuccessByAPI"]?.ToString(), "true", StringComparison.OrdinalIgnoreCase);
                if (ok) break;
            }

            if (!ok || jo == null)
            {
                var msg = jo?["Message"]?.ToString()
                          ?? jo?["MessageCode"]?.ToString()
                          ?? res
                          ?? "未知错误";
                throw new InvalidOperationException(
                    $"金蝶登录失败：{msg}（请核对 App:X-KDApi-UserName={userName}、AcctID、AppID/AppSec 是否为金蝶已授权第三方应用）");
            }

            LoginAt = DateTime.Now;
        }
    }

    private static string? FirstNonEmpty(params string?[] values)
    {
        foreach (var v in values)
        {
            if (!string.IsNullOrWhiteSpace(v))
                return v.Trim();
        }
        return null;
    }

    private static string PostJson(string url, string json)
    {
        using var req = new HttpRequestMessage(HttpMethod.Post, url);
        req.Content = new StringContent(json, Encoding.UTF8, "application/json");
        var resp = Http!.Send(req);
        var text = resp.Content.ReadAsStringAsync().GetAwaiter().GetResult();
        if (!resp.IsSuccessStatusCode)
            throw new InvalidOperationException($"金蝶 HTTP {(int)resp.StatusCode}：{text}");
        return text;
    }

    private static string Combine(string serverUrl, string relative)
    {
        serverUrl = serverUrl.TrimEnd('/') + "/";
        // 兼容配置写成 .../k3cloud/ 或 .../K3Cloud/
        return serverUrl + relative.TrimStart('/');
    }
}
