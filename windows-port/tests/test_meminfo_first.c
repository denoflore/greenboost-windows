/* SPDX-License-Identifier: GPL-2.0-only
 * First CUDA call is cudaMemGetInfo. Run in a fresh process, optionally
 * injected/preloaded. The optional expected total catches double inflation.
 * Also builds on Linux: cc test_meminfo_first.c -ldl -o test_meminfo_first
 */
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#define CALL __stdcall
#define PID() ((unsigned long)GetCurrentProcessId())
#else
#include <dlfcn.h>
#include <unistd.h>
#define CALL
#define PID() ((unsigned long)getpid())
#endif
typedef int (CALL *meminfo_fn)(size_t *, size_t *);

int main(int argc, char **argv)
{
    meminfo_fn meminfo;
    size_t available = 0, total = 0;
    int result;
    if (argc < 2 || argc > 3) {
        fputs("Usage: test_meminfo_first runtime-library [expected-total-MiB]\n", stderr);
        return 2;
    }
#ifdef _WIN32
    HMODULE runtime = LoadLibraryA(argv[1]);
    if (!runtime) { fprintf(stderr, "runtime load: Windows %lu\n", GetLastError()); return 2; }
    meminfo = (meminfo_fn)GetProcAddress(runtime, "cudaMemGetInfo");
#else
    void *runtime = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
    if (!runtime) { fprintf(stderr, "runtime load: %s\n", dlerror()); return 2; }
    /* RTLD_DEFAULT permits the LD_PRELOAD runtime wrapper to participate. */
    meminfo = (meminfo_fn)dlsym(RTLD_DEFAULT, "cudaMemGetInfo");
#endif
    if (!meminfo) { fputs("cudaMemGetInfo is unavailable\n", stderr); return 2; }
    result = meminfo(&available, &total);
    printf("pid=%lu first_call=cudaMemGetInfo result=%d free_bytes=%zu total_bytes=%zu total_mb=%zu\n",
           PID(), result, available, total, total >> 20);
    if (result || !total || available > total) return 1;
    if (argc == 3) {
        char *end;
        unsigned long long expected = strtoull(argv[2], &end, 10);
        if (!argv[2][0] || *end || !expected) return 2;
        if ((total >> 20) != expected) {
            fprintf(stderr, "expected_total_mb=%llu observed_total_mb=%zu\n", expected, total >> 20);
            return 1;
        }
    }
    puts("PASS: runtime memory query succeeded as the first CUDA call");
    return 0;
}
