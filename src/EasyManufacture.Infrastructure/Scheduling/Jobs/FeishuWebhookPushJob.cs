using EasyManufacture.Infrastructure.Legacy;
using EasyManufacture.Licence;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;
using System.Data;
using System.Globalization;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;

namespace EasyManufacture.Infrastructure.Scheduling.Jobs;

/// <summary>
/// 飞书群机器人推送：按 PushTime 推送，用 LastPushHour 防「当天」同槽重复（跨日自动失效，等效 0 点清空）。
/// PushTime 支持半小时槽（10 / 10.5）、时刻点（10.33=10:33）；填 * 或「随时」= 有数据且 IsPushed≠1 才推，成功后 IsPushed=1 不再推。
/// PushType：文本（默认）= msg_type text；表格/table = interactive 卡片 + table 组件。
/// 配置：WebhookType='飞书机器人'；Info+Keys；可选 Secret 加签；可选 Keyword（自定义关键词须出现在正文/卡片）。
/// </summary>
public sealed class FeishuWebhookPushJob
{
    private const int MaxTableColumns = 10;

    private readonly IHttpClientFactory _httpClientFactory;
    private readonly SystemLog _systemLog = new();

    public FeishuWebhookPushJob(IHttpClientFactory httpClientFactory) => _httpClientFactory = httpClientFactory;

    public async Task RunAsync(CancellationToken cancellationToken = default)
    {
        var now = DateTime.Now;
        double halfHourSlot = Math.Floor((now.Hour + now.Minute / 60.0) * 2) / 2.0;
        double clockHm = now.Hour + now.Minute / 100.0;
        string msg = "飞书机器人消息推送开始";
        try
        {
            // 跨日：IsPushed=0、LastPushHour=NULL（ModifyedOn 为昨天及更早）
            ResetCrossDayPushFlags("飞书机器人");

            DataTable dtWebhooks = SqlHelper.ExecuteDataTable(
                @"SELECT * FROM V_Dev_Webhook WHERE Status = 1 AND WebhookType = N'飞书机器人' Order by PushSort");
            if (dtWebhooks.Rows.Count == 0)
                return;

            foreach (DataRow configRow in dtWebhooks.Rows)
            {
                string info = configRow["Info"]?.ToString();
                string keys = configRow["Keys"]?.ToString();
                string pushTime = configRow["PushTime"]?.ToString();
                string pushTable = configRow["PushTable"]?.ToString();
                int maxPushCount = configRow["MaxPushCount"] != DBNull.Value ? Convert.ToInt32(configRow["MaxPushCount"]) : 1000;
                int pushInterval = configRow["PushInterval"] != DBNull.Value ? Convert.ToInt32(configRow["PushInterval"]) * 1000 : 1000;
                string pushType = configRow["PushType"]?.ToString();
                if (string.IsNullOrEmpty(pushType))
                    pushType = "文本";
                bool asTable = IsTablePushType(pushType);
                int id = Convert.ToInt32(configRow["ID"]);
                double lastPushSlot = GetEffectiveLastPushSlot(configRow, now);
                int isPushed = 0;
                if (configRow.Table.Columns.Contains("IsPushed") && configRow["IsPushed"] != DBNull.Value)
                    isPushed = Convert.ToInt32(configRow["IsPushed"]);
                string secret = configRow.Table.Columns.Contains("Secret")
                    ? configRow["Secret"]?.ToString()
                    : null;
                string keyword = configRow.Table.Columns.Contains("Keyword")
                    ? configRow["Keyword"]?.ToString()
                    : null;

                if (string.IsNullOrEmpty(info) || string.IsNullOrEmpty(keys) || string.IsNullOrEmpty(pushTime)
                    || string.IsNullOrEmpty(pushTable))
                {
                    continue;
                }

                bool pushWhenHasData = IsPushWhenHasData(pushTime);
                double currentSlot = 0;

                DataTable dtData;
                try
                {
                    dtData = SqlHelper.ExecuteDataTable($"SELECT * FROM {pushTable}");
                }
                catch (Exception ex)
                {
                    _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                        $"飞书读取推送表失败 PushTable={pushTable}：{ex.Message}", null, null);
                    continue;
                }

                if (pushWhenHasData)
                {
                    // 随时：IsPushed=1 表示已推过，不再推（不清空、不因表空复位）
                    if (isPushed == 1)
                        continue;
                    if (dtData.Rows.Count == 0)
                        continue;
                }
                else
                {
                    var pushTimeList = pushTime.Split(',')
                        .Select(x => x.Trim())
                        .Where(x => double.TryParse(x, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
                        .Select(x => double.Parse(x, CultureInfo.InvariantCulture))
                        .ToList();
                    if (pushTimeList.Count == 0)
                    {
                        pushTimeList = pushTime.Split(',')
                            .Select(x => x.Trim())
                            .Where(x => double.TryParse(x, out _))
                            .Select(double.Parse)
                            .ToList();
                    }

                    double? matchedSlot = null;
                    foreach (double target in pushTimeList)
                    {
                        if (IsHalfHourPushTime(target))
                        {
                            if (halfHourSlot >= target && halfHourSlot < target + 0.1)
                            {
                                matchedSlot = halfHourSlot;
                                break;
                            }
                        }
                        else
                        {
                            if (clockHm >= target && clockHm < target + 0.01)
                            {
                                matchedSlot = target;
                                break;
                            }
                        }
                    }

                    if (matchedSlot is null)
                        continue;

                    currentSlot = matchedSlot.Value;
                    if (Math.Abs(lastPushSlot - currentSlot) < 0.01)
                        continue;

                    if (dtData.Rows.Count == 0)
                        continue;

                    string slotLiteral = currentSlot.ToString(CultureInfo.InvariantCulture);
                    int affectRows = SqlHelper.ExecuteNonQuery($@"
UPDATE dbo.Dev_Webhook
SET LastPushHour = {slotLiteral}, ModifyedOn = GETDATE()
WHERE ID = {id}
  AND (
    LastPushHour IS NULL
    OR ABS(LastPushHour - {slotLiteral}) >= 0.01
    OR CAST(ModifyedOn AS DATE) < CAST(GETDATE() AS DATE)
  )");
                    if (affectRows == 0)
                        continue;
                }

                var keyList = keys.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries)
                    .Select(k => k.Trim())
                    .Where(k => !string.IsNullOrEmpty(k))
                    .ToList();
                if (keyList.Count == 0)
                    continue;

                string pushTitle = dtData.Columns.Contains("PushTitle")
                    ? dtData.Rows[0]["PushTitle"]?.ToString() ?? "APS推送"
                    : "APS推送";
                string? pushHeader = null;
                if (dtData.Columns.Contains("PushHeader")
                    && !string.IsNullOrWhiteSpace(dtData.Rows[0]["PushHeader"]?.ToString()))
                {
                    pushHeader = dtData.Rows[0]["PushHeader"]?.ToString()
                        ?.Replace("[PushTime]", DateTime.Now.ToString("yyyy/M/d HH:mm"));
                }
                else if (configRow.Table.Columns.Contains("Remark2")
                         && !string.IsNullOrWhiteSpace(configRow["Remark2"]?.ToString()))
                {
                    pushHeader = configRow["Remark2"]?.ToString()
                        ?.Replace("[PushTime]", DateTime.Now.ToString("yyyy/M/d HH:mm"));
                }

                int totalCount = dtData.Rows.Count;
                int sendTimes = (int)Math.Ceiling((double)totalCount / maxPushCount);
                var successCounts = keyList.ToDictionary(k => k, _ => 0);
                string pushTypeLabel = asTable ? "表格" : "文本";

                for (int i = 0; i < sendTimes; i++)
                {
                    int startIndex = i * maxPushCount;
                    int endIndex = Math.Min((i + 1) * maxPushCount, totalCount);

                    try
                    {
                        string json = asTable
                            ? BuildFeishuTablePayload(dtData, pushTitle, pushHeader, keyword, startIndex, endIndex, sendTimes, i, secret)
                            : BuildFeishuTextPayload(
                                BuildText(dtData, pushTitle, pushHeader, keyword, startIndex, endIndex, sendTimes, i),
                                secret);

                        foreach (var key in keyList)
                        {
                            string fullUrl = $"{info}{key}";
                            var content = new StringContent(json, Encoding.UTF8, "application/json");
                            var client = _httpClientFactory.CreateClient(nameof(FeishuWebhookPushJob));
                            var response = await client.PostAsync(fullUrl, content, cancellationToken).ConfigureAwait(false);
                            string result = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);

                            if (IsFeishuSuccess(response.IsSuccessStatusCode, result))
                            {
                                successCounts[key]++;
                                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送,
                                    $"飞书推送[{pushTypeLabel}](key:{key})成功(第{i + 1}批)，共{endIndex - startIndex}条", null, null);
                            }
                            else
                            {
                                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                                    $"飞书推送[{pushTypeLabel}](key:{key})失败(第{i + 1}批)，错误: {result}", null, null);
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                            $"飞书请求异常[{pushTypeLabel}](第{i + 1}批)：{ex.Message}", null, null);
                    }

                    if (i < sendTimes - 1 && pushInterval > 0)
                        await Task.Delay(pushInterval, cancellationToken).ConfigureAwait(false);
                }

                int successBatchTotal = successCounts.Values.Sum();
                string successSummary = string.Join("，", successCounts.Select(kv => $"key:{kv.Key}成功{kv.Value}批"));
                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送,
                    $"飞书消息推送完成[{pushTypeLabel}]，共{sendTimes}批，{successSummary}", null, null);

                // 随时模式：推送成功后标记 IsPushed=1，之后不再推
                if (pushWhenHasData && successBatchTotal > 0)
                {
                    SqlHelper.ExecuteNonQuery($@"
UPDATE dbo.Dev_Webhook
SET IsPushed = 1, ModifyedOn = GETDATE()
WHERE ID = {id} AND ISNULL(IsPushed, 0) <> 1");
                }
            }
        }
        catch (Exception ex)
        {
            msg = $"飞书获取消息内容失败：{ex.Message}";
            _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败, msg, null, null);
        }
    }

    private static string BuildText(
        DataTable dtData,
        string pushTitle,
        string? pushHeader,
        string? keyword,
        int startIndex,
        int endIndex,
        int sendTimes,
        int batchIndex)
    {
        var sb = new StringBuilder();
        if (!string.IsNullOrWhiteSpace(keyword))
            sb.AppendLine(keyword.Trim());

        if (!string.IsNullOrWhiteSpace(pushHeader))
        {
            sb.AppendLine(pushHeader.Trim());
            sb.AppendLine();
        }
        else
        {
            string titleLine = sendTimes == 1
                ? pushTitle
                : $"{pushTitle}({batchIndex + 1}/{sendTimes})";
            sb.AppendLine(titleLine);
            sb.AppendLine();
        }

        for (int j = startIndex; j < endIndex; j++)
        {
            foreach (DataColumn col in dtData.Columns)
            {
                if (IsSkipColumn(col.ColumnName))
                    continue;
                string value = dtData.Rows[j][col]?.ToString()?.Replace("\n", " ") ?? "";
                if (string.IsNullOrWhiteSpace(value))
                    continue;
                sb.AppendLine($"{col.ColumnName}：{value}");
            }

            sb.AppendLine("-----");
        }

        return sb.ToString();
    }

    /// <summary>飞书 interactive 卡片 + table 组件。</summary>
    private static string BuildFeishuTablePayload(
        DataTable dtData,
        string pushTitle,
        string? pushHeader,
        string? keyword,
        int startIndex,
        int endIndex,
        int sendTimes,
        int batchIndex,
        string? secret)
    {
        var dataColumns = dtData.Columns.Cast<DataColumn>()
            .Where(c => !IsSkipColumn(c.ColumnName))
            .Take(MaxTableColumns)
            .ToList();

        var columns = new JArray();
        for (int c = 0; c < dataColumns.Count; c++)
        {
            columns.Add(new JObject
            {
                ["name"] = $"c{c}",
                ["display_name"] = dataColumns[c].ColumnName,
                ["data_type"] = "text",
                ["width"] = "auto",
                ["horizontal_align"] = "left"
            });
        }

        var rows = new JArray();
        for (int j = startIndex; j < endIndex; j++)
        {
            var row = new JObject();
            for (int c = 0; c < dataColumns.Count; c++)
            {
                string value = dtData.Rows[j][dataColumns[c]]?.ToString()?.Replace("\n", " ") ?? "";
                row[$"c{c}"] = value;
            }
            rows.Add(row);
        }

        var elements = new JArray();
        if (!string.IsNullOrWhiteSpace(keyword))
        {
            elements.Add(new JObject
            {
                ["tag"] = "markdown",
                ["content"] = keyword.Trim()
            });
        }

        if (!string.IsNullOrWhiteSpace(pushHeader))
        {
            elements.Add(new JObject
            {
                ["tag"] = "markdown",
                ["content"] = pushHeader.Trim().Replace("\r\n", "\n")
            });
        }

        elements.Add(new JObject
        {
            ["tag"] = "table",
            ["page_size"] = Math.Max(endIndex - startIndex, 1),
            ["row_height"] = "low",
            ["header_style"] = new JObject
            {
                ["text_align"] = "left",
                ["text_size"] = "normal",
                ["background_style"] = "grey",
                ["text_color"] = "default",
                ["bold"] = true,
                ["lines"] = 1
            },
            ["columns"] = columns,
            ["rows"] = rows
        });

        string headerTitle = sendTimes == 1
            ? (string.IsNullOrWhiteSpace(pushTitle) ? "APS推送" : pushTitle)
            : $"{pushTitle}({batchIndex + 1}/{sendTimes})";

        var card = new JObject
        {
            ["schema"] = "2.0",
            ["config"] = new JObject
            {
                ["update_multi"] = true
            },
            ["header"] = new JObject
            {
                ["title"] = new JObject
                {
                    ["tag"] = "plain_text",
                    ["content"] = headerTitle
                },
                ["template"] = "blue"
            },
            ["body"] = new JObject
            {
                ["direction"] = "vertical",
                ["padding"] = "12px 12px 12px 12px",
                ["elements"] = elements
            }
        };

        var payload = new JObject
        {
            ["msg_type"] = "interactive",
            ["card"] = card
        };
        ApplyFeishuSign(payload, secret);
        return payload.ToString(Formatting.None);
    }

    private static string BuildFeishuTextPayload(string text, string? secret)
    {
        var payload = new JObject
        {
            ["msg_type"] = "text",
            ["content"] = new JObject
            {
                ["text"] = text
            }
        };
        ApplyFeishuSign(payload, secret);
        return payload.ToString(Formatting.None);
    }

    /// <summary>
    /// 飞书加签：timestamp 为秒；string_to_sign = timestamp + "\n" + secret；
    /// sign = Base64(HMAC-SHA256(key=string_to_sign, msg=空))，写入 JSON 体。
    /// </summary>
    private static void ApplyFeishuSign(JObject payload, string? secret)
    {
        if (string.IsNullOrWhiteSpace(secret))
            return;

        string timestamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture);
        string stringToSign = timestamp + "\n" + secret;
        using var hmac = new HMACSHA256(Encoding.UTF8.GetBytes(stringToSign));
        string sign = Convert.ToBase64String(hmac.ComputeHash(Array.Empty<byte>()));
        payload["timestamp"] = timestamp;
        payload["sign"] = sign;
    }

    private static bool IsTablePushType(string? pushType)
    {
        string t = (pushType ?? string.Empty).Trim();
        return t.Equals("表格", StringComparison.OrdinalIgnoreCase)
               || t.Equals("table", StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// LastPushHour 只防当天同槽；ModifyedOn 已跨日则视为已在 0 点清空（返回 -1）。
    /// </summary>
    private static double GetEffectiveLastPushSlot(DataRow configRow, DateTime now)
    {
        if (configRow["LastPushHour"] == DBNull.Value)
            return -1;
        if (configRow.Table.Columns.Contains("ModifyedOn")
            && configRow["ModifyedOn"] != DBNull.Value
            && Convert.ToDateTime(configRow["ModifyedOn"]).Date < now.Date)
        {
            return -1;
        }
        return Convert.ToDouble(configRow["LastPushHour"]);
    }

    /// <summary>跨日：IsPushed=0、LastPushHour=NULL（ModifyedOn 为昨天及更早）。</summary>
    private static void ResetCrossDayPushFlags(string webhookType)
    {
        SqlHelper.ExecuteNonQuery($@"
UPDATE dbo.Dev_Webhook
SET IsPushed = 0, LastPushHour = NULL
WHERE Status = 1
  AND WebhookType = N'{webhookType.Replace("'", "''")}'
  AND ModifyedOn IS NOT NULL
  AND CAST(ModifyedOn AS DATE) < CAST(GETDATE() AS DATE)
  AND (ISNULL(IsPushed, 0) = 1 OR LastPushHour IS NOT NULL)");
    }

    private static bool IsSkipColumn(string colName) =>
        colName.Equals("PushTitle", StringComparison.OrdinalIgnoreCase)
        || colName.Equals("PushHeader", StringComparison.OrdinalIgnoreCase)
        || colName.Equals("IsPushed", StringComparison.OrdinalIgnoreCase);

    /// <summary>PushTime 为 * / 随时 → 有数据且未推过才推。</summary>
    private static bool IsPushWhenHasData(string pushTime)
    {
        string t = (pushTime ?? string.Empty).Trim();
        return t == "*" || t == "随时";
    }

    private static bool IsHalfHourPushTime(double target)
    {
        double frac = Math.Abs(target - Math.Truncate(target));
        return frac < 0.001 || Math.Abs(frac - 0.5) < 0.001;
    }

    private static bool IsFeishuSuccess(bool httpOk, string body)
    {
        if (!httpOk || string.IsNullOrWhiteSpace(body))
            return false;
        try
        {
            var jo = JObject.Parse(body);
            if (jo["StatusCode"] != null)
                return jo["StatusCode"]!.Value<int>() == 0;
            return (jo["code"]?.Value<int>() ?? -1) == 0;
        }
        catch
        {
            return false;
        }
    }
}
