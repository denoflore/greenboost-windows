// SPDX-License-Identifier: GPL-2.0-only
// Included inside the pinned llama.cpp CUDA backend. File I/O metadata only
// crosses to the CPU; routing membership is produced from CUDA router IDs.
#include "file_tensor.h"
#include <io.h>
#include <windows.h>
#include <memory>
#include <map>
#include <vector>

static unsigned gb_env_count(const char *name,unsigned fallback,unsigned limit) {
    const char *value=std::getenv(name);
    if(!value) return fallback;
    char *end=nullptr;
    unsigned long n=std::strtoul(value,&end,10);
    if(!*value || *value=='-' || *end || n>limit) GGML_ABORT("GreenBoost: invalid %s",name);
    return (unsigned)n;
}

static size_t gb_env_mib(const char *name, size_t fallback) {
    const char *value=std::getenv(name);
    if(!value) return fallback<<20;
    char *end=nullptr;
    unsigned long long n=std::strtoull(value,&end,10);
    if(!*value || *end || *value=='-' || n>SIZE_MAX/(1ULL<<20))
        GGML_ABORT("GreenBoost: invalid MiB value for %s",name);
    return (size_t)n<<20;
}
static bool gb_paging_enabled() {return gb_env_mib("GREENBOOST_EXPERT_VRAM_MB",0)!=0;}
static void gb_driver(CUresult r,const char *op) {
    if(r!=CUDA_SUCCESS) GGML_ABORT("GreenBoost: %s failed, CUDA %d",op,(int)r);
}
struct gb_paged_file {
    struct Binding {
        uint64_t offset=0;
        size_t stride=0;
        int experts=0,layer=-1,projection=-1;
        float *history=nullptr;
        std::vector<greenboost::FileTensor::Span> hot;
    };
    greenboost::FileTensor file;
    unsigned *requests=nullptr,*host=nullptr;
    std::map<uint64_t,Binding> bindings;
    unsigned hot_count=gb_env_count("GREENBOOST_EXPERT_HOT",8,64);
    size_t prefetch_bytes=gb_env_mib("GREENBOOST_EXPERT_PREFETCH_MB",16);
    uint64_t operations=0;
    gb_paged_file(const wchar_t *path):file(path,gb_env_mib("GREENBOOST_EXPERT_VRAM_MB",0),
            2ULL<<20,false,gb_env_mib("GREENBOOST_EXPERT_RAM_MB",0)) {
        CUDA_CHECK(cudaMalloc((void**)&requests,8194*sizeof(unsigned)));
        CUDA_CHECK(cudaMallocHost((void**)&host,8194*sizeof(unsigned)));
        CUdevice device;char pci[32];
        gb_driver(cuCtxGetDevice(&device),"residency device");
        gb_driver(cuDeviceGetPCIBusId(pci,sizeof(pci),device),"residency PCI identity");
        std::fprintf(stderr,"GreenBoost pid=%lu CUDA=%d PCI=%s expert_pool=%zu host_cache=%zu chunk=%zu\n",
            GetCurrentProcessId(),device,pci,file.stats().resident_limit,file.stats().host_cache_bytes,file.stats().chunk_bytes);
    }
    ~gb_paged_file() {
        const auto s=file.stats();
        std::fprintf(stderr,"GreenBoost residency: operations=%llu pool=%zu host_cache=%zu file_read=%llu uploaded=%llu gpu_hits=%llu host_hits=%llu misses=%llu evictions=%llu prefetch_reads=%llu prefetch_hits=%llu preferred_evictions=%llu\n",
            (unsigned long long)operations,s.resident_limit,s.host_cache_bytes,
            (unsigned long long)s.file_bytes,(unsigned long long)s.uploaded_bytes,
            (unsigned long long)s.hits,(unsigned long long)s.host_hits,
            (unsigned long long)s.misses,(unsigned long long)s.evictions,
            (unsigned long long)s.prefetch_reads,(unsigned long long)s.prefetch_hits,(unsigned long long)s.preferred_evictions);
        for(auto &entry:bindings) if(entry.second.history) CUDA_CHECK(cudaFree(entry.second.history));
        CUDA_CHECK(cudaFree(requests));CUDA_CHECK(cudaFreeHost(host));
    }
};
