# SystemKVCache ⚡

`SystemKVCache` is an ultra-fast, in-process, thread-safe Key-Value cache engine compiled as a native C++17 extension for Python. 

By dropping Python's Global Interpreter Lock (GIL) during read and write routines, the engine allows parallel threads to execute concurrent data mutations bound strictly by native machine-memory speeds. It is designed for demanding data science pipelines, real-time machine learning feature stores, and low-latency underwriting or risk modeling environments where network socket overhead (e.g., Redis/Memcached) is a bottleneck.

---

## 🚀 Features

* **Zero Network Latency:** In-process deployment eliminates TCP/IP loops or Unix socket serialization bottlenecks ($0\text{ ms}$ baseline overhead).
* **GIL-Bypassing Concurrency:** Drops the Python GIL during mutations, delegating thread scheduling to a native C++ `std::mutex`.
* **Strict Type Safety:** Utilizes C++17 `std::variant` to preserve raw performance offsets across strings, integers, and floats without type erasure.
* **Deterministic LRU Capacity Limits:** Enforces hard boundary restrictions dynamically using an efficient $O(1)$ internal tracking structure.
* **OS RAM Watchdog:** A background janitor actively monitors overall host memory pressure and triggers emergency trims if resource safety thresholds are breached.
* **Rigid Stream Serialization:** Implements a binary-safe static-offset stream decoder for snapshots that remains immune to injection noise or special delimiter symbols (`=`, `\x00`).

---

## 📦 Installation

Once published to PyPI, you can install the pre-compiled binary wheels across Windows, Linux, or macOS seamlessly:

```bash
pip install system-kv-cache
