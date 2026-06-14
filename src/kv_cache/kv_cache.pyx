# distutils: language = c++
# cython: language_level=3

from libcpp.unordered_map cimport unordered_map
from libcpp.list cimport list as cpplist
from libcpp.string cimport string
from libc.time cimport time, time_t
from cython.operator cimport dereference as deref, preincrement as inc
import psutil
import threading
import time as py_time
import os
import struct

# Declare the raw variant template base type
cdef extern from "<variant>" namespace "std" nogil:
    cdef cppclass variant[T1, T2, T3, T4]:
        pass

# Create our clean compile-time type alias
ctypedef variant[string, int, float, double] CacheDataType

# Pure inline C++ boilerplate to safely manage conversions and type checking 
cdef extern from * nogil:
    """
    #include <variant>
    #include <string>
    
    typedef std::variant<std::string, int, float, double> MSVCCacheVariant;

    // Assignment Helpers
    inline void assign_variant_str(MSVCCacheVariant& v, const std::string& val) { v = val; }
    inline void assign_variant_int(MSVCCacheVariant& v, int val) { v = val; }
    inline void assign_variant_dbl(MSVCCacheVariant& v, double val) { v = val; }

    // Type Matching Checks
    inline bool holds_str(const MSVCCacheVariant& v) { return std::holds_alternative<std::string>(v); }
    inline bool holds_int(const MSVCCacheVariant& v) { return std::holds_alternative<int>(v); }
    inline bool holds_dbl(const MSVCCacheVariant& v) { return std::holds_alternative<double>(v); }
    inline bool holds_flt(const MSVCCacheVariant& v) { return std::holds_alternative<float>(v); }

    // Value Extraction Helpers
    inline const std::string& extract_str(const MSVCCacheVariant& v) { return std::get<std::string>(v); }
    inline int extract_int(const MSVCCacheVariant& v) { return std::get<int>(v); }
    inline double extract_dbl(const MSVCCacheVariant& v) { return std::get<double>(v); }
    inline float extract_flt(const MSVCCacheVariant& v) { return std::get<float>(v); }
    """
    void assign_variant_str(CacheDataType& v, const string& val)
    void assign_variant_int(CacheDataType& v, int val)
    void assign_variant_dbl(CacheDataType& v, double val)

    bint holds_str(const CacheDataType& v)
    bint holds_int(const CacheDataType& v)
    bint holds_dbl(const CacheDataType& v)
    bint holds_flt(const CacheDataType& v)

    const string& extract_str(const CacheDataType& v)
    int extract_int(const CacheDataType& v)
    double extract_dbl(const CacheDataType& v)
    float extract_flt(const CacheDataType& v)

cdef extern from "<mutex>" namespace "std" nogil:
    cdef cppclass mutex:
        void lock()
        void unlock()

# Core value entry tracking structure
cdef struct CacheValue:
    CacheDataType data
    time_t expires_at
    cpplist[string].iterator list_node

cdef class SystemKVCache:
    cdef unordered_map[string, CacheValue] _cache
    cdef cpplist[string] _lru_order    
    cdef mutex _mutex
    cdef int default_ttl
    cdef size_t max_entries
    cdef float max_memory_percent
    cdef bint is_running
    
    # Advanced Telemetry Counter Blocks
    cdef unsigned long long hit_count
    cdef unsigned long long miss_count
    cdef unsigned long long lru_eviction_count
    cdef unsigned long long ram_trim_count
    cdef unsigned long long ttl_janitor_count
    cdef unsigned long long manual_delete_count

    cdef object monitor_thread

    def __init__(self, float max_memory_percent=70.0, int default_ttl=300, size_t max_entries=500000):
        self.max_memory_percent = max_memory_percent
        self.default_ttl = default_ttl
        self.max_entries = max_entries
        self.is_running = True
        
        # Reset telemetry counters
        self.hit_count = 0
        self.miss_count = 0
        self.lru_eviction_count = 0
        self.ram_trim_count = 0
        self.ttl_janitor_count = 0
        self.manual_delete_count = 0

        # Waking up every 5 seconds reduces active kernel scheduling overhead
        self.monitor_thread = threading.Thread(target=self._background_janitor, daemon=True)
        self.monitor_thread.start()

    def set(self, str key, object value, int ttl=-1):
        """Accepts str, int, float, or double values natively."""
        cdef string c_key = key.encode('utf-8')
        cdef time_t expiry = time(NULL) + (self.default_ttl if ttl == -1 else ttl)
        
        cdef unordered_map[string, CacheValue].iterator map_it
        cdef string oldest_key
        cdef CacheValue val
        cdef CacheDataType c_val
        cdef string tmp_str

        # Safely convert and assign using our custom C++ inline bridges
        if isinstance(value, str):
            tmp_str = value.encode('utf-8')
            assign_variant_str(c_val, tmp_str)
        elif isinstance(value, int):
            assign_variant_int(c_val, <int>value)
        elif isinstance(value, float):
            assign_variant_dbl(c_val, <double>value)
        else:
            raise TypeError("Cache only supports str, int, and float/double types.")

        with nogil:
            self._mutex.lock()
            
            # Remove the existing node if keys clash
            map_it = self._cache.find(c_key)
            if map_it != self._cache.end():
                self._lru_order.erase(deref(map_it).second.list_node)
                self._cache.erase(map_it)

            # Enforce dynamic boundary limits
            if self._cache.size() >= self.max_entries:
                oldest_key = self._lru_order.back()
                self._lru_order.pop_back()
                self._cache.erase(oldest_key)
                self.lru_eviction_count += 1

            self._lru_order.push_front(c_key)
            
            val.data = c_val
            val.expires_at = expiry
            val.list_node = self._lru_order.begin()
            
            self._cache[c_key] = val
            self._mutex.unlock()

    def get(self, str key):
        cdef string c_key = key.encode('utf-8')
        cdef bint found = False
        cdef time_t current_time = time(NULL)
        cdef unordered_map[string, CacheValue].iterator map_it
        cdef CacheValue item

        with nogil:
            self._mutex.lock()
            map_it = self._cache.find(c_key)
            
            if map_it != self._cache.end():
                if deref(map_it).second.expires_at > current_time:
                    item = deref(map_it).second
                    found = True
                    self.hit_count += 1
                    
                    # Advance access placement inside the double-linked LRU list
                    self._lru_order.erase(deref(map_it).second.list_node)
                    self._lru_order.push_front(c_key)
                    deref(map_it).second.list_node = self._lru_order.begin()
                else:
                    # Clear out stale values encountered lazily
                    self._lru_order.erase(deref(map_it).second.list_node)
                    self._cache.erase(map_it)
                    self.miss_count += 1
                    self.ttl_janitor_count += 1
            else:
                self.miss_count += 1
                
            self._mutex.unlock()

        if found:
            if holds_str(item.data):
                return extract_str(item.data).decode('utf-8')
            elif holds_int(item.data):
                return extract_int(item.data)
            elif holds_dbl(item.data):
                return extract_dbl(item.data)
            elif holds_flt(item.data):
                return extract_flt(item.data)
        return None

    def delete(self, str key):
        """Explicitly deletes a key from the cache. Returns True if deleted, False if not found."""
        cdef string c_key = key.encode('utf-8')
        cdef bint deleted = False
        cdef unordered_map[string, CacheValue].iterator map_it

        with nogil:
            self._mutex.lock()
            map_it = self._cache.find(c_key)
            if map_it != self._cache.end():
                self._lru_order.erase(deref(map_it).second.list_node)
                self._cache.erase(map_it)
                deleted = True
                self.manual_delete_count += 1
            self._mutex.unlock()
        return deleted

    def clear(self):
        """Wipes all cache memory maps and LRU queues immediately."""
        with nogil:
            self._mutex.lock()
            self._cache.clear()
            self._lru_order.clear()
            self._mutex.unlock()

    def dump(self, str filepath):
        """Serializes cache records into an absolute binary-safe file structure."""
        cdef unordered_map[string, CacheValue].iterator it
        cdef string k_bytes
        cdef string v_bytes
        cdef int type_id = 0
        cdef long long exp_time = 0
        cdef int int_val = 0
        cdef double dbl_val = 0.0

        with open(filepath, "wb") as f:
            self._mutex.lock()
            it = self._cache.begin()
            while it != self._cache.end():
                k_bytes = deref(it).first
                v_item = deref(it).second
                exp_time = <long long>v_item.expires_at

                if holds_str(v_item.data):
                    type_id = 1
                    v_bytes = extract_str(v_item.data)
                    # Fixed structural layout: TypeID(i), ExpTime(q), KeyLen(i), Key(s), ValLen(i), Val(s)
                    f.write(struct.pack(f"=iqi{len(k_bytes)}si{len(v_bytes)}s", 
                                        type_id, exp_time, len(k_bytes), k_bytes, len(v_bytes), v_bytes))
                elif holds_int(v_item.data):
                    type_id = 2
                    int_val = extract_int(v_item.data)
                    # Fixed structural layout: TypeID(i), ExpTime(q), KeyLen(i), Key(s), IntVal(i)
                    f.write(struct.pack(f"=iqi{len(k_bytes)}si", 
                                        type_id, exp_time, len(k_bytes), k_bytes, int_val))
                elif holds_dbl(v_item.data) or holds_flt(v_item.data):
                    type_id = 3
                    dbl_val = extract_dbl(v_item.data)
                    # Fixed structural layout: TypeID(i), ExpTime(q), KeyLen(i), Key(s), DblVal(d)
                    f.write(struct.pack(f"=iqi{len(k_bytes)}sd", 
                                        type_id, exp_time, len(k_bytes), k_bytes, dbl_val))
                inc(it)
            self._mutex.unlock()

    def load(self, str filepath):
        """Restores cache items using zero-allocation index streaming slicing."""
        if not os.path.exists(filepath):
            return
            
        cdef time_t current_time = time(NULL)
        cdef int ttl = 0
        cdef int offset = 0
        cdef int file_len = 0
        cdef int type_id, key_len, val_len, int_val
        cdef long long exp_time
        cdef double dbl_val

        with open(filepath, "rb") as f:
            file_bytes = f.read()
            
        file_len = len(file_bytes)
        
        # Completely fixed, static 16-byte header check logic
        while offset < file_len:
            type_id, exp_time, key_len = struct.unpack_from("=iqi", file_bytes, offset)
            offset += 16
            
            # Native direct index slice extraction
            key_bytes = file_bytes[offset : offset + key_len]
            offset += key_len
            
            key_str = key_bytes.decode('utf-8')
            ttl = int(exp_time - current_time)
            
            if type_id == 1:  # String value type handling
                val_len = struct.unpack_from("=i", file_bytes, offset)[0]
                offset += 4
                val_bytes = file_bytes[offset : offset + val_len]
                offset += val_len
                if ttl > 0:
                    self.set(key_str, val_bytes.decode('utf-8'), ttl)
                    
            elif type_id == 2:  # Integer value type handling
                int_val = struct.unpack_from("=i", file_bytes, offset)[0]
                offset += 4
                if ttl > 0:
                    self.set(key_str, int_val, ttl)
                    
            elif type_id == 3:  # Double/Float value type handling
                dbl_val = struct.unpack_from("=d", file_bytes, offset)[0]
                offset += 8
                if ttl > 0:
                    self.set(key_str, dbl_val, ttl)

    def get_stats(self):
        """Returns deep telemetry counters reporting runtime engine usage operations."""
        cdef double ratio = 0.0
        total = self.hit_count + self.miss_count
        if total > 0:
            ratio = (float(self.hit_count) / float(total)) * 100.0
        return {
            "hits": self.hit_count,
            "misses": self.miss_count,
            "hit_ratio_percentage": round(ratio, 2),
            "current_size": self._cache.size(),
            "max_capacity_limit": self.max_entries,
            "evictions_lru_capacity": self.lru_eviction_count,
            "evictions_system_ram": self.ram_trim_count,
            "evictions_active_ttl": self.ttl_janitor_count,
            "explicit_deletions": self.manual_delete_count
        }

    def _background_janitor(self):
        cdef float current_system_ram_pct
        cdef time_t current_time
        cdef unordered_map[string, CacheValue].iterator it
        cdef string oldest_key

        while self.is_running:
            py_time.sleep(5.0)  # Changed to 5.0 seconds to mitigate kernel consumption cycles
            current_system_ram_pct = psutil.virtual_memory().percent
            current_time = time(NULL)

            with nogil:
                self._mutex.lock()
                
                # Active background sweeping for expired items
                it = self._cache.begin()
                while it != self._cache.end():
                    if deref(it).second.expires_at <= current_time:
                        self._lru_order.erase(deref(it).second.list_node)
                        it = self._cache.erase(it)
                        self.ttl_janitor_count += 1
                    else:
                        inc(it)

                # Emergency system-wide RAM monitor adjustments
                while current_system_ram_pct >= self.max_memory_percent and not self._cache.empty():
                    oldest_key = self._lru_order.back()
                    self._lru_order.pop_back()
                    self._cache.erase(oldest_key)
                    self.ram_trim_count += 1
                    
                self._mutex.unlock()

    def __len__(self):
        return self._cache.size()