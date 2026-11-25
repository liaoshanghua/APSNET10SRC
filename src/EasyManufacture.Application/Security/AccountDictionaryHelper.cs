using System.Data;

namespace EasyManufacture.Application.Security;

/// <summary>
/// 用户管理字典（Dev_Account / V_Dev_Account）识别与 PwdReal 列填充。
/// </summary>
public static class AccountDictionaryHelper
{
    /// <summary>与 SaveData 一致：3007 或对象/表名为 Dev_Account、V_Dev_Account。</summary>
    public static bool IsAccountDictionary(int dicId, string? tabelName, string? objectName)
    {
        if (dicId == 3007)
            return true;
        if (string.Equals(tabelName, "Dev_Account", StringComparison.OrdinalIgnoreCase))
            return true;
        if (string.Equals(objectName, "Dev_Account", StringComparison.OrdinalIgnoreCase))
            return true;
        if (string.Equals(objectName, "V_Dev_Account", StringComparison.OrdinalIgnoreCase))
            return true;
        return false;
    }

    /// <summary>APSData 序列化前：追加 PwdReal（AES 解密明文；未加密则原样；MD5 为空）。</summary>
    public static void AppendPwdRealColumn(DataTable dt)
    {
        if (dt == null)
            return;

        if (!dt.Columns.Contains("PwdReal"))
            dt.Columns.Add("PwdReal", typeof(string));

        if (!dt.Columns.Contains("Pwd"))
            return;

        foreach (DataRow row in dt.Rows)
        {
            if (row.RowState == DataRowState.Deleted)
                continue;

            var stored = row["Pwd"] == DBNull.Value ? null : row["Pwd"]?.ToString();
            row["PwdReal"] = AesPasswordHelper.ResolvePlainPassword(stored);
        }
    }
}
