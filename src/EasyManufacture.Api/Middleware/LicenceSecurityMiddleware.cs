using EasyManufacture.Licence;
using System.Reflection;
using System.Text.Json;

namespace EasyManufacture.Api.Middleware;

/// <summary>IP 锁定与高频访问检测（对应旧版 AppInfo.IsSafe / CheckLogCount）。</summary>
/// <remarks>授权不受限（不 403）。过期延迟仅在 APSData：非本机且未注册时 Sleep 3 秒；本机 127 不睡眠。</remarks>
[Obfuscation(Exclude = true, ApplyToMembers = true)]
public sealed class LicenceSecurityMiddleware
{
    private readonly RequestDelegate _next;

    public LicenceSecurityMiddleware(RequestDelegate next) => _next = next;

    public async Task InvokeAsync(HttpContext context)
    {
        if (AppInfo.IsSafe)
        {
            if (AppInfo.IsLock())
            {
                context.Response.StatusCode = StatusCodes.Status429TooManyRequests;
                await context.Response.WriteAsync(JsonSerializer.Serialize(new { result = false, msg = "IP已被锁定，请稍后再试" }));
                return;
            }
            AppInfo.CheckLogCount();
        }

        await _next(context);
    }
}
