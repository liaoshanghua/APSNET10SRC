using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class WorkflowRequestTableRecordsItem
    {
        /// <summary>
        ///
        /// </summary>
        public int RecordOrder { get; set; }

        /// <summary>
        ///
        /// </summary>
        public List<WorkflowRequestTableFieldsItem> WorkflowRequestTableFields { get; set; }
    }
}
