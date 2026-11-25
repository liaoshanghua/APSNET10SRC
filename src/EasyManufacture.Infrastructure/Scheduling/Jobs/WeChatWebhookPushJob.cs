using EasyManufacture.Infrastructure.Legacy;
using EasyManufacture.Licence;
using Newtonsoft.Json;
using System.Data;
using System.Globalization;
using System.Net.Http;
using System.Text;

namespace EasyManufacture.Infrastructure.Scheduling.Jobs;

/// <summary>
/// 企业微信群机器人推送。
/// PushTime：半小时槽（如 8.5,12,17.5）；填 * 或「随时」= 有数据且 IsPushed≠1 才推，成功后 IsPushed=1。
/// LastPushHour 防「当天」同槽重复（跨日自动失效，等效 0 点清空）。
/// </summary>
public sealed class WeChatWebhookPushJob
{
    private readonly IHttpClientFactory _httpClientFactory;
    private readonly SystemLog _systemLog = new();

    public WeChatWebhookPushJob(IHttpClientFactory httpClientFactory) => _httpClientFactory = httpClientFactory;

    public async Task RunAsync(CancellationToken cancellationToken = default)
    {
        var now = DateTime.Now;
        double currentSlot = Math.Floor((now.Hour + now.Minute / 60.0) * 2) / 2.0;
        string msg = "企业微信机器人消息推送开始";
        try
        {
            // 跨日：IsPushed=0、LastPushHour=NULL（ModifyedOn 为昨天及更早）
            ResetCrossDayPushFlags("企业微信机器人");

            DataTable dtWebhooks = SqlHelper.ExecuteDataTable(
                @"SELECT * FROM V_Dev_Webhook WHERE Status = 1 AND WebhookType = N'企业微信机器人' Order by PushSort");
            if (dtWebhooks.Rows.Count == 0)
            {
                return;
            }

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
                int id = Convert.ToInt32(configRow["ID"]);
                int pushTimes = configRow["PushTimes"] != DBNull.Value ? Convert.ToInt32(configRow["PushTimes"]) : 0;
                int remainPushTimes = configRow["RemainPushTimes"] != DBNull.Value ? Convert.ToInt32(configRow["RemainPushTimes"]) : 0;
                double lastPushSlot = GetEffectiveLastPushSlot(configRow, now);
                int isPushed = 0;
                if (configRow.Table.Columns.Contains("IsPushed") && configRow["IsPushed"] != DBNull.Value)
                    isPushed = Convert.ToInt32(configRow["IsPushed"]);

                if (string.IsNullOrEmpty(info) || string.IsNullOrEmpty(keys) || string.IsNullOrEmpty(pushTime)
                    || string.IsNullOrEmpty(pushTable))
                {
                    msg = $"{pushTable}的数据推送数据配置缺失，跳过该表的数据推送";
                    continue;
                }

                bool pushWhenHasData = IsPushWhenHasData(pushTime);

                DataTable dtData;
                try
                {
                    dtData = SqlHelper.ExecuteDataTable($"SELECT * FROM {pushTable}");
                }
                catch (Exception ex)
                {
                    _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                        $"企微读取推送表失败 PushTable={pushTable}：{ex.Message}", null, null);
                    continue;
                }

                if (pushWhenHasData)
                {
                    // 随时：有数据且未推过才推；成功后 IsPushed=1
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
                    bool shouldPush = pushTimeList.Any(target => currentSlot >= target && currentSlot < target + 0.1);
                    if (!shouldPush)
                        continue;

                    if (Math.Abs(lastPushSlot - currentSlot) < 0.01)
                        continue;

                    if (remainPushTimes <= 0 || remainPushTimes > pushTimes)
                        continue;

                    if (dtData.Rows.Count == 0)
                        continue;

                    string slotLiteral = currentSlot.ToString(CultureInfo.InvariantCulture);
                    int affectRows = SqlHelper.ExecuteNonQuery($@"
UPDATE dbo.Dev_Webhook
SET RemainPushTimes = RemainPushTimes - 1,
    LastPushHour = {slotLiteral},
    ModifyedOn = GETDATE()
WHERE ID = {id}
  AND RemainPushTimes > 0
  AND RemainPushTimes <= {pushTimes}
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

                string pushTitle = "APS推送";
                if (dtData.Columns.Contains("PushTitle")
                    && !string.IsNullOrWhiteSpace(dtData.Rows[0]["PushTitle"]?.ToString()))
                {
                    pushTitle = dtData.Rows[0]["PushTitle"]!.ToString()!;
                }
                else if (configRow.Table.Columns.Contains("Remark2")
                         && !string.IsNullOrWhiteSpace(configRow["Remark2"]?.ToString()))
                {
                    pushTitle = configRow["Remark2"]!.ToString()!
                        .Replace("[PushTime]", DateTime.Now.ToString("yyyy/M/d HH:mm"));
                }

                int totalCount = dtData.Rows.Count;
                int sendTimes = (int)Math.Ceiling((double)totalCount / maxPushCount);
                var successCounts = keyList.ToDictionary(k => k, _ => 0);

                for (int i = 0; i < sendTimes; i++)
                {
                    int startIndex = i * maxPushCount;
                    int endIndex = Math.Min((i + 1) * maxPushCount, totalCount);
                    string markdown = BuildMarkdown(dtData, pushTitle, pushType, startIndex, endIndex, sendTimes, i);

                    var contentJson = new
                    {
                        msgtype = "markdown_v2",
                        markdown_v2 = new { content = markdown }
                    };

                    try
                    {
                        var json = JsonConvert.SerializeObject(contentJson);
                        foreach (var key in keyList)
                        {
                            var fullUrl = $"{info}{key}";
                            var content = new StringContent(json, Encoding.UTF8, "application/json");
                            var client = _httpClientFactory.CreateClient(nameof(WeChatWebhookPushJob));
                            var response = await client.PostAsync(fullUrl, content, cancellationToken).ConfigureAwait(false);
                            string result = await response.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);

                            if (response.IsSuccessStatusCode && IsWeComSuccess(result))
                            {
                                successCounts[key]++;
                                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送,
                                    $"信息推送(key:{key})成功(第{i + 1}批)，共{endIndex - startIndex}条", null, null);
                            }
                            else
                            {
                                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                                    $"信息推送(key:{key})失败(第{i + 1}批)，错误: {result}", null, null);
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败,
                            $"请求异常(第{i + 1}批)：{ex.Message}", null, null);
                    }

                    if (i < sendTimes - 1 && pushInterval > 0)
                        await Task.Delay(pushInterval, cancellationToken).ConfigureAwait(false);
                }

                int successBatchTotal = successCounts.Values.Sum();
                string successSummary = string.Join("，", successCounts.Select(kv => $"key:{kv.Key}成功{kv.Value}批"));
                _systemLog.SaveLog(SystemLog.SystemLogType.接口推送,
                    $"消息推送完成，共{sendTimes}批，{successSummary}", null, null);

                if (pushWhenHasData && successBatchTotal > 0)
                {
                    SqlHelper.ExecuteNonQuery($@"
UPDATE dbo.Dev_Webhook
SET IsPushed = 1, ModifyedOn = GETDATE()
WHERE ID = {id} AND ISNULL(IsPushed, 0) <> 1");
                }
            }

            msg = "全部数据推送完成";
        }
        catch (Exception ex)
        {
            msg = $"获取消息内容失败：{ex.Message}";
            _systemLog.SaveLog(SystemLog.SystemLogType.接口推送失败, msg, null, null);
        }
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

    private static bool IsPushWhenHasData(string? pushTime)
    {
        if (string.IsNullOrWhiteSpace(pushTime))
            return false;
        var t = pushTime.Trim();
        return t == "*" || t == "＊" || string.Equals(t, "随时", StringComparison.OrdinalIgnoreCase);
    }

    private static bool IsWeComSuccess(string body)
    {
        if (string.IsNullOrWhiteSpace(body))
            return true;
        try
        {
            var obj = JsonConvert.DeserializeObject<Dictionary<string, object>>(body);
            if (obj != null && obj.TryGetValue("errcode", out var codeObj))
            {
                if (int.TryParse(codeObj?.ToString(), out var code))
                    return code == 0;
            }
        }
        catch
        {
            // ignore
        }
        return true;
    }

    private static string BuildMarkdown(
        DataTable dtData,
        string pushTitle,
        string pushType,
        int startIndex,
        int endIndex,
        int sendTimes,
        int batchIndex)
    {
        var markdownContent = new StringBuilder();
        if (pushType == "表格")
        {
            markdownContent.AppendLine($"# {pushTitle}\n");
            var headers = new List<string>();
            foreach (DataColumn col in dtData.Columns)
            {
                if (IsSkipColumn(col.ColumnName))
                    continue;
                headers.Add(col.ColumnName);
            }

            markdownContent.AppendLine("| " + string.Join(" | ", headers) + " |");
            markdownContent.AppendLine("|" + string.Join("|", headers.Select(_ => " :---- ")) + "|");

            for (int j = startIndex; j < endIndex; j++)
            {
                var rowData = new List<string>();
                foreach (DataColumn col in dtData.Columns)
                {
                    if (IsSkipColumn(col.ColumnName))
                        continue;
                    rowData.Add(dtData.Rows[j][col.ColumnName]?.ToString()?.Replace("|", "｜") ?? "");
                }
                markdownContent.AppendLine("| " + string.Join(" | ", rowData) + " |");
            }
            return markdownContent.ToString();
        }

        // 卡片 / 文本：字段块
        string titleLine = sendTimes == 1
            ? $"# {pushTitle}\n"
            : $"# {pushTitle}{batchIndex + 1}\n";
        markdownContent.AppendLine(titleLine);

        for (int j = startIndex; j < endIndex; j++)
        {
            foreach (DataColumn col in dtData.Columns)
            {
                if (IsSkipColumn(col.ColumnName))
                    continue;
                string value = dtData.Rows[j][col]?.ToString()?.Replace("\n", " ").Replace("|", "｜") ?? "";
                markdownContent.AppendLine($"**{col.ColumnName}：** {value} \n");
            }
            markdownContent.AppendLine("\n---\n");
        }

        return markdownContent.ToString();
    }

    private static bool IsSkipColumn(string colName) =>
        colName.Equals("PushTitle", StringComparison.OrdinalIgnoreCase)
        || colName.Equals("PushHeader", StringComparison.OrdinalIgnoreCase)
        || colName.Equals("IsPushed", StringComparison.OrdinalIgnoreCase);
}
