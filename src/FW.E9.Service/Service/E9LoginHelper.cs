using FW.E9.Service.Model.Login;
using FW.E9.Service.Model;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using Newtonsoft.Json;
using FW.E9.Service.Model;
using System.IO;
using System.Net;
using System.Collections.Specialized;
using System.Net.Sockets;
using System.Security.Cryptography;

namespace FW.E9.Service.Service
{
    /// <summary>
    /// E9登录类
    /// </summary>
    public class E9LoginHelper
    {
        /// <summary>
        /// spk
        /// </summary>
        public static string spk = string.Empty;

        /// <summary>
        /// 用户ID加密
        /// </summary>
        public static string userid_rsa = string.Empty;

        /// <summary>
        /// token
        /// </summary>
        public static string token = string.Empty;

        /// <summary>
        /// 公钥
        /// </summary>
        private static string cpk = string.Empty;

        /// <summary>
        /// 私钥
        /// </summary>
        private static string scret = string.Empty;

        /// <summary>
        /// 用户ID
        /// </summary>
        private static string userid = string.Empty;

        public E9StatisUntil e9StatisUntil = null;

        /// <summary>
        /// 初始化凭证
        /// </summary>
        public  void InitAuthorization(bool reset = false)
        {
            //e9StatisUntil = new E9StatisUntil();
            
            try
            {
                if (string.IsNullOrEmpty(scret) || string.IsNullOrEmpty(spk))
                {
                     Regist();
                }

                if (string.IsNullOrEmpty(token) || reset)
                {
                     ApplytokenAsync();
                }

                if (string.IsNullOrEmpty(userid) || string.IsNullOrEmpty(userid_rsa))
                {
                     GetUserId();
                }
            }
            catch (Exception ex)
            {
                throw new Exception("初始化OA访问凭证失败：" + ex.Message);
            }
        }

        /// <summary>
        /// 注册
        /// 调用ecology注册接口,根据appid进行注册,将返回服务端公钥和Secret信息
        /// </summary>
        /// <returns></returns>
        private static void Regist()
        {
            try
            {
                //生成RSA公钥
                cpk = RSAConvert.CreatePulbicKey();

                // 请求注册
                NameValueCollection headers= new NameValueCollection();
                headers.Add("appid",  E9StatisUntil.AppId);
                headers.Add("cpk", cpk);

                var response = PostUrl(E9StatisUntil.RegistUrl, "", headers, "application/json");
               var result = JsonConvert.DeserializeObject<RegistResult>(response);

                bool isSuccess = result.msg.ToString().ToUpper() == "OK";

                if (!isSuccess || !result.status)
                {
                    throw new Exception(result.msg);
                }

                scret = result.secrit;
                spk = result.spk;
            }
            catch (Exception ex)
            {
                throw new Exception("注册OA系统失败:" + ex.Message);
            }
        }

        /// <summary>
        /// 获取token
        /// </summary>
        /// <param name="isRetry">密钥</param>
        /// <returns></returns>
        private static void ApplytokenAsync(bool isRetry = false)
        {
            try
            {
                // 加密私钥
                string secret = RSAConvert.RSAEncrypt(RSAConvert.RSAPublicKeyJava2DotNet(spk), scret);

                /*
                // 请求获取token
                var response = await $"{E9StatisUntil.ApplytokenUrl}"
                                    .SetBody(null, "application/json", Encoding.UTF8)
                                    .SetHeaders(new
                                    {
                                        appid = E9StatisUntil.AppId,
                                        secret = secret
                                    })
                                    .PostAsStreamAsync();
                */

                // 请求获取token
                NameValueCollection headers = new NameValueCollection();
                headers.Add("appid", E9StatisUntil.AppId);
                headers.Add("secret", secret);

                var response = PostUrl(E9StatisUntil.ApplytokenUrl, "", headers, "application/json");
                var result = JsonConvert.DeserializeObject<ApplytokenResult>(response);

                // var result = await JsonSerializer.DeserializeAsync<ApplytokenResult>(response);

                if (result.status)
                {
                    token = result.token;
                }
            }
            catch (Exception ex)
            {
                throw new Exception("Oa_Applytoken_Error:" + ex.Message);
            }
        }

        /// <summary>
        /// 获取用户OA系统内的ID
        /// </summary>
        /// <returns></returns>
        private static void GetUserId()
        {
            try
            {
                // 如果固定ID的话就不需要去人力资源系统去查询用户ID了
                if (!string.IsNullOrEmpty(E9StatisUntil.UserId))
                {
                    userid = E9StatisUntil.UserId;
                    userid_rsa = RSAConvert.RSAEncrypt(RSAConvert.RSAPublicKeyJava2DotNet(spk), userid);
                    return;
                }

                UserInfoParams infoParams = new UserInfoParams();
                infoParams.workcode = "";
                // infoParams.workcode = "16810";

                string ts = GetTimeStamp();
                //string code = MD5Encryption.Encrypt(E9StatisUntil.Key + ts).ToUpper();

                string code = GetMd5Hash(E9StatisUntil.Key + ts).ToUpper();

               var head = new
                {
                    key = code,
                    ts = ts,
                };

                // string json = JSON.Serialize(infoParams);
                string json = JsonConvert.SerializeObject(infoParams);

                var body = new Dictionary<string, string>()
                {
                    {
                        "params" , json
                    }
                };

                /*
                var response = await $"{E9StatisUntil.UserInfoUrl}"
                            .SetContentType("application/x-www-form-urlencoded")
                            .SetContentEncoding(Encoding.UTF8)
                            .SetBody(body)
                            .SetHeaders(head)
                            .PostAsStreamAsync();

                var result = await JsonSerializer.DeserializeAsync<UserInfoResult>(response);
                */

                NameValueCollection headers = new NameValueCollection();
                headers.Add("key", code);
                headers.Add("ts", ts);

                var response = PostUrl(E9StatisUntil.UserInfoUrl, json, headers, "application/json");
                var result = JsonConvert.DeserializeObject<UserInfoResult>(response);


                if (result.code != "1")
                {
                    throw new Exception("获取用户OA信息失败。" + result.msg);   
                }

                if (result.data.dataList.Count <= 0)
                {
                    throw new Exception(string.Format("查询用户{0}人力资源系统数据为空！", infoParams.workcode));
                }

                if (result.data.dataList.Count > 1)
                {
                    throw new Exception(string.Format("查询用户{0}人力资源系统数据,返回多个用户信息！", infoParams.workcode));
                }

                userid = result.data.dataList.FirstOrDefault().id;

                userid_rsa = RSAConvert.RSAEncrypt(RSAConvert.RSAPublicKeyJava2DotNet(spk), userid);
            }
            catch (Exception ex)
            {
                throw new Exception("Oa_GetUserId_Error:" + ex.Message);
            }
        }

        /// <summary>
        /// 获取时间戳
        /// </summary>
        /// <param name="bflag">true-秒，false-毫秒</param>
        /// <returns></returns>
        public static string GetTimeStamp(bool bflag = false)
        {
            TimeSpan ts = DateTime.UtcNow - new DateTime(1970, 1, 1, 0, 0, 0, 0);
            string ret = string.Empty;
            if (bflag)
            {
                ret = Convert.ToInt64(ts.TotalSeconds).ToString();
            }
            else
            {
                ret = Convert.ToInt64(ts.TotalMilliseconds).ToString();
            }

            return ret;
        }
        public static string GetMd5Hash(string input)
        {
            using (var md5 = MD5.Create())
            {
                byte[] inputBytes = Encoding.UTF8.GetBytes(input);
                byte[] hashBytes = md5.ComputeHash(inputBytes);

                StringBuilder builder = new StringBuilder();
                for (int i = 0; i < hashBytes.Length; i++)
                {
                    builder.Append(hashBytes[i].ToString("x2"));
                }

                return builder.ToString();
            }
        }
        public static string PostUrl(string posturl, string postData, NameValueCollection headers,string contentType)
        {
            Stream outstream = null;
            Stream instream = null;
            StreamReader sr = null;
            HttpWebResponse response = null;
            HttpWebRequest request = null;
            Encoding encoding = System.Text.Encoding.GetEncoding("UTF-8");
            byte[] data = encoding.GetBytes(postData);
            // 准备请求...  
            try
            {
                // 设置参数  
                request = WebRequest.Create(posturl) as HttpWebRequest;
                //CookieContainer cookieContainer = new CookieContainer();
                //request.CookieContainer = cookieContainer;
                //request.AllowAutoRedirect = true;
                request.Headers.Add(headers);
                request.Method = "POST";
                request.ContentType = contentType;
                //request.ContentType = "application/json";
                request.ContentLength = data.Length;
                outstream = request.GetRequestStream();
                outstream.Write(data, 0, data.Length);
                outstream.Close();
                //发送请求并获取相应回应数据  
                response = request.GetResponse() as HttpWebResponse;
                //直到request.GetResponse()程序才开始向目标网页发送Post请求  
                instream = response.GetResponseStream();
                sr = new StreamReader(instream, encoding);
                //返回结果网页（html）代码  
                string content = sr.ReadToEnd();
                string err = string.Empty;
                return content;
            }
            catch (Exception ex)
            {
                string err = ex.Message;
                return string.Empty;
            }
        }
    }
}
