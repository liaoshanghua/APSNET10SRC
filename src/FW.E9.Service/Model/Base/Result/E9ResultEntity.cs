using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class E9ResultEntity
    {
        /// <summary>
        /// 返回编码
        /// ErrorCode
        /// </summary>
        public string Code { get; set; }

        /// <summary>
        /// 返回数据
        /// </summary>
        public object Data { get; set; }

        /// <summary>
        /// 错误信息
        /// </summary>
        public E9ErrorEntity ErrMsg { get; set; }
    }
}
