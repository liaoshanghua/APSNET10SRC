using FW.E9.Service.Model.Login;
using FW.E9.Service.Model;
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using System.Xml.Linq;
using Newtonsoft.Json;
using System.Collections.Specialized;
using System.Data;
using System.Net.Http;

namespace FW.E9.Service.Service
{
    /// <summary>
    /// E9OA
    /// </summary>
    //[ApiDescriptionSettings("IWMS.E9", Name = "OA", Tag = "E9OA")]
    // [Authorize]
    public class WorkFlowService //: IDynamicApiController, ITransient
    {
        private readonly ICache _cache;

        public WorkFlowService()
        {
            this._cache = new Cache();
        }
        public WorkFlowService(ICache cache)
        {
            //_cache = cache;
        }

        /// <summary>
        /// 创建OA处理宽收
        /// 顺德恒美-来料待判审批流程
        /// </summary>
        public int CreateOARequest(CreateOaEntity oaEntity, DataTable dtDetails, string requestName,string workflowId,string tableDbName)
        {
            try
            {
                #region 参数检查

                if (oaEntity == null)
                {
                    // throw Oops.Oh("请求OA错误，参数异常，参数不可为空！");
                    throw new Exception("请求OA错误，参数异常，参数不可为空！");
                }
                #endregion

              
                string key = "APS-FW-U9token";
                string token = _cache.Get(key);
                if (string.IsNullOrEmpty(token))
                {
                    new E9LoginHelper().InitAuthorization(true);
                    TimeSpan timeSpan = TimeSpan.FromMinutes(20);
                    _cache.Add(key, E9LoginHelper.token, timeSpan);
                    token = _cache.Get(key);
                }

                // 组合头部数据
                // head
                HeadEntity head = new HeadEntity()
                {
                    token = token,
                    appid = E9StatisUntil.AppId,
                    userid = E9LoginHelper.userid_rsa,
                    skipsession = "",
                };

                NameValueCollection headers = new NameValueCollection();
                headers.Add("token", token);
                headers.Add("appid", E9StatisUntil.AppId);
                headers.Add("userid", E9LoginHelper.userid_rsa);
                headers.Add("skipsession", "");


                // 组合body数据(Body目前不接受JSON格式数据)
                //主表
                var mainDataitems = new List<CreateRequestEntityMainDataRoot>();
                foreach (var item in oaEntity.GetType().GetProperties())
                {
                    var field = new CreateRequestEntityMainDataRoot();
                    field.fieldName = item.Name.ToString();
                    field.fieldValue = item.GetValue(oaEntity);
                    mainDataitems.Add(field);
                }

                // 明细表
                var detailDatas = new E9StatisUntil().GetTableRecordsItem(dtDetails, tableDbName);

                StringBuilder strBody =new StringBuilder ();
                strBody.Append("requestName=");
                strBody.Append(requestName);
                strBody.Append("&");
                strBody.Append("workflowId=");
                strBody.Append(workflowId);
                strBody.Append("&");
                strBody.Append("mainData=");
                strBody.Append(JsonConvert.SerializeObject(mainDataitems));
                strBody.Append("&");
                strBody.Append("detailData=");
                strBody.Append(JsonConvert.SerializeObject(new List<CreateRequestEntityDetailDataRoot> { detailDatas }));

                var response = E9LoginHelper.PostUrl(E9StatisUntil.WorkflowUrl, strBody.ToString(), headers, "application/x-www-form-urlencoded");

                if (response.Length == 0)
                {
                    throw new Exception("OA接口请求异常");
                }

                var objectData = JsonConvert.DeserializeObject<RequestResultData>(response);
                if (objectData.code != ErrorCode.Success)
                {
                    throw new Exception(objectData.errMsg.ToString()+ objectData.code.ToString());
                }

                // 将OA返回的请求流ID存储在检验报告结果中
                return objectData.data.requestid;
            }
            catch (Exception ex)
            {
                throw new Exception("CreateOA_Error:" + ex.Message);
            }
        }
    }
}
