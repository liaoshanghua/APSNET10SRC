namespace EasyManufacture.Application.Security;

/// <summary>登录弱密码检测（长度 &lt; 6，或未同时含字母与数字）。</summary>
public static class PasswordStrengthHelper
{
    public static bool IsWeakPassword(string? plainPwd)
    {
        if (string.IsNullOrEmpty(plainPwd))
            return false;
        if (plainPwd.Length < 6)
            return true;

        var hasLetter = false;
        var hasDigit = false;
        foreach (var c in plainPwd)
        {
            if (char.IsLetter(c))
                hasLetter = true;
            else if (char.IsDigit(c))
                hasDigit = true;
            if (hasLetter && hasDigit)
                return false;
        }

        return true;
    }

    /// <summary>优先表单明文；否则从库中 Pwd 解密/原样；MD5 无法还原返回 null。</summary>
    public static string? ResolvePlainForStrengthCheck(string? formPlain, string? storedPwd)
    {
        if (!string.IsNullOrEmpty(formPlain))
            return formPlain;
        if (string.IsNullOrEmpty(storedPwd))
            return null;

        var plain = AesPasswordHelper.ResolvePlainPassword(storedPwd);
        return string.IsNullOrEmpty(plain) ? null : plain;
    }
}
