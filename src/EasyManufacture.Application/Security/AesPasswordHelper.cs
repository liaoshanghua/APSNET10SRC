using System.Security.Cryptography;
using System.Text;
using EasyManufacture.Domain.Options;

namespace EasyManufacture.Application.Security;

/// <summary>
/// 账号密码 AES（CBC / PKCS7）。库内存 Base64 密文（无前缀）。
/// 仍兼容历史带 <c>AES:</c> 前缀的值。仅当 AccountSecurity 配置完整时使用。
/// </summary>
public static class AesPasswordHelper
{
    /// <summary>历史前缀；新写入不再使用。</summary>
    public const string Prefix = "AES:";

    private static AccountSecurityOptions _options = new();

    public static void Configure(AccountSecurityOptions? options) =>
        _options = options ?? new AccountSecurityOptions();

    public static AccountSecurityOptions Options => _options;

    public static bool IsConfigured => _options.IsConfigured;

    /// <summary>能否用当前密钥解出明文（含历史 AES: 前缀）。</summary>
    public static bool IsAesCipher(string? value, AccountSecurityOptions? options = null) =>
        TryDecrypt(value, options) != null;

    public static string Encrypt(string plainText, AccountSecurityOptions? options = null)
    {
        var opts = options ?? _options;
        if (!opts.IsConfigured)
            throw new InvalidOperationException("AccountSecurity 未配置完整，无法 AES 加密。");

        plainText ??= "";
        var (key, iv) = ResolveKeyIv(opts);
        using var aes = Aes.Create();
        aes.Mode = CipherMode.CBC;
        aes.Padding = PaddingMode.PKCS7;
        aes.Key = key;
        aes.IV = iv;
        using var encryptor = aes.CreateEncryptor();
        var bytes = Encoding.UTF8.GetBytes(plainText);
        var cipher = encryptor.TransformFinalBlock(bytes, 0, bytes.Length);
        return Convert.ToBase64String(cipher);
    }

    public static string? TryDecrypt(string? cipherText, AccountSecurityOptions? options = null)
    {
        if (string.IsNullOrEmpty(cipherText))
            return null;
        var opts = options ?? _options;
        if (!opts.IsConfigured)
            return null;

        var b64 = cipherText;
        if (b64.StartsWith(Prefix, StringComparison.Ordinal))
            b64 = b64.Substring(Prefix.Length);

        if (b64.Length == 0 || Md5Helper.IsMd5Hash(cipherText))
            return null;

        try
        {
            var cipher = Convert.FromBase64String(b64);
            // AES 块长 16；密文长度须为块的整数倍
            if (cipher.Length == 0 || cipher.Length % 16 != 0)
                return null;

            var (key, iv) = ResolveKeyIv(opts);
            using var aes = Aes.Create();
            aes.Mode = CipherMode.CBC;
            aes.Padding = PaddingMode.PKCS7;
            aes.Key = key;
            aes.IV = iv;
            using var decryptor = aes.CreateDecryptor();
            var plain = decryptor.TransformFinalBlock(cipher, 0, cipher.Length);
            return Encoding.UTF8.GetString(plain);
        }
        catch
        {
            return null;
        }
    }

    /// <summary>校验输入是否匹配库值（明文 / MD5 / AES；或前端回传密文）。</summary>
    public static bool Verify(string? stored, string? input, AccountSecurityOptions? options = null)
    {
        stored ??= "";
        input ??= "";
        if (stored.Length == 0)
            return false;

        if (string.Equals(stored, input, StringComparison.Ordinal))
            return true;

        var plain = TryDecrypt(stored, options);
        if (plain != null)
            return string.Equals(plain, input, StringComparison.Ordinal);

        if (Md5Helper.IsMd5Hash(stored))
            return string.Equals(Md5Helper.Encrypt(input), stored, StringComparison.OrdinalIgnoreCase);

        return string.Equals(stored, input, StringComparison.OrdinalIgnoreCase);
    }

    public static bool ShouldUpgradeToAes(string? stored, string? inputPassword, AccountSecurityOptions? options = null)
    {
        var opts = options ?? _options;
        if (!opts.IsConfigured)
            return false;
        if (string.IsNullOrEmpty(inputPassword) || IsAesCipher(inputPassword, opts))
            return false;
        if (Md5Helper.IsMd5Hash(stored) && !string.Equals(Md5Helper.Encrypt(inputPassword), stored, StringComparison.OrdinalIgnoreCase))
            return false;
        // 历史 AES: 前缀 → 登录/迁移时重写成无前缀 Base64
        if (stored != null && stored.StartsWith(Prefix, StringComparison.Ordinal) && IsAesCipher(stored, opts))
            return true;
        return !IsAesCipher(stored, opts);
    }

    /// <summary>
    /// SaveData 写入前：AccountSecurity 已配置时，把行上明文 Pwd 写成 Base64 密文。
    /// 空串、已是密文、MD5 哈希不动（MD5 留给登录时升级）。
    /// </summary>
    public static void EncryptPwdFieldIfNeeded(Newtonsoft.Json.Linq.JObject? row)
    {
        if (row == null || !IsConfigured)
            return;

        var token = row["Pwd"] ?? row["pwd"];
        if (token == null || token.Type == Newtonsoft.Json.Linq.JTokenType.Null)
            return;

        var pwd = token.ToString();
        if (string.IsNullOrWhiteSpace(pwd) || IsAesCipher(pwd) || Md5Helper.IsMd5Hash(pwd))
            return;

        row["Pwd"] = Encrypt(pwd);
    }

    /// <summary>
    /// 展示用明文：能 AES 解密则返回明文；MD5 无法还原返回空；否则原样（明文）。
    /// </summary>
    public static string ResolvePlainPassword(string? stored, AccountSecurityOptions? options = null)
    {
        if (string.IsNullOrEmpty(stored))
            return "";

        var plain = TryDecrypt(stored, options);
        if (plain != null)
            return plain;

        if (Md5Helper.IsMd5Hash(stored))
            return "";

        return stored;
    }

    private static (byte[] Key, byte[] Iv) ResolveKeyIv(AccountSecurityOptions options)
    {
        var keyText = options.AesKey.Trim();
        var ivText = options.AesIV.Trim();
        var key = Encoding.UTF8.GetBytes(keyText);
        var iv = Encoding.UTF8.GetBytes(ivText);
        if (key.Length != 16)
            throw new InvalidOperationException("AccountSecurity:AesKey 必须是恰好 16 个字符（AES-128）。");
        if (iv.Length != 16)
            throw new InvalidOperationException("AccountSecurity:AesIV 必须是恰好 16 个字符。");
        return (key, iv);
    }
}
