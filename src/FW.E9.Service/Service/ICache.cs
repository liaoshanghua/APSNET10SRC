using System;
using System.Collections.Generic;
using System.Configuration;
using System.Linq;
using System.Runtime.Caching;
using System.Text;
using System.Threading.Tasks;


namespace FW.E9.Service.Service
{
    public interface ICache
    { 
        string Get(string key);
        void Remove(string key);
        void Add(string key, string value, TimeSpan? expirationTime);
    }
    public class Cache : ICache
    {
        private MemoryCache _memoryCache;
        public Cache()
        {
            this._memoryCache = new MemoryCache("TokenCache");
        }
        public void Add(string key, string value, TimeSpan? expirationTime)
        {
            if (value == null)
            {
                throw new Exception("不可存入空值!");
            }

            var cachePolicy = new CacheItemPolicy();

            if (expirationTime != null)
            {
                cachePolicy.AbsoluteExpiration = DateTimeOffset.Now.Add(expirationTime.Value);

            }

            else if (expirationTime == null)
            {

                cachePolicy.AbsoluteExpiration = DateTimeOffset.Now.Add(TimeSpan.FromMinutes(60));

            }

            this._memoryCache.Set(key, value, cachePolicy);
        }

        public string Get(string key)
        {
            if (string.IsNullOrEmpty(key))
            {
                throw new Exception("Key不可为空！");
            }
            if (this._memoryCache.Get(key) == null)
            {
                return string.Empty;
            }
            else
            {
                return this._memoryCache.Get(key).ToString();
            }
        }

        public void Remove(string key)
        {
            this._memoryCache.Remove(key);
        }  
    }
}
