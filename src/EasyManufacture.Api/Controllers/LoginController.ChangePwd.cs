using EasyManufacture.Application.Security;
using EasyManufacture.Entitys;
using EasyManufacture.Infrastructure.Legacy;
using Microsoft.AspNetCore.Mvc;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace EasyManufacture.Api.Controllers;

public partial class LoginController
{
    /// <summary>修改密码（旧 <c>ChangePwd</c>）。启用 AES 时新密码写入密文。</summary>
    [HttpPost]
    public IActionResult ChangePwd()
    {
        var legacy = V_Dev_Account.GetDev_Account();
        if (legacy == null)
            return new JsonResult(new { msg = "未登录", result = false });

        try
        {
            var jObject = JsonConvert.DeserializeObject<JObject>(_body.BodyJson);
            if (jObject == null)
                return new JsonResult(new { msg = "未接收到数据", result = false });

            var pwd1 = jObject["pwd1"]?.ToString() ?? string.Empty;
            var pwd2 = jObject["pwd2"]?.ToString() ?? string.Empty;
            var pwd3 = jObject["pwd3"]?.ToString() ?? string.Empty;

            // 以库中最新密码为准（Session 可能仍是旧明文）
            var stored = legacy.Pwd;
            try
            {
                var dt = SqlHelper.ExecuteDataTable(
                    $"SELECT TOP 1 Pwd FROM Dev_Account WITH (NOLOCK) WHERE Account = '{StringHelper.ReplaceSQL(legacy.Account)}'");
                if (dt.Rows.Count > 0)
                    stored = dt.Rows[0]["Pwd"]?.ToString() ?? stored;
            }
            catch
            {
                // 读库失败则用 Session
            }

            if (!AesPasswordHelper.Verify(stored, pwd1))
                return new JsonResult(new { msg = "旧密码输入错误", result = false });

            if (string.IsNullOrWhiteSpace(pwd2))
                return new JsonResult(new { msg = "新密码不能为空", result = false });

            if (pwd2 != pwd3)
                return new JsonResult(new { msg = "新密码不一致", result = false });

            var toStore = AesPasswordHelper.IsConfigured
                ? AesPasswordHelper.Encrypt(pwd2)
                : pwd2;

            SqlHelper.ExecuteNonQuery(
                SqlHelper.MSSQLConnectionString,
                System.Data.CommandType.Text,
                $"UPDATE Dev_Account SET Pwd='{StringHelper.ReplaceSQL(toStore)}', ModifyedOn=GETDATE() WHERE Account='{StringHelper.ReplaceSQL(legacy.Account)}'");

            legacy.Pwd = toStore;
            V_Dev_Account.SetDev_Account(HttpContext, legacy);

            return new JsonResult(new { msg = "密码修改成功", result = true });
        }
        catch (Exception ex)
        {
            return new JsonResult(new { msg = "密码保存失败，错误信息：" + ex.Message, result = false });
        }
    }
}
