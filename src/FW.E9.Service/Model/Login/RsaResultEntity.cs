using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model.Login
{
    public class RsaResultEntity
    {
        /// <summary>
        /// 标记
        /// </summary>
        public string rsa_flag { get; set; }

        /// <summary>
        /// 公钥
        /// </summary>
        public string rsa_pub { get; set; }

        /// <summary>
        /// 编码
        /// </summary>
        public string rsa_code { get; set; }
    }
}
