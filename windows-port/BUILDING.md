# Building the portable Windows package

Use Windows x64, Visual Studio C++ Build Tools and CMake 3.20 or newer. The CUDA SDK and WDK are not required for the launcher, shim or driver-API smoke test.

This is a native Windows build using MSVC and Win32 APIs. WSL and Linux are
not required. The separate CUDA MoE backend also builds natively on Windows;
its CUDA kernels run through NVIDIA's Windows driver.

Run the build script from any working directory. Paths are resolved relative to the script, and existing build files are retained unless you explicitly pass `-Clean`.

## Microsoft Detours source build

This is the release build route. In an **x64 Native Tools Command Prompt**, clone and build Detours 4.0.1:

```bat
git clone --depth 1 --branch v4.0.1 https://github.com/microsoft/Detours.git C:\src\Detours
set DETOURS_TARGET_PROCESSOR=X64
cd /d C:\src\Detours\src
nmake
```

Then, from PowerShell in the GreenBoost repository:

```powershell
.\windows-port\build.ps1 -DetoursRoot C:\src\Detours -StaticRuntime -Package
```

Detours' source Makefile uses the static MSVC runtime. `-StaticRuntime` matches it. The release ZIP therefore needs no separate VC++ runtime for GreenBoost itself. CUDA applications retain their own dependencies.

Outputs go to `windows-port/tools/outputs`:

- `greenboost.exe`, `greenboost-info.exe`
- `greenboost_cuda.dll`
- `test_cuda.exe`
- `test_runtime.exe`, `test_lookup.exe` and `test_compatibility.ps1`
- Usage, validation and licence files
- `GreenBoost-Windows-2.5.0-experimental-x64.zip` when `-Package` is selected

Only the explicit portable files enter the ZIP. No driver, installer, signing certificate or local configuration is packaged.

## Detours through vcpkg

The manifest at `windows-port/vcpkg.json` declares Detours. With an existing
vcpkg checkout at `C:\vcpkg`, run from the repository root:

```powershell
Push-Location .\windows-port
try { & C:\vcpkg\vcpkg.exe install --triplet x64-windows }
finally { Pop-Location }
.\windows-port\build.ps1 -Package
```

The build script uses `windows-port/vcpkg_installed/x64-windows` when present.
An explicit `-DetoursRoot` takes precedence; `VCPKG_ROOT/installed/x64-windows`
is the fallback. The manifest does not download dependencies during the build
script itself. Run the vcpkg install step first and check its exit code.

If Detours is already installed as `detours:x64-windows`:

```powershell
.\windows-port\build.ps1 -DetoursRoot C:\vcpkg\installed\x64-windows
```

Alternatively set `VCPKG_ROOT`. This dynamic-runtime build uses the corresponding Microsoft VC++ x64 runtime. Do not combine a dynamic-runtime Detours library with `-StaticRuntime`.

## Options

`-Config Release|Debug|RelWithDebInfo` chooses a configuration. Release is used for distribution. `-Generator` overrides CMake's Visual Studio selection, for example `-Generator "Visual Studio 17 2022"`. Normally let CMake discover the installed version.

`-Clean` removes only the port's verified build directory. It is not needed for ordinary incremental builds. Missing Detours fails configuration explicitly.

For direct CMake use:

```powershell
cmake -S windows-port -B windows-port/build -A x64 -DCMAKE_PREFIX_PATH=C:/src/Detours -DGB_STATIC_RUNTIME=ON
cmake --build windows-port/build --config Release
```

## Validation

`-Storage -CudaRoot 'C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v13.3'`
also builds the experimental file residency library and its GPU test. This
optional target requires CUDA SDK headers and the driver import library;
the ordinary portable build remains SDK independent. It produces the separate
`GreenBoost-Windows-2.5.0-experimental-storage-x64.zip`. See
[EXPERIMENTAL.md](EXPERIMENTAL.md) for the API and tested scope.

The build includes `test_cuda`, `test_runtime`, `test_lookup`, `test_child`, `test_capacity`, `test_free_error` and `test_early_alloc`. CUDA tests require a real NVIDIA GPU and driver. See [EXPERIMENTAL.md](EXPERIMENTAL.md) for current tests and [VALIDATION.md](VALIDATION.md) for historical release measurements. The optional historical `test_uvm` target is available when CMake finds the CUDA SDK.

The CI matrix covers `windows-2022` with Visual Studio 2022 and
`windows-2025-vs2026` with Visual Studio 2026. Each job selects the named VS
major version for Detours and GreenBoost, and records the installed version
in the job summary. The [runner manifest](https://github.com/actions/runner-images/blob/main/images/windows/Windows2025-VS2026-Readme.md)
listed VS 2026 version 18.11.12315.225 when inspected on November 2, 2026.
The newly added matrix has not been run for this revision.

When CI runs, it checks compilation, packaging, help and the launcher's
missing-application error. Hosted runner results do not establish GPU behaviour.
The source also builds `test_meminfo_first` and `test_hostreg`. Commands and
the unrun acceptance cases are in [ISSUE_REVISIONS.md](ISSUE_REVISIONS.md).

## Legacy kernel driver

`GB_BUILD_DRIVER=ON` deliberately stops with a clear message. The old CMake driver target is not a complete WDK driver package. The legacy KMDF source and installation scripts are retained for separate development. This release does not provide or qualify a driver, catalogue or signing procedure, and the portable path does not need them.
