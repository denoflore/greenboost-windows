# SPDX-License-Identifier: GPL-2.0-only
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Model,
    [Parameter(Mandatory)][string]$LlamaDirectory,
    [ValidateRange(0,31)][int]$Gpu=0,
    [ValidateRange(2,1048576)][int]$ExpertVramMiB=1024,
    [ValidateRange(0,1048576)][int]$ExpertRamMiB=4096,
    [ValidateRange(128,1048576)][int]$Context=2048,
    [ValidateRange(1,32768)][int]$Tokens=128,
    [ValidateRange(1,512)][int]$MicroBatch=8,
    [ValidateRange(0,64)][int]$HotExperts=8,
    [ValidateRange(0,1024)][int]$PrefetchMiB=16,
    [ValidateSet('None','Draft','Mtp')][string]$Speculation='None',
    [string]$DraftModel,
    [ValidateRange(1,32)][int]$DraftTokens=4,
    [string]$Prompt='Explain how GPU memory differs from system RAM.',
    [switch]$VerboseBackend
)
$ErrorActionPreference='Stop'
$backend=(Resolve-Path -LiteralPath $LlamaDirectory).Path
if($DraftModel -and $Speculation -eq 'None') {$Speculation='Draft'}
if($Speculation -eq 'Draft' -and !$DraftModel) {throw '-Speculation Draft requires -DraftModel with a compatible vocabulary.'}
if($Speculation -ne 'None' -and $MicroBatch -lt ($DraftTokens+1)) {throw 'Set -MicroBatch to at least DraftTokens + 1 so verification can share one expert load.'}
$program=if($Speculation -eq 'None') {'llama-completion.exe'} else {'llama-speculative-simple.exe'}
$exe=Join-Path $backend $program
if(!(Test-Path -LiteralPath $exe)) {throw 'Build the opt-in backend with build_moe.ps1 first.'}
$modelPath=(Resolve-Path -LiteralPath $Model).Path
$names=@('CUDA_VISIBLE_DEVICES','CUDA_DEVICE_ORDER','GREENBOOST_EXPERT_VRAM_MB','GREENBOOST_EXPERT_RAM_MB','GREENBOOST_EXPERT_HOT','GREENBOOST_EXPERT_PREFETCH_MB','GREENBOOST_CUDA_ONLY','GGML_CUDA_DISABLE_FUSION','GGML_CUDA_GRAPH_OPT')
$saved=@{}
foreach($name in $names){$saved[$name]=[Environment]::GetEnvironmentVariable($name,'Process')}
try {
    $env:CUDA_VISIBLE_DEVICES="$Gpu"
    $env:CUDA_DEVICE_ORDER=$null
    $env:GREENBOOST_EXPERT_VRAM_MB="$ExpertVramMiB"
    $env:GREENBOOST_EXPERT_RAM_MB="$ExpertRamMiB"
    $env:GREENBOOST_EXPERT_HOT="$HotExperts"
    $env:GREENBOOST_EXPERT_PREFETCH_MB="$PrefetchMiB"
    $env:GREENBOOST_CUDA_ONLY='1'
    $env:GGML_CUDA_DISABLE_FUSION='1'
    $env:GGML_CUDA_GRAPH_OPT='0'
    $argsRun=@('-m',$modelPath,'-ngl','999','-dev','CUDA0','-sm','none','-mg','0',
        '-ot','.*=CUDA0','-fa','on','-t','1','-b',"$Context",'-ub',"$MicroBatch",
        '--no-host','-fit','off','-c',"$Context",'-n',"$Tokens",'-p',$Prompt,
        '--backend-sampling','--samplers','temperature','--temp','0')
    if($Speculation -eq 'None') {$argsRun+='--no-conversation'}
    else {
        $kind=if($Speculation -eq 'Mtp') {'draft-mtp'} else {'draft-simple'}
        $argsRun+=@('--spec-type',$kind,'--spec-draft-n-max',"$DraftTokens",'--spec-draft-n-min','1','--draft-p-min','0',
            '--spec-draft-sampling','greedy','--spec-draft-backend-sampling',
            '--spec-draft-ngl','999','--spec-draft-device','CUDA0','--spec-draft-override-tensor','.*=CUDA0')
        if($DraftModel) {$argsRun+=@('--model-draft',(Resolve-Path -LiteralPath $DraftModel).Path)}
    }
    Write-Host "Expert VRAM: $ExpertVramMiB MiB; pinned RAM: $ExpertRamMiB MiB; hot experts: $HotExperts; prefetch: $PrefetchMiB MiB; speculation: $Speculation"
    if($VerboseBackend){$argsRun+='-v'}
    & $exe @argsRun
    if($LASTEXITCODE){throw "Paged CUDA inference failed ($LASTEXITCODE)."}
} finally {
    foreach($name in $names){[Environment]::SetEnvironmentVariable($name,$saved[$name],'Process')}
}
