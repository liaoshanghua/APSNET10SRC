using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model.Login
{
    public class RegistResult
    {

        /// <summary>
        /// 消息
        /// </summary>
        public string msg { get; set; }

        /// <summary>
        /// 状态码
        /// </summary>
        public decimal code { get; set; }

        /// <summary>
        /// 消息展示类型
        /// </summary>
        public string msgShowType { get; set; }

        /// <summary>
        /// 密钥
        /// </summary>
        public string secrit { get; set; }

        /// <summary>
        /// secret
        /// </summary>
        public string secret { get; set; }

        /// <summary>
        /// 状态
        /// </summary>
        public bool status { get; set; }

        /// <summary>
        /// spk
        /// </summary>
        public string spk { get; set; }

    }
}
