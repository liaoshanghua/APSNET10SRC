using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace FW.E9.Service.Model
{
    public class UserInfoResult
    {
        public string code { get; set; }

        public string msg { get; set; }

        public UserInfoDataResult data { get; set; }
    }
}
