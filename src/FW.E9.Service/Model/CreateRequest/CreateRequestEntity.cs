using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class CreateRequestEntity
    {

        /// <summary>
        /// 明细表数据
        /// </summary>
        public CreateRequestEntityDetailData detailData { get; set; }

        /// <summary>
        /// 主表数据
        /// </summary>
        //[Required]
        public List<CreateRequestEntityMainDataRoot> mainData { get; set; }

        /// <summary>
        /// 其他参数
        /// 比如messageType,isnextflow,requestSecLevel，delReqFlowFaild
        /// </summary>
        public string OtherParams { get; set; }

        /// <summary>
        /// 签字意见
        /// 默认值流程默认意见若未设置则为空
        /// </summary>
        public string Remark { get; set; }

        /// <summary>
        /// 紧急程度
        /// </summary>
        public string RequestLevel { get; set; }

        /// <summary>
        /// 流程标题
        /// </summary>
        //[Required]
        public string requestName { get; set; }

        /// <summary>
        /// 流程Id
        /// </summary>
       // [Required]
        public int workflowId { get; set; }
    }
}
