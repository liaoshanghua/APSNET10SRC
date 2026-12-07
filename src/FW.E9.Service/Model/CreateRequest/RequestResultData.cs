using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class RequestResultData
    {
        /// <summary>
        /// 返回数据状态
        /// SUCCESS：成功
        /// PARAM_ERROR：参数错误
        /// NO_PERMISSION：无权限
        /// SYSTEM_INNER_ERROR：程序异常
        /// USER_EXCEPTION：用户异常
        /// </summary>
        public string code { get; set; }

        /// <summary>
        /// 接口状态为SUCCESS,则data中包含生成的requestid
        /// </summary>
        public RequestResultDataData data { get; set; }

        /// <summary>
        /// 接口异常信息：例如状态为PARAM_ERROR 则返回错误参数信息
        /// </summary>
        public object errMsg { get; set; }

        public string msgShowType { get; set; }

        public bool status { get; set; }
    }
    public class RequestResultDataData
    {
        /// <summary>
        /// 请求ID
        /// </summary>
        public int requestid { get; set; }
    }

}
