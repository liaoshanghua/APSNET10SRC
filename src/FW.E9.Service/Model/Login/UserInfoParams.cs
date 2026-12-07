using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class UserInfoParams
    {
        /// <summary>
        /// 创建时间戳；（使用>=）
        /// </summary>
        public string created { get; set; }

        /// <summary>
        /// 修改时间戳；（使用>=）
        /// </summary>
        public string modified { get; set; }

        /// <summary>
        /// 编号 - 使用次字段查询人员信息
        /// </summary>
        public string workcode { get; set; }

        /// <summary>
        /// 分部id
        /// </summary>
        public string subcompanyid1 { get; set; }

        /// <summary>
        /// 部门id
        /// </summary>
        public string departmentid { get; set; }

        /// <summary>
        /// 岗位id
        /// </summary>
        public string jobtitleid { get; set; }

        /// <summary>
        /// 人员id
        /// </summary>
        public string id { get; set; }

        /// <summary>
        /// 登录名
        /// </summary>
        public string loginid { get; set; }

        /// <summary>
        /// 指定获取OA自定义字段的列表（具体看【组织权限中心】-【自定义设置】-【人员卡片字段定义】基本信息），
        /// 示例:base_custom_data:'field1,field2,field3,field4' 获取基本信息中
        /// </summary>
        public string base_custom_data { get; set; }

        /// <summary>
        /// 同base_custom_data解释 （个人信息）
        /// </summary>
        public string person_custom_data { get; set; }

        /// <summary>
        /// 同work_custom_data解释 （工作信息）
        /// </summary>
        public string work_custom_data { get; set; }

        /// <summary>
        /// 页大小，默认20
        /// </summary>
        public int pagesize { get; set; } = 20;

        /// <summary>
        /// 当前页，默认1
        /// </summary>
        public int curpage { get; set; } = 1;

    }
}
