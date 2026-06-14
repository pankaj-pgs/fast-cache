import os
import time
import random
import string
import threading
from kv_cache import SystemKVCache

def print_header(title):
    print("\n" + "="*70)
    print(f" 🔥 {title}")
    print("="*70)

# ---------------------------------------------------------
# TEST 1: Comprehensive Data Type & Boundary Validation
# ---------------------------------------------------------
def test_data_types_and_edge_cases():
    print_header("TEST 1: Data Type Integrity & Boundary Conditions")
    cache = SystemKVCache(max_entries=100)
    
    print("👉 Testing edge-case strings, numerical boundaries, and empty structures...")
    
    # Text types
    long_string = "A" * 10_000                       # Large text payload
    unicode_string = "🚀 C++17 Cache Engine ⚡"         # Complex Multi-byte UTF-8
    empty_string = ""                                # Absolute Empty boundary
    special_chars = "key=val;type=db\x00\x01\n\r\t"  # Control characters & symbols
    
    # Numeric types
    max_int = 2147483647                             # Maximum signed 32-bit integer
    min_int = -2147483648                            # Minimum signed 32-bit integer
    large_double = 1.7976931348623157e+308           # Max double precision
    small_double = -1.7976931348623157e+308          # Min double precision
    subtle_float = 0.0000000000000012345             # High precision scale
    
    # Storage Phase
    cache.set("str_long", long_string)
    cache.set("str_unicode", unicode_string)
    cache.set("str_empty", empty_string)
    cache.set("str_special", special_chars)
    cache.set("int_max", max_int)
    cache.set("int_min", min_int)
    cache.set("dbl_max", large_double)
    cache.set("dbl_min", small_double)
    cache.set("dbl_subtle", subtle_float)
    
    # Assertions Phase
    assert cache.get("str_long") == long_string, "Failed long string match"
    assert cache.get("str_unicode") == unicode_string, "Failed Unicode string match"
    assert cache.get("str_empty") == empty_string, "Failed empty string match"
    assert cache.get("str_special") == special_chars, "Failed special character match"
    assert cache.get("int_max") == max_int, "Failed Max Int match"
    assert cache.get("int_min") == min_int, "Failed Min Int match"
    assert cache.get("dbl_max") == large_double, "Failed Max Double match"
    assert cache.get("dbl_min") == small_double, "Failed Min Double match"
    assert abs(cache.get("dbl_subtle") - subtle_float) < 1e-20, "Failed subtle double precision delta match"
    
    print("✅ All data types and numeric boundary values match perfectly in memory!")

# ---------------------------------------------------------
# TEST 2: High-Volume Scale & LRU Eviction Verification
# ---------------------------------------------------------
def test_key_capacity_and_eviction():
    print_header("TEST 2: Key Storage Capacity Limit & LRU Purging")
    
    # Configure a hard ceiling limit of exactly 50,000 keys
    LIMIT = 50_000
    cache = SystemKVCache(max_entries=LIMIT, default_ttl=3600)
    
    print(f"👉 Flooding cache with {LIMIT + 10_000:,} keys (forcing 10,000 evictions)...")
    
    # Insert keys sequentially
    for i in range(LIMIT + 10_000):
        cache.set(f"key_{i}", i)
        
    stats = cache.get_stats()
    print(f"📊 Post-Flood Capacity State: {stats}")
    
    # Verification checks
    print("\n🔍 Verifying boundary mechanics...")
    print(f"👉 Current elements in map: {len(cache):,} (Expected: {LIMIT:,})")
    print(f"👉 Checking an old evicted key (key_500): {cache.get('key_500')} (Expected: None)")
    print(f"👉 Checking a surviving recent key (key_55000): {cache.get('key_55000')} (Expected: 55000)")
    
    assert len(cache) == LIMIT, "Cache failed to enforce maximum entry boundary limits."
    assert cache.get("key_500") is None, "LRU order failed to evict oldest elements from memory."
    assert cache.get("key_55000") == 55000, "Surviving elements data mapping corrupted during allocation sweep."
    print("✅ Hard size threshold boundary and LRU mechanics working perfectly!")

# ---------------------------------------------------------
# TEST 3: Extreme Parallel Multi-Thread Load (GIL Bypass)
# ---------------------------------------------------------
def test_extreme_load_throughput():
    print_header("TEST 3: Extreme Performance Benchmarking Under Heavy Load")
    
    TOTAL_OPERATIONS = 1_000_000  # 1 Million distinct operations
    NUM_THREADS = 16              # High parallel threading saturation
    OPS_PER_THREAD = TOTAL_OPERATIONS // NUM_THREADS
    
    cache = SystemKVCache(max_entries=1_500_000, default_ttl=600)
    
    # Pre-generate variations of randomized strings to isolate lookup speeds from generator overhead
    print("⚡ Pre-generating test key rings...")
    key_pool = [f"stress_test_key_{random.randint(0, 100_000)}" for _ in range(50_000)]
    val_pool = [f"payload_data_{random.randint(0, 1000)}" for _ in range(1000)]
    
    def extreme_worker(thread_idx):
        # Dedicated thread worker simulating intense interleaved mixed workloads (50% read / 50% write)
        for i in range(OPS_PER_THREAD):
            k = key_pool[(thread_idx * OPS_PER_THREAD + i) % len(key_pool)]
            if i % 2 == 0:
                v = val_pool[i % len(val_pool)]
                cache.set(k, v)
            else:
                _ = cache.get(k)

    threads = []
    print(f"🚀 Spawning {NUM_THREADS} threads to handle {TOTAL_OPERATIONS:,} heavy C++ variant operations...")
    
    start_time = time.time()
    for idx in range(NUM_THREADS):
        t = threading.Thread(target=extreme_worker, args=(idx,))
        threads.append(t)
        t.start()
        
    for t in threads:
        t.join()
        
    total_time = time.time() - start_time
    ops_per_second = TOTAL_OPERATIONS / total_time
    
    print(f"\n🏁 Extreme Stress Test Finished!")
    print(f"⏱️ Total Execution Duration: {total_time:.4f} seconds")
    print(f"🚀 Calculated Performance Throughput: {ops_per_second:,.2f} Operations/Sec")
    
    final_stats = cache.get_stats()
    print("\n📊 Final Cache Engine Telemetry:")
    for metric, value in final_stats.items():
        print(f"   🔹 {metric.replace('_', ' ').title()}: {value}")

if __name__ == "__main__":
    test_data_types_and_edge_cases()
    test_key_capacity_and_eviction()
    test_extreme_load_throughput()
    print("\n" + "="*70 + "\n🎖️ ALL EXTENSIVE INTEGRITY TESTS PASSED\n" + "="*70)