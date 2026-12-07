using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class UserInfoDataResult
    {
        public decimal totalSize { get; set; }

        public List<UserInfoData> dataList { get; set; }

        public decimal pagesize { get; set; }

        public decimal page { get; set; }
    }
}
