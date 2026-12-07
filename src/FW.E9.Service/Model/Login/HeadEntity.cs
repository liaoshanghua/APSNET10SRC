using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model.Login
{
    public class HeadEntity
    {
        /// <summary>
        /// token信息
        /// </summary>
        //[Required]
        public string token { get; set; }

        /// <summary>
        /// 许可证号码
        /// </summary>
       // [Required]
        public string appid { get; set; }

        /// <summary>
        /// 通过第一步注册许可时返回spk公钥对userid进行加密生成的密文
        /// </summary>
        //[Required]
        public string userid { get; set; }

        /// <summary>
        /// 是否跳过session拦截(用于白名单接口)，1代表是，0代表否（缺省）
        /// </summary>

        public string skipsession { get; set; } = "0";

        /// <summary>
        /// POST请求必须设置Context-Type为”application/x-www-form-urlencoded; charset=utf-8”
        /// </summary>
        public string Content_Type { get; set; }
    }
}
