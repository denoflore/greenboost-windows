/* SPDX-License-Identifier: GPL-2.0-only
 * Inspect a real allocation through the injected legacy path. Exit 77 means
 * native/managed allocation won, so the registration path was NOT exercised.
 * This program never forces a fake allocator failure to reach that path.
 */
#include "../shim/greenboost_cuda_shim_win.h"
enum { POINTER_MEMORY_TYPE = 2, POINTER_HOST = 4, POINTER_MANAGED = 8, MEMORY_HOST = 1 };
#define FN(name, args) typedef CUresult (CUDAAPI *name##_fn) args; name##_fn name
#define LOAD(name) name = (name##_fn)GetProcAddress(driver, #name); if (!name) return 2
#define CHECK(call) do { CUresult r = (call); if (r) { fprintf(stderr, "%s: CUDA %d\n", #call, r); goto cleanup; } } while (0)
int main(int argc, char **argv)
{
    HMODULE driver = LoadLibraryA("nvcuda.dll");
    FN(cuInit, (unsigned)); FN(cuDeviceGetCount, (int *));
    FN(cuDeviceGet, (CUdevice *, int)); FN(cuDeviceGetAttribute, (int *, int, CUdevice));
    FN(cuDevicePrimaryCtxRetain, (void **, CUdevice)); FN(cuDevicePrimaryCtxRelease, (CUdevice));
    FN(cuCtxSetCurrent, (void *)); FN(cuMemAlloc_v2, (CUdeviceptr *, size_t));
    FN(cuMemFree_v2, (CUdeviceptr)); FN(cuPointerGetAttribute, (void *, int, CUdeviceptr));
    CUdevice selected = 0, device;
    CUdeviceptr pointer = 0;
    void *context = NULL, *host = NULL;
    int count = 0, i, supported = 0, gate = 1, type = 0, managed = 0, code = 1;
    size_t mib;
    char *end;
    const char *legacy = getenv("GREENBOOST_LEGACY_DRIVER");
    if (argc != 2) { fputs("Usage: test_hostreg.exe allocation-MiB (CUDA0)\n", stderr); return 2; }
    mib = (size_t)strtoull(argv[1], &end, 10);
    if (!argv[1][0] || *end || mib < 256 || mib > (SIZE_MAX >> 20)) return 2;
    if (!legacy || strcmp(legacy, "1") || !GetModuleHandleA("greenboost_cuda.dll")) {
        fputs("NOT EXERCISED: launch with GreenBoost and GREENBOOST_LEGACY_DRIVER=1\n", stderr);
        return 77;
    }
    if (!driver) return 2;
    LOAD(cuInit); LOAD(cuDeviceGetCount); LOAD(cuDeviceGet); LOAD(cuDeviceGetAttribute);
    LOAD(cuDevicePrimaryCtxRetain); LOAD(cuDevicePrimaryCtxRelease); LOAD(cuCtxSetCurrent);
    LOAD(cuMemAlloc_v2); LOAD(cuMemFree_v2); LOAD(cuPointerGetAttribute);
    CHECK(cuInit(0)); CHECK(cuDeviceGet(&selected, 0));
    CHECK(cuDeviceGetCount(&count));
    if (!count) goto cleanup;
    for (i = 0; i < count; ++i) {
        CHECK(cuDeviceGet(&device, i));
        CHECK(cuDeviceGetAttribute(&supported, CU_DEVICE_ATTRIBUTE_CAN_USE_HOST_POINTER_FOR_REGISTERED_MEM, device));
        gate = gate && supported;
    }
    CHECK(cuDevicePrimaryCtxRetain(&context, selected)); CHECK(cuCtxSetCurrent(context));
    CHECK(cuMemAlloc_v2(&pointer, mib << 20));
    CHECK(cuPointerGetAttribute(&type, POINTER_MEMORY_TYPE, pointer));
    CHECK(cuPointerGetAttribute(&managed, POINTER_MANAGED, pointer));
    if (type != MEMORY_HOST || managed) {
        printf("NOT EXERCISED: pid=%lu memory_type=%d managed=%d\n", GetCurrentProcessId(), type, managed);
        code = 77;
        goto cleanup;
    }
    CHECK(cuPointerGetAttribute(&host, POINTER_HOST, pointer));
    printf("pid=%lu allocation_mb=%zu all_visible_gate=%d host=%p device=%p equal=%d\n",
           GetCurrentProcessId(), mib, gate, host, (void *)(uintptr_t)pointer,
           (CUdeviceptr)(uintptr_t)host == pointer);
    code = (!gate || (CUdeviceptr)(uintptr_t)host == pointer) ? 0 : 1;
cleanup:
    if (pointer && cuMemFree_v2(pointer) != CUDA_SUCCESS) code = 1;
    if (context) {
        if (cuCtxSetCurrent(NULL) != CUDA_SUCCESS) code = 1;
        if (cuDevicePrimaryCtxRelease(selected) != CUDA_SUCCESS) code = 1;
    }
    return code;
}
