using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class CreateRequestEntityMainData
    {
        public List<CreateRequestEntityMainDataRoot> root { get; set; }
    }
    public class CreateRequestEntityMainDataRoot
    {
        /// <summary>
        /// 名
        /// </summary>
        public string fieldName { get; set; }

        /// <summary>
        /// 值
        /// </summary>
        public object fieldValue { get; set; }
    }
}
