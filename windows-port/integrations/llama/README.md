# Configure MoE offloading

This experimental backend keeps routed expert weights in a GGUF file, caches
file pages in pinned system RAM and maps selected pages into a fixed VRAM pool.
The model's CUDA router remains responsible for expert selection. Calculations
and greedy sampling use CUDA; unsupported CPU computation fails explicitly.

**The November 2 changes have been compiled, but have not been run or
benchmarked.** Hot-expert retention, prefetch and speculative decoding are new
source functionality. The older measurements below cover demand paging only.
The beta 3 download does not include this backend.

## Choose when to offload

Use ordinary loading when the model and context fit on your card. Choose this
backend before launch when a supported quantised MoE model needs a bounded
expert working set. The ordinary launcher does not switch modes automatically.
This adapter does not page dense weights or connect to an existing Ollama,
LM Studio or server installation.

`ExpertVramMiB` is actual VRAM reserved for expert pages. `ExpertRamMiB` is
pinned RAM used to cache those pages. The portable allocation shim's `ExtraMiB`
allowance is a separate mechanism and does not configure this backend.
`greenboost.exe`, Detours and the legacy kernel driver are unnecessary here.

## Build

Install Visual Studio C++ Build Tools and Windows SDK, CMake, Ninja and a CUDA
Toolkit supported by your GPU and compiler. Keep CMake and Ninja on `PATH`.
Download or update this repository, then open PowerShell at its root.

```powershell
.\windows-port\tools\build_moe.ps1 `
    -Directory 'D:\builds\greenboost-moe-current' `
    -CudaRoot 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.3' `
    -Architectures 86
```

| GPU family | Architecture |
| --- | --- |
| RTX 2000 | `75` |
| RTX 3000 | `86` |
| RTX 4000 | `89` |
| RTX 5000 | `120` |

These are compilation targets. RTX 2000 execution remains unverified.
The Toolkit must support the selected target. Use `-Architectures '75;86;89;120'`
for all four; that is the default. `-Jobs 4` reduces compiler concurrency from
the default eight. `-SourceDirectory 'D:\src\llama.cpp-b12019'` copies an
unmodified b12019 source tree instead of downloading it.

The helper applies exact source changes to official llama.cpp b12019 and builds
`llama-completion.exe`, `llama-bench.exe` and `llama-speculative-simple.exe`.
It copies CUDA runtime DLLs into `build\bin`. Keep that folder together.
The build disables tests. Compiling a benchmark executable does not run it.

**Use a fresh `-Directory` when updating GreenBoost.** A previously prepared
source directory is not patched again. Arbitrary llama.cpp revisions are not
supported. Omitting `-Directory` uses
`windows-port\tools\backends\greenboost-moe-b12019`.

## Choose the GPU and model

```powershell
$backend='D:\builds\greenboost-moe-current\build\bin'
& "$backend\llama-completion.exe" --list-devices
```

Use the CUDA device number printed there, with no pre-existing
`CUDA_VISIBLE_DEVICES` filter in that shell. NVIDIA tools can number cards
differently. `run_moe.ps1 -Gpu 0` exposes the selected physical CUDA device
as CUDA0 inside the process and restores the original environment afterwards.

Supply your own **quantised MoE GGUF in one file**. Keep the file present and
unchanged while the application runs. Its expert row width must satisfy the
pinned backend's CUDA alignment requirements. Unsupported layouts fail with
a diagnostic. A model name alone does not establish compatibility: the backend
must support its architecture, quantisation and any speculative sidecar.
Xolotl XQ/GSQ bundles and rank files are not accepted by this adapter.

## Set memory budgets and launch

Illustrative starting settings for a 24 GiB card and 128 GiB RAM:

```powershell
$run=@{
    LlamaDirectory=$backend
    Model='D:\models\your-moe.gguf'
    Gpu=0
    ExpertVramMiB=12288
    ExpertRamMiB=65536
    HotExperts=8
    PrefetchMiB=16
    Context=4096
    MicroBatch=8
    Tokens=128
    Prompt='Explain how a heat pump works.'
}
.\windows-port\tools\run_moe.ps1 @run
```

This reserves a 12 GiB expert VRAM pool and up to 64 GiB pinned RAM cache.
It is not a measured profile or a fit guarantee. Actual allocations are rounded
to 2 MiB pages and capped by file size. Budgets are **per backing GGUF file**;
an MoE draft in another file can require another pool and cache. Prefer a small
dense draft if you use ordinary draft speculation.

The VRAM budget must leave room for dense and shared weights, KV cache,
temporary buffers, CUDA, display use and any draft model. The RAM budget must
leave room for Windows, applications, file cache and staging. Pinned RAM cannot
be paged out normally. Allocating nearly all system RAM can make the machine
unresponsive. Choose an explicit budget that leaves sufficient headroom.

A required expert span, including the union of experts selected across a
microbatch, must fit in the VRAM pool after alignment. Larger microbatches can
reuse uploads across more tokens but can also request more distinct experts.
The logical batch limit is the configured context; `MicroBatch` bounds the
physical CUDA batch. There is no automatic spill to CPU calculations.

| Setting | Default | Meaning |
| --- | --- | --- |
| `ExpertVramMiB` | 1024 | Fixed expert VRAM pool. Increase when other allocations have room. |
| `ExpertRamMiB` | 4096 | Pinned file cache. `0` uses two 2 MiB staging buffers and disables prefetch. |
| `HotExperts` | 8 | Up to this many experts per matrix receive soft eviction preference, chosen by CUDA recent-use history. `0` disables hints. |
| `PrefetchMiB` | 16 | Maximum new speculative file reads per expert operation. `0` disables them. This is work within the RAM cache, not an additional allocation. |
| `Context` | 2048 | Context capacity, including prompt and generated text. |
| `MicroBatch` | 8 | Maximum physical batch. For speculation, use at least `DraftTokens + 1`. |
| `Tokens` | 128 | Requested maximum output length. |
| `Gpu` | 0 | CUDA ordinal before the launcher applies its visibility filter. |
| `Speculation` | None | `None`, `Draft` or `Mtp`. Providing `DraftModel` selects `Draft` unless `Mtp` was selected. |
| `DraftModel` | unset | Compatible ordinary draft GGUF, or a supported MTP sidecar with `Mtp`. |
| `DraftTokens` | 4 | Maximum proposed tokens per verification pass. |
| `VerboseBackend` | off | Additional upstream diagnostics. |

## What caching and prefetch actually do

CUDA counts the actual routed expert IDs, maintains decaying frequency history
and selects the most used experts for each matrix. File pages belonging to
those experts receive an eviction preference. Demand can evict them when needed;
no preference can exclude an expert selected by the router.

After submitting a matrix kernel, the host starts asynchronous Windows reads
for subsequent gate/up/down projections in the same layer. It can also stage
experts predicted from the following layer's previous CUDA history. Idle cache
lanes accept those reads. A busy cache skips speculative reads instead of
waiting for a free lane.

Prefetch fills pinned RAM only. Actual demand still waits for required uploads
and CUDA mapping permissions before launching the consuming kernel. A wrong
prediction wastes read/cache capacity; it does not substitute weights or change
routing. The implementation uses Windows file caching and RAM staging, rather
than direct SSD-to-GPU I/O. Histories start empty each process.

To disable both new cache hints while retaining demand paging:

```powershell
$run.HotExperts=0
$run.PrefetchMiB=0
.\windows-port\tools\run_moe.ps1 @run
```

## Optional speculative decoding

Speculation proposes a short sequence with a draft model, then asks the target
to verify that sequence in one batch. GreenBoost acquires the union of routed
experts for that batch. Accepted proposals may therefore share a target pass
and its uploads. Rejected proposals require extra work, and a draft also
consumes VRAM. Whether this is faster is unmeasured here.

The launcher uses **greedy CUDA sampling** for both target and draft. Target
sampled IDs decide acceptance. The CPU performs sequence bookkeeping and I/O;
it does not rank logits or execute expert calculations. Missing CUDA sampling
or a scheduled CPU calculation produces an error. Grammar, probabilistic
rejection sampling, route bias and confidence pruning are outside this profile.

For an ordinary small draft with a vocabulary compatible with the target:

```powershell
$run.Speculation='Draft'
$run.DraftModel='D:\models\compatible-small-draft.gguf'
$run.DraftTokens=4
$run.MicroBatch=8
.\windows-port\tools\run_moe.ps1 @run
```

For a target with a supported MTP head embedded in its GGUF:

```powershell
$run.Remove('DraftModel')
$run.Speculation='Mtp'
.\windows-port\tools\run_moe.ps1 @run
```

If that architecture uses a separate supported MTP sidecar, set `DraftModel`
to its GGUF while keeping `Speculation='Mtp'`. Upstream controls the model/head
compatibility. The wrapper supports `draft-simple` and `draft-mtp`; it does not
expose DSpark, DFlash, N-gram draft generation or Xolotl-specific model formats.
These modes have compilation evidence only in this revision.

To return to a single target pass per generated token:

```powershell
$run.Remove('DraftModel')
$run.Speculation='None'
.\windows-port\tools\run_moe.ps1 @run
```

## Read the output and handle errors

Startup prints the process ID, CUDA ordinal, PCI identity and actual pool/cache
sizes. Exit diagnostics include demand hits/misses, uploads, evictions,
prefetch reads/hits and preferred-page evictions. These counters describe work;
allocated VRAM alone does not establish GPU execution or a speedup.

| Message or symptom | Action |
| --- | --- |
| Requested span union exceeds the resident VRAM budget | Increase `ExpertVramMiB` if other allocations leave room, or reduce `MicroBatch` and draft length. |
| CUDA allocation fails | Reduce pool, context, batch or draft size. Dense/shared weights still have to fit. |
| Pinned staging allocation fails | Reduce `ExpertRamMiB` and leave more RAM for Windows. |
| Unsupported quantisation, row alignment or matrix path | Use a model/quantisation supported by this pinned CUDA backend. |
| CUDA cannot execute an operation; CPU computation disabled | That operation is outside this CUDA profile. It will not silently run on CPU. |
| CUDA sampling unavailable | Use the launcher and its greedy settings; this backend/model combination may need further support. |
| Draft vocabulary/head incompatible | Use the correct compatible draft or disable speculation. |
| Generation is slow with many uploads | More expert VRAM may avoid transfers. Cache hints and drafts can also add overhead. Their performance needs measurement. |
| Old behaviour after rebuilding | Build into a fresh directory and launch its new `build\bin`. |

For ordinary loading, use the [portable workflow](../../../README.md#use-the-portable-allocation-shim)
and omit this expert-paging backend. Environment settings made by the wrapper
are restored even when the child fails.

## Evidence

The [November 1 receipts](../../STREAMING_RESULTS_20261101.json) include the
commands, output, process identities, GPU samples and profiler summaries.

The new receipts distinguish storage integrity from model execution.
The same-build resident and paged Granite runs generated identical text for
the initial 64-token test. The expert pool was 32 MiB. Adapter-wide peak
memory readings were approximately 2,484 MiB resident and 1,820 MiB paged,
including existing desktop memory; these are not isolated allocation totals.

Paging was slower for this model, which fits in VRAM. The resident run
reported 128.77 decode tokens/s. Initial paged runs reported 3.86 tokens/s
with a 128 MiB RAM cache and 5.79 with 768 MiB. These are single exploratory
runs, not repeated performance qualification.

The final launcher build also matched the resident backend's generated text
for two different prompts (64 and 32 output tokens). A deliberately undersized
2 MiB pool failed with the explicit resident-budget diagnostic. Storage
integrity additionally passed on the RTX 5090; model inference on that card
has not been checked in this revision.

Nsight Systems observed PID 67396 running 75,329 CUDA kernels on the RTX 3060
at PCI 0000:09:00.0, including 4,749 routing-request kernels. It recorded
about 195 ms of kernel activity and 7.26 seconds of host-to-device transfers.
The 2 MiB page granularity uploaded about 45.9 GB over this small-model run.
This identifies transfer and mapping costs; it does not establish a speedup
over resident inference or a cold-SSD benchmark.

Use the resident backend when the model fits. This experimental path supplies
explicit bounded residency. A large-model throughput claim needs a matching
large-model receipt.

## Storage API

`FileTensor::acquire_many(spans)` protects the union of noncontiguous spans.
Submit consumers on `stream()`, or call `record_use(consumer_stream)`
after submitting them and before the next acquisition. The original
`acquire(offset, bytes)` API remains supported.

Build the existing test_storage and the new tests/test_residency.c with
GB_BUILD_STORAGE=ON. The latter reuses the original fixture's CUDA verifier
and checks scattered spans, overlapping spans, an oversized union, a partial
last chunk, a separate consumer stream and cache-disabled behaviour.

The original tests passed unchanged. The deliberate wrong-seed control failed
with GPU mismatches, as required. Logicka's causal report remains inconclusive
because the imported summaries do not establish executed-source lineage and
its completed-run contract rejects a nonzero expected-failure control.
No independent review has been recorded. These limitations do not turn the
captured CUDA results into general production qualification.
