# GreenBoost - routed weight residency

Chris authorised this implementation on November 1, 2026. It is separate from
the parked capacity-policy and Linux-upstream decisions. Existing receipts,
EXPERIMENTAL_RESULTS.json and COMPATIBILITY.md remain unchanged.

## Intended operation

An opt-in llama.cpp CUDA backend reads ordinary GGUF expert weights on demand.
Dense weights and all tensor computation remain on CUDA. The router's actual
selected experts determine residency. A bounded physical VRAM pool and an
explicitly bounded pinned RAM cache replace allocating every expert in VRAM.
Missing data, unsupported operations and insufficient working-set capacity
must produce errors. They must never produce zero weights or CPU computation.

## Implementation and acceptance

- [x] Extend FileTensor with batched spans, consumer-stream fences, bounded
  pinned host caching, and overlapped Windows reads. Preserve acquire().
- [x] Connect GGUF file offsets to CUDA expert tensor storage and resolve
  actual CUDA router selections before the existing matrix kernels run.
- [x] Provide a reproducible opt-in build and launcher. Preserve the stock
  backend and original model files.
- [x] Run original storage integrity tests and focused CUDA residency checks.
- [x] Compare real MoE inference against its resident CUDA baseline, including
  generated output, memory samples and owning-process CUDA kernel activity.
  Windows cache was not flushed; cold storage throughput remains unmeasured.
- [x] Document measured results and remaining limits. Do not claim a speedup
  or larger-model capability without the corresponding new receipt.

Transferable methods: exact demand paging, retaining useful pages, bounded RAM
reuse, batched reads, pinned transfer staging and explicit ordering of consumers.
The Windows implementation uses CUDA events and Win32 I/O. GPU spin-wait
doorbells are unsuitable as a default for this WDDM target. A learned expert
predictor requires model-specific training and independent accuracy evidence;
it cannot replace actual routing or serve as a correctness dependency.

Tests retain the original fixture and binaries. New receipts identify the exact
build, model, commands, CUDA device, process, measured activity and cache policy.

## November 1 bounded result

The source build and shipped launcher ran Granite 3.1 1B A400M Q4_K_M on the
RTX 3060. Resident and paged output matched for both tested prompts. A 32 MiB
expert VRAM pool and 768 MiB pinned cache were used. Paging was slower than
resident execution for this model, which fits in VRAM. The profiler observed
the routing kernel and upstream CUDA matrix kernels in PID 67396 on PCI09:00.0.
Uploads and mapping changes dominate this small-model paged run.

Original storage integrity, compressed allocation and the wrong-seed rejection
were retained. The new scattered-span/external-stream test passed on the 3060
and 5090. No larger-model throughput, RTX2000 execution or production-session
claim follows from these results.

The Logicka regression comparison remains inconclusive. Its storage-role
divergence prediction was superseded because final integrity values should
remain unchanged. Imported summaries lack executed-source lineage; the expected
nonzero negative control also cannot satisfy its completed-run contract.
No independent review was performed. These are recorded limits, not a causal
closure claim.

Evidence: [new receipts](../../windows-port/STREAMING_RESULTS_20261101.json).
Usage: [opt-in backend](../../windows-port/integrations/llama/README.md).
The capacity-policy and Linux-upstream decisions remain parked.

## November 2 source revision and build receipt

Chris requested applicable offloading improvements and a clearer README, with
no tests or benchmarks. This revision adds:

- CUDA frequency history and top-expert selection per expert matrix. The file
  layer consumes those selections as soft eviction preferences. Required pages
  always win, including when the pool contains only preferred pages.
- Bounded asynchronous Windows reads into idle pinned cache lanes after a CUDA
  consumer is submitted. Later projections use actual routed IDs; next-layer
  reads use the preceding CUDA history. Predictions never replace actual routing.
- Greedy CUDA speculation using pinned llama.cpp's draft-simple and draft-mtp
  engines, exposed through run_moe.ps1. The target verifies the proposed batch.
  CUDA sampler failure and CPU graph computation fail explicitly in this profile.
- Configuration for HotExperts, PrefetchMiB, DraftModel, Speculation and
  DraftTokens, with complete memory-sizing and offloading instructions.

The ordinary allocation shim, capacity policy, original receipts and
COMPATIBILITY.md are unchanged. There is no new inference or speedup claim.

Build date: 2026-11-02 UTC. Parent source: 54bee3b9f7eb6ec8e9bb9e0e7c4744b4952e0452.
Host compiler: MSVC 19.44.35228. Toolkit: CUDA 13.3.33. Target: SM86.
Dependencies: official unmodified llama.cpp b12019 copied into a new directory,
then modified through the checked-in apply.ps1 and apply-gpu.ps1.

Command, from the GreenBoost worktree:

```powershell
.\windows-port\tools\build_moe.ps1 `
    -Directory .\.validation\offload-20261102 `
    -CudaRoot 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.3' `
    -Architectures 86 -Jobs 16 `
    -SourceDirectory '..\greenboost-windows\.validation\llama-source\llama.cpp-b12019'
```

Result: exit 0. The clean build completed all 292 steps and linked
llama-completion.exe, llama-bench.exe, llama-speculative-simple.exe and their
libraries. Source review then allowed the upstream NONE sentinel in the
speculative type list and preserved errors from target/draft initialisation
and batch processing. Reapplying the GPU patch to clean upstream files and
rebuilding the affected targets also exited 0.
Final output:

```text
[5/11] Building CXX object common\CMakeFiles\llama-common.dir\speculative.cpp.obj
[6/11] Linking CXX shared library bin\llama-common.dll
[7/7] Linking CXX executable bin\llama-speculative-simple.exe
Backend: ...\.validation\offload-20261102\build\bin
```

Local full logs are .validation/offload-build-20261102.log and
.validation/offload-build-final-20261102.log. No built inference, benchmark or
test executable was launched. This proves SM86 compilation only. New cache
correctness, prefetch overlap, speculative acceptance, CUDA placement during
inference, memory savings and throughput remain unmeasured. Other SM targets
were not compiled in this revision. No independent review was performed.

Logicka preregistration: case f5c4add3-c7b5-4aea-b721-4118ad62e03a,
hypothesis f934b976-554b-45ce-a5b2-f3a682095fe4, prepared record
f733a3d8-9f62-4063-a119-c086f2e96e8f. Execution is deferred at Chris's request.
There is no supported causal or performance conclusion from this revision.
