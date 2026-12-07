using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class CreateRequestEntityDetailData
    {
        public List<CreateRequestEntityDetailDataRoot> Root { get; set; }
    }
    public class CreateRequestEntityDetailDataRoot
    {
        /// <summary>
        /// TableDBName
        /// </summary>
        public string TableDBName { get; set; }

        /// <summary>
        /// WorkflowRequestTableRecords
        /// </summary>
        public List<WorkflowRequestTableRecordsItem> WorkflowRequestTableRecords { get; set; }
    }
}
