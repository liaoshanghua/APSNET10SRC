
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{

    /// <summary>
    /// 返回数据状态
    /// SUCCESS：成功
    /// PARAM_ERROR 参数错误
    /// NO_PERMISSION 无权限
    /// SYSTEM_INNER_ERROR：程序异常，
    /// USER_EXCEPTION：用户异常
    /// </summary>
    public class ErrorCode
    {
        /// <summary>
        /// 成功
        /// </summary>
        [Description("成功")]
        public const string Success = "SUCCESS";

        /// <summary>
        /// 参数错误
        /// </summary>
        [Description("参数错误")]
        public const string ParamError = "PARAM_ERROR";

        /// <summary>
        /// 无权限
        /// </summary>
        [Description("无权限")]
        public const string NoPermission = "NO_PERMISSION";

        /// <summary>
        /// 程序异常
        /// </summary>
        [Description("程序异常")]
        public const string SystemInnerError = "SYSTEM_INNER_ERROR";

        /// <summary>
        /// 用户异常
        /// </summary>
        [Description("用户异常")]
        public const string UserException = "USER_EXCEPTION";
    }
}
