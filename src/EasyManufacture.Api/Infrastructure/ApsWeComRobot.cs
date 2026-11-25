using System.Net.Http;
using System.Text;
using System.Text.Json;

namespace EasyManufacture.Api.Infrastructure;

internal static class ApsWeComRobot
{
    public static bool IsValidWebhookUrl(string? url)
    {
        if (string.IsNullOrWhiteSpace(url))
            return false;
        if (!Uri.TryCreate(url.Trim(), UriKind.Absolute, out var uri))
            return false;
        if (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp)
            return false;
        return uri.Host.Equals("qyapi.weixin.qq.com", StringComparison.OrdinalIgnoreCase)
               && uri.AbsolutePath.Contains("/cgi-bin/webhook/send", StringComparison.OrdinalIgnoreCase);
    }

    public static async Task<(bool Ok, string Message)> SendTextAsync(
        HttpClient http,
        string webhookUrl,
        string content,
        CancellationToken cancellationToken = default)
    {
        if (!IsValidWebhookUrl(webhookUrl))
            return (false, "请输入企业微信机器人 webhook 地址（qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...）。");

        var text = TruncateUtf8(content.Trim(), 2000);
        var payload = JsonSerializer.Serialize(new
        {
            msgtype = "text",
            text = new { content = text }
        });

        return await PostWebhookAsync(http, webhookUrl, payload, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// 企业微信 markdown。颜色仅支持 info / comment / warning（橙红，接近标红）。
    /// </summary>
    public static async Task<(bool Ok, string Message)> SendMarkdownAsync(
        HttpClient http,
        string webhookUrl,
        string markdown,
        CancellationToken cancellationToken = default)
    {
        if (!IsValidWebhookUrl(webhookUrl))
            return (false, "请输入企业微信机器人 webhook 地址（qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...）。");

        var content = TruncateUtf8(markdown.Trim(), 4096);
        var payload = JsonSerializer.Serialize(new
        {
            msgtype = "markdown",
            markdown = new { content }
        });

        return await PostWebhookAsync(http, webhookUrl, payload, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>
    /// 企业微信 markdown_v2（与业务「消息推送」一致，支持 GFM 表格）。
    /// </summary>
    public static async Task<(bool Ok, string Message)> SendMarkdownV2Async(
        HttpClient http,
        string webhookUrl,
        string markdown,
        CancellationToken cancellationToken = default)
    {
        if (!IsValidWebhookUrl(webhookUrl))
            return (false, "请输入企业微信机器人 webhook 地址（qyapi.weixin.qq.com/cgi-bin/webhook/send?key=...）。");

        // markdown_v2 官方上限较大，仍做防护截断
        var content = TruncateUtf8(markdown.Trim(), 4096);
        var payload = JsonSerializer.Serialize(new
        {
            msgtype = "markdown_v2",
            markdown_v2 = new { content }
        });

        return await PostWebhookAsync(http, webhookUrl, payload, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>企微 markdown 醒目色（官方 warning = 橙红）。</summary>
    public static string Warning(string text) =>
        "<font color=\"warning\">" + (text ?? "") + "</font>";

    private static async Task<(bool Ok, string Message)> PostWebhookAsync(
        HttpClient http,
        string webhookUrl,
        string payload,
        CancellationToken cancellationToken)
    {
        using var req = new StringContent(payload, Encoding.UTF8, "application/json");
        using var resp = await http.PostAsync(webhookUrl.Trim(), req, cancellationToken).ConfigureAwait(false);
        var body = await resp.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
        if (!resp.IsSuccessStatusCode)
            return (false, $"HTTP {(int)resp.StatusCode}：{body}");

        try
        {
            using var doc = JsonDocument.Parse(body);
            var err = doc.RootElement.TryGetProperty("errcode", out var code) ? code.GetInt32() : -1;
            var msg = doc.RootElement.TryGetProperty("errmsg", out var m) ? m.GetString() : body;
            if (err != 0)
                return (false, $"errcode={err} {msg}");
            return (true, "已推送到企业微信。");
        }
        catch
        {
            return (false, body);
        }
    }

    private static string TruncateUtf8(string value, int maxBytes)
    {
        var bytes = Encoding.UTF8.GetBytes(value);
        if (bytes.Length <= maxBytes)
            return value;
        return Encoding.UTF8.GetString(bytes, 0, maxBytes) + "…";
    }
}
