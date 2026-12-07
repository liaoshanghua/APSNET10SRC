using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;
using System.Configuration;
using System.Data;
using FW.E9.Service.Model;
using System.Reflection;

namespace FW.E9.Service
{
    public class E9StatisUntil
    {
        /// <summary>
        /// APP_ID
        /// </summary>
        public static string AppId = ConfigurationManager.AppSettings["AppId"];

        /// <summary>
        /// 注册地址
        /// </summary>
        public static string RegistUrl = ConfigurationManager.AppSettings["RegistUrl"];

        /// <summary>
        /// 获取token地址
        /// </summary>
        public static string ApplytokenUrl = ConfigurationManager.AppSettings["ApplytokenUrl"];

        /// <summary>
        /// 请求工作流地址
        /// </summary>
        public static string WorkflowUrl = ConfigurationManager.AppSettings["WorkflowUrl"];

        /// <summary>
        /// 工作流ID
        /// </summary>
        public static string WorkflowId = ConfigurationManager.AppSettings["WorkflowId"];

        /// <summary>
        /// 表名
        /// </summary>
        public static string TableDBName = ConfigurationManager.AppSettings["TableDBName"];

        /// <summary>
        /// 用户信息查询地址
        /// </summary>
        public static string UserInfoUrl = ConfigurationManager.AppSettings["UserInfoUrl"];

        /// <summary>
        /// UserId
        /// 如果固定ID的话就不需要去人力资源系统去查询用户ID了
        /// </summary>
        public static string UserId = ConfigurationManager.AppSettings["UserId"];

        /// <summary>
        /// 标识
        /// </summary>
        public static string Key = ConfigurationManager.AppSettings["Key"];

        /// <summary>
        /// 组装明细表实体
        /// </summary>
        /// <param name="dtDetail"></param>
        /// <param name="tableDbName"></param>
        /// <returns></returns>
        public CreateRequestEntityDetailDataRoot GetTableRecordsItem(DataTable dtDetail, string tableDbName)
        {
            if (dtDetail != null && dtDetail.Rows.Count > 0)
            {
                var dtlItems = new CreateRequestEntityDetailDataRoot();
                dtlItems.TableDBName = tableDbName;
                dtlItems.WorkflowRequestTableRecords = new List<WorkflowRequestTableRecordsItem>();
                foreach (DataRow dataRow in dtDetail.Rows)
                {
                    WorkflowRequestTableRecordsItem dtlItem = new WorkflowRequestTableRecordsItem
                    {
                        RecordOrder = 0,
                        WorkflowRequestTableFields = new List<WorkflowRequestTableFieldsItem>()
                    };
                    foreach (DataColumn item in dtDetail.Columns)
                    {
                        var field = new WorkflowRequestTableFieldsItem();
                        field.FieldName = item.ColumnName;
                        field.FieldValue = dataRow[item.ColumnName];
                        dtlItem.WorkflowRequestTableFields.Add(field);
                    }
                    dtlItems.WorkflowRequestTableRecords.Add(dtlItem);
                }
                return dtlItems;

            }
            return null;
        }

        /// <summary>
        /// 获取明细表实体
        /// </summary>
        /// <param name="dtDetail"></param>
        /// <returns></returns>
        public CreateRequestEntityDetailDataRoot GetTableRecordsItems(DataTable dtDetail, string tableDbName)
        {
            if (dtDetail != null && dtDetail.Rows.Count > 0)
            {
                var dtList = ToDataList<MaterialSupplierEntity>(dtDetail);
                if (dtList.Count > 0)
                {
                    var dtlItems = new CreateRequestEntityDetailDataRoot();
                    dtlItems.TableDBName = tableDbName;
                    dtlItems.WorkflowRequestTableRecords = new List<WorkflowRequestTableRecordsItem>();
                    for (var i = 0; i < dtList.Count; i++)
                    {
                        var oaDtl = dtList[i];
                        WorkflowRequestTableRecordsItem dtlItem = new WorkflowRequestTableRecordsItem
                        {
                            RecordOrder = 0,
                            WorkflowRequestTableFields = new List<WorkflowRequestTableFieldsItem>()
                        };
                        foreach (var item in oaDtl.GetType().GetProperties())
                        {
                            var field = new WorkflowRequestTableFieldsItem();
                            field.FieldName = item.Name.ToString();
                            field.FieldValue = item.GetValue(oaDtl);
                            dtlItem.WorkflowRequestTableFields.Add(field);
                        }
                        dtlItems.WorkflowRequestTableRecords.Add(dtlItem);
                    }
                    return dtlItems;
                }
            }
            return null;
        }
      
        /// <summary>
        /// datatable 转List
        /// </summary>
        /// <typeparam name="T"></typeparam>
        /// <param name="dt"></param>
        /// <returns></returns>
        /// <exception cref="Exception"></exception>
        public List<T> ToDataList<T>(DataTable dt)
        {
            var list = new List<T>();
            var plist = new List<PropertyInfo>(typeof(T).GetProperties());
            if (dt == null && dt.Rows.Count == 0)
            {
                return null;
            }
            foreach (DataRow item in dt.Rows)
            {
                T s = Activator.CreateInstance<T>();

                for (int i = 0; i < dt.Columns.Count; i++)
                {
                    PropertyInfo info = plist.Find(p => p.Name == dt.Columns[i].ColumnName);
                    if (info != null)
                    {
                        try
                        {
                            if (!Convert.IsDBNull(item[i]))
                            {
                                object v = null;
                                if (info.PropertyType.ToString().Contains("System.Nullable"))
                                {
                                    v = Convert.ChangeType(item[i], Nullable.GetUnderlyingType(info.PropertyType));
                                }
                                else
                                {
                                    v = Convert.ChangeType(item[i], info.PropertyType);
                                }
                                info.SetValue(s, v, null);
                            }
                        }
                        catch (Exception ex)
                        {

                            throw new Exception("字段【" + info.Name + "】转换出错," + ex.Message);
                        }
                    }
                }
                list.Add(s);
            }
            return list;
        }

    }
}
