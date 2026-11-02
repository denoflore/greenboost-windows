# Issue revisions, November 2, 2026

This revision addresses the remaining source changes from the October 31
handoff for issues #14, #15 and #12. Native Windows compilation succeeded.
**No runtime tests, inference, benchmarks or CI jobs were run for
these changes**, at the owner's request. Existing receipts are untouched.
The machine-readable build record is [ISSUE_REVISIONS_20261102.json](ISSUE_REVISIONS_20261102.json).

## Changes and remaining acceptance

| Issue | Source change | Remaining evidence or decision |
| --- | --- | --- |
| #14 | Failed A/W child injection logs the Windows error and retries ordinary CreateProcess once, with the original command line and flags. CUDA attributes now have names. | The original child-injection question is answered by the historical `final-child-A` and `final-child-W` receipts. The new WOW64 retry and nested-child cases below are unrun. |
| #15 | Windows legacy and Linux registration paths check mapped-memory support and gate host-pointer recovery on every visible device. Linux memory queries call the real runtime under a thread local guard. | Registration recovery and first-call runtime behaviour are unrun. Compile success alone does not close these runtime bugs. |
| #12 | Added the VS 2026 runner, Detours manifest and local prefix discovery. Historical build briefs point to BUILDING.md. | Local VS 2022 build succeeded. The VS 2026 job and clean-VM/vcpkg route remain unrun. |
| #13 | Capacity interception was repaired earlier. This revision leaves allowance policy unchanged. | The reported 40 GB model is not qualified. Capacity policy remains the owner's decision. |
| #9 | The portable beta 3 release asset exists. The old driver-package plan is superseded. | The Linux upstream strategy remains the owner's decision; the tree and submodules are unchanged. |

## Build evidence

The portable build ran from the repository root:

```powershell
.\windows-port\build.ps1 -DetoursRoot '..\greenboost-windows\.validation\detours' -StaticRuntime -Package
```

The Detours location above is the local dependency checkout used for this
build. For a new machine, follow [BUILDING.md](BUILDING.md). The build used
Visual Studio Build Tools 2022, MSVC 19.44.35228.0 and CMake 4.3.3. It compiled
the shim, launcher and verification executables and produced the experimental
portable ZIP. No executable from that build was run. The existing
`WIN32_LEAN_AND_MEAN` macro warning remains.

The root-level Linux reference shim was separately compiled for #15. That
historical source check is recorded in the JSON receipt. Its library and
compiler environment are not part of the Windows product or its dependencies.
The Windows package contains Windows binaries built with MSVC; WSL is not
required to build or run it.

The CI job names explicitly identify VS 2022 and VS 2026. The
[VS 2026 runner manifest](https://github.com/actions/runner-images/blob/main/images/windows/Windows2025-VS2026-Readme.md)
listed version 18.11.12315.225 on image 20261021.278.1 when read on November 2.
Each job records its actual installed version when it runs. This revision
uses a skip-CI commit because execution was deferred.

## Manual acceptance commands, not run

These are instructions for a later authorised verification pass. Use a fresh
PowerShell session from the repository root. Select the CUDA ordinal appropriate
to the machine. The example `4` is the original workstation's RTX 3060.

```powershell
$out = (Resolve-Path .\windows-port\tools\outputs).Path
$tests = (Resolve-Path .\windows-port\build\tests\Release).Path
$env:CUDA_VISIBLE_DEVICES = '4'
$env:GREENBOOST_DEBUG = '1'
$env:GREENBOOST_EXTRA_MB = '1024'
$env:GREENBOOST_ALLOC_POLICY = 'managed'
```

### Child WOW64 and nested injection

```powershell
& "$out\greenboost.exe" "$tests\test_child.exe" W 'C:\Windows\SysWOW64\cmd.exe /c exit 0'
# Expected: exit 0 and "child launched uninjected" after the injection error.

$leaf = '"{0}\test_cuda.exe" - 2 0 512 1' -f $tests
$nested = '"{0}\test_child.exe" W "{1}"' -f $tests, $leaf.Replace('"', '\"')
& "$out\greenboost.exe" "$tests\test_child.exe" W $nested
# Expected: child and grandchild PIDs, managed=1, allowance in total_mb,
# GPU fill/readback/free succeeds, exit 0. The leaf loads no shim itself.
```

Also repeat the existing A and W child cases. Record the actual Windows
injection error from the WOW64 case; no error number has been measured for
this revision. Only x64 injection is shipped. CreateProcessAsUser,
CreateProcessWithToken and CreateProcessWithLogon remain unhooked.

### First CUDA call is cudaMemGetInfo

```powershell
$runtime = 'C:\path\to\application\cudart64_13.dll'
& "$tests\test_meminfo_first.exe" $runtime
& "$out\greenboost.exe" "$tests\test_meminfo_first.exe" $runtime
```

Both processes must report `result=0`. Read `total_mb` from the plain control,
then repeat the injected command with an expected total equal to that control
plus 1024 as the final argument. This detects a missing or doubled allowance.
The device visibility and configured allowance must stay the same. The current
capacity policy is unchanged, including when only one device is visible.

The root-level Linux reference shim has separate runtime behaviour. Its
no-libcudart context path and the reporter's R615 configuration remain
unverified. Windows does not load that library.

### Legacy registered host memory

This requires a separately installed KMDF driver. The portable package does
not install one. `test_hostreg` uses the production allocation path and reports
exit 77 if native or managed allocation succeeds before registration. That
is an unexercised path, never a pass.

```powershell
$env:GREENBOOST_LEGACY_DRIVER = '1'
$env:GREENBOOST_ALLOC_POLICY = 'adaptive'
& "$out\greenboost.exe" "$tests\test_hostreg.exe" 512
```

The size must meet the configured allocation threshold. A useful registration
receipt needs the shim's `driver mapped` and `registered memory` log lines,
the program's `all_visible_gate`, host/device pointers and exit code. A 512 MiB
allocation will commonly remain native and return 77. Choose any larger case
only within the machine's measured memory budget. Do not force allocator
errors or treat an ordinary allocation as evidence of the legacy mechanism.

## Open design decisions

The October 31 handoff predicted failure of a single-visible-device oversized
allocation. Later local controls contradicted that prediction on this
workstation. These changes do not resolve why visibility changed allocation
behaviour, select a new capacity policy, or establish oversized-model support.

The vendored Linux shim receives the two bounded bug fixes in place. Whether
to freeze the Linux tree as reference or track a pinned upstream version
remains undecided. No upstream sync or submodule removal is included.
