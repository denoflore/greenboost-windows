/* SPDX-License-Identifier: GPL-2.0-only */
#pragma once
#include <cuda.h>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

namespace greenboost {
// Experimental, read-only file residency. One owner thread and CUDA context.
// Submit consumers on stream(), or call record_use() after submitting work
// on another stream. Acquire may evict previous spans after their consumers.
// A pointer remains stable, but dereferencing a nonresident span is invalid.
// This API does not intercept arbitrary kernels or replace cudaMalloc.
class FileTensor {
public:
    struct Stats {
        uint64_t file_bytes = 0, hits = 0, misses = 0, evictions = 0;
        uint64_t host_hits = 0, uploaded_bytes = 0;
        uint64_t prefetch_reads = 0, prefetch_hits = 0, preferred_evictions = 0;
        size_t resident_limit = 0, staging_bytes = 0, chunk_bytes = 0;
        size_t host_cache_bytes = 0;
        bool compressed = false;
    };
    FileTensor(const wchar_t *path, size_t budget_bytes, size_t chunk_bytes,
               bool hardware_compression = false, size_t host_cache_bytes = 0);
    ~FileTensor();
    FileTensor(const FileTensor&) = delete;
    FileTensor& operator=(const FileTensor&) = delete;
    CUdeviceptr acquire(uint64_t offset, size_t bytes);
    struct Span { uint64_t offset; size_t bytes; };
    // The union of all aligned spans must fit. Validation precedes eviction.
    void acquire_many(const std::vector<Span>& spans);
    // Soft eviction hints, independently replaceable for each caller key.
    // Demand always wins, including when every resident page is preferred.
    void prefer(uint64_t key, const std::vector<Span>& spans);
    // Start at most max_bytes of file reads into idle cache lanes. Never wait
    // for a lane, evict a CUDA mapping, or change the consumer's required set.
    // No-op without a host cache. Completion/errors are collected on demand.
    void prefetch(const std::vector<Span>& spans, size_t max_bytes);
    void record_use(CUstream consumer);
    CUdeviceptr base() const;
    uint64_t size() const;
    CUstream stream() const;
    Stats stats() const;
private:
    struct Impl;
    std::unique_ptr<Impl> impl_;
};
}
