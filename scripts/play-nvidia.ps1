# Starts the title on an NVIDIA laptop/desktop GPU using the cool_fox engine baseline
# (Series S 2-plane Compose UI, Wave32 fixes, synchronous bake uploads, residency guard),
# plus optional render-scale/upscaler hooks and automatic 4-6 GB VRAM / 16 GB RAM tuning.
#   scripts\play-nvidia.ps1 -Exe <path of your own copy's executable>
# -RenderScale     internal render scale (default '' = native Series S dynamic temporal upscaler; e.g. '0.5' for extra FPS)
# -UseFsr          use AMD FSR4 instead of the title's own temporal upscaler on Series S (heavier & falls back to NewBE on NVIDIA)
# -OwnUpscaler     use title's own temporal upscaler instead of FSR (enabled automatically on Series S NVIDIA unless -UseFsr)
# -NoFrameGeneration disable the RTX 30-compatible DLSS SR + AMD FSR 3 frame-generation path
# -SmoothMotion    run victory_sm.exe copy instead of victory.exe (RTX 40/50 only)
# -SeriesX         use Series X profile instead of Series S (heavier on 4 GB VRAM)
# -Safe            without thin lists / join parts / upload ahead (troubleshooting)
# -RayTracing      enable the title's ray-traced indirect light (heavier on 4 GB VRAM)
# -Log             write logs to a file instead of only the console
# -LogLevel        tracing level (default 'warn' for max FPS; use 'info' when capturing diag logs)
# -Build           release (default if built, fastest) or diag (full diagnostics)
# -More            extra overrides: -More @{VICTORY_RENDER_SCALE='0.5'}
param(
    [Parameter(Mandatory)][string]$Exe,
    [string]$RenderScale = '',
    [switch]$OwnUpscaler,
    [switch]$UseFsr,
    [switch]$NoFrameGeneration,
    [switch]$SmoothMotion,
    [switch]$SeriesX,
    [switch]$Safe,
    [switch]$RayTracing,
    [string]$Log = '',
    [string]$LogLevel = 'warn',
    [ValidateSet('auto', 'diag', 'release')][string]$Build = 'auto',
    [hashtable]$More = @{}
)

# Detect discrete NVIDIA VRAM (MiB) and host RAM (GiB) to tune laptop headroom automatically.
$vramMb = 0
try {
    $smi = & nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>$null
    if ($smi) {
        $vramMb = ($smi | ForEach-Object { ($_ -as [int]) } | Measure-Object -Maximum).Maximum
    }
} catch {}
if ($vramMb -le 0) {
    try {
        $vramMb = [int]((Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1).AdapterRAM / 1MB)
    } catch {}
}
$ramGb = 0
try {
    $ramGb = [int][Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
} catch {}

$lowVram = ($vramMb -gt 0 -and $vramMb -le 6144)
$lowRam = ($ramGb -gt 0 -and $ramGb -le 20)

$settings = @{
    # Fast cool_fox pareto-residency engine set (Series S / NVIDIA verified baseline).
    VICTORY_AMBIENT = '1.2'; VICTORY_AMBIENT_FLOOR = '1.2'; VICTORY_SHADOW_LIFT = '1.2'
    VICTORY_AMBIENT_AIR = '1.5'; VICTORY_AMBIENT_MOST = '2'
    VICTORY_TEXTURE_NO_WAIT = '1'; VICTORY_RELAY = '2'; VICTORY_WIDE_BACK = '1'; VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_INDIRECT_MERGE = '1'; VICTORY_RANGE_LOCK = '1'
    VICTORY_JOIN_COPIES = '1'; VICTORY_INDIRECT_WINDOW = '1'; VICTORY_RELAY_COPY = '1'; VICTORY_CARD_STEPS = '2'
    VICTORY_INDIRECT_BATCH = '2'; VICTORY_MAP_THREADS = '1'; VICTORY_TITLE_PRIORITIES = '0'
    VICTORY_CARD_AWAKE = '0'; VICTORY_SHOW_AFTER = '1'
    # Keep safe speed ports on, but keep Port 2/5 (DESCRIPTORS/CBV) off to avoid black-face fallback misses.
    VICTORY_PORT_CONSTANTS = '1'; VICTORY_PORT_DESCRIPTORS = '0'
    VICTORY_PORT_CBV = '0'; VICTORY_PORT_GUARD = '1'; VICTORY_PORT_JOURNAL = '1'
    VICTORY_LEVELS_ON_DEMAND = '0'; VICTORY_CARD_BUFFERS_MIN_MB = '1'
    VICTORY_SLOT_EVICT = '1'; VICTORY_SAMPLED_MARKS = '1'; VICTORY_SAMPLED_EVICT = '1'
    # Scrub NaN/Inf in pixel shader colour exports and float image stores (fixes black blobs/white blowouts).
    VICTORY_NAN_SCRUB = '1'
    # Brief wait once per new pipeline without multi-second frame stalls.
    VICTORY_PIPELINE_WAIT_MS = '500'
    # NVIDIA caps the shader-visible view heap at 1,000,000; 524,288 dynamic slots prevents dropped draws.
    VICTORY_DYNAMIC_SLOTS = '524288'
    # Disable D3D background shader recompile threads competing with 6P+4E laptop cores.
    VICTORY_D3D12_BACKGROUND = '0'
    VICTORY_LOG = $LogLevel
}

if (-not $SeriesX -and -not $UseFsr) {
    # Series S enables AMD FSR4 ACO by default, which fails ACO deserialization on PC (NewBE
    # fallback) and stalls/TDRs 4 GB laptop GPUs; use the title's lightweight temporal upscaler.
    $settings.VICTORY_OWN_UPSCALER = '1'
}
if ($RenderScale) {
    $settings.VICTORY_RENDER_SCALE = $RenderScale
    if (-not $SeriesX -and -not $UseFsr) {
        $settings.VICTORY_OWN_UPSCALER = '1'
    }
}
if ($OwnUpscaler) {
    $settings.VICTORY_OWN_UPSCALER = '1'
}

if ($Safe) {
    $settings.VICTORY_UNDER_WIDE = '0'; $settings.VICTORY_LAND_ECHO = '0'
} else {
    $settings.VICTORY_THIN = '1'
    $settings.VICTORY_JOIN_PARTS = '8'
    $settings.VICTORY_UPLOAD_AHEAD = '1'
}

if ($RayTracing) {
    $settings.VICTORY_BVH_BUILDER = '1'
} else {
    $settings.VICTORY_BVH_MISS = '1'
    $rtOffPath = Join-Path $PSScriptRoot 'rt_off_hashes.txt'
    if (Test-Path $rtOffPath) {
        $rtOffHashes = Get-Content $rtOffPath | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }
        if ($rtOffHashes.Count -gt 0) {
            $settings.VICTORY_SKIP_PIPELINES = ($rtOffHashes -join ',')
        }
    }
}

if ($lowRam -and -not $lowVram) {
    $settings.VICTORY_WINDOWS_BAR_MB = '3072'
}

if ($lowVram) {
    $settings.VICTORY_BASE_FPS = '30'
    # 4-6 GB VRAM laptops (e.g. RTX 3050 4 GB): 1080p output with 0.5x own upscaler,
    # auto on-demand mip levels + slot/sampled eviction (with 512px max dim fallback), keep BAR windows
    # off (0) so local VRAM isn't spilled to shared RAM, keep 384 MB card buffers so resource::room()
    # stays open for textures, and stage up to 256 MB / 500 ms per frame so textures stream smoothly.
    $settings.VICTORY_DISPLAY_MODE = '1920x1080'
    $settings.VICTORY_OWN_UPSCALER = '1'
    $settings.VICTORY_RENDER_SCALE = '0.5'
    $settings.VICTORY_LEVELS_ON_DEMAND = '0'
    $settings.VICTORY_TEXTURE_MAX_DIM = '512'
    $settings.VICTORY_CARD_BUFFERS_MB = '448'
    $settings.VICTORY_WINDOWS_BAR_MB = '0'
    $settings.VICTORY_TEXTURE_ROOM_PERCENT = '90'
    $settings.VICTORY_TEXTURE_STAGE_MB = '256'
    $settings.VICTORY_TEXTURE_STAGE_MS = '500'
    $settings.VICTORY_EARLY_TEXTURES_MS = '20'
    $settings.VICTORY_BAKE_TEXTURES_MS = '2500'

    # RTX 3050 supports DLSS Super Resolution but not NVIDIA DLSS Frame
    # Generation.  FSR 3 can interpolate the already-upscaled output on this
    # card, which is the one available way to materially raise displayed FPS
    # while the title is CPU/submission-bound.  It needs DLSS to own the
    # title's upscaling path and the SDK DLLs are fetched below on first use.
    # The title must use its FidelityFX route for DLSS to replace the
    # upscaling dispatch.  An explicit -OwnUpscaler is therefore also an
    # explicit preference for the non-frame-generation fallback.
    if (-not $NoFrameGeneration -and -not $OwnUpscaler) {
        $settings.VICTORY_OWN_UPSCALER = '0'
        $settings.VICTORY_DLSS = '1'
        $settings.VICTORY_DLSS_MODE = 'ultraperformance'
        $settings.VICTORY_FSR_FRAMEGEN = '1'
        $settings.VICTORY_FRAMEGEN_X = '2'
        $settings.VICTORY_FRAMEGEN_ROOM_RESERVE = '1'
    }
}

foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

if ($Build -eq 'auto') {
    $relPath = Join-Path $PSScriptRoot '..\target\release\victory.exe'
    $diagPath = Join-Path $PSScriptRoot '..\target\diag\victory.exe'
    if (Test-Path $relPath) { $Build = 'release' } elseif (Test-Path $diagPath) { $Build = 'diag' } else { $Build = 'release' }
}

if ($Build -eq 'diag' -and -not $settings.ContainsKey('VICTORY_D3D12_DRED')) {
    $settings.VICTORY_D3D12_DRED = 'faults'
}

$victory = Join-Path $PSScriptRoot "..\target\$Build\victory.exe"
if (-not (Test-Path $victory)) { Write-Host "No $victory. Build it first."; return }
if (-not (Test-Path $Exe)) { Write-Host "No $Exe."; return }

# The NVIDIA and AMD runtime DLLs are deliberately not committed.  Retrieve
# them from their vendors only when the low-VRAM frame-generation preset needs
# them; each helper validates what it installs.
if ($settings.VICTORY_FSR_FRAMEGEN -eq '1') {
    $streamline = Join-Path $PSScriptRoot '..\nvidia-sdk\Streamline\bin\x64\sl.interposer.dll'
    $fidelityFx = Join-Path $PSScriptRoot '..\amd-sdk\FidelityFX\bin\amd_fidelityfx_framegeneration_dx12.dll'
    if (-not (Test-Path $streamline)) { & (Join-Path $PSScriptRoot 'get-nvidia-sdks.ps1') }
    if (-not (Test-Path $fidelityFx)) { & (Join-Path $PSScriptRoot 'get-amd-fsr.ps1') }
    $settings.VICTORY_STREAMLINE_DIR = (Split-Path $streamline)
    $settings.VICTORY_FIDELITYFX_DIR = (Split-Path $fidelityFx)
}
$disp = if ($settings.VICTORY_DISPLAY_MODE) { $settings.VICTORY_DISPLAY_MODE } else { 'default' }
$scaleShown = if ($settings.VICTORY_RENDER_SCALE) { $settings.VICTORY_RENDER_SCALE } else { 'default' }
$upShown = if ($settings.VICTORY_OWN_UPSCALER -eq '1') { 'own' } elseif ($SeriesX) { 'series-x' } else { 'fsr4' }
$fgShown = if ($settings.VICTORY_FSR_FRAMEGEN -eq '1') { 'FSR3 2x (DLSS SR)' } else { 'off' }
Write-Host "VIctory ($Build): NVIDIA VRAM=${vramMb}MB RAM=${ramGb}GB lowVram=$lowVram lowRam=$lowRam display=$disp scale=$scaleShown upscaler=$upShown framegen=$fgShown"

if ($SmoothMotion) {
    $sm = Join-Path (Split-Path $victory) 'victory_sm.exe'
    if (-not (Test-Path $sm) -or (Get-Item $sm).LastWriteTime -lt (Get-Item $victory).LastWriteTime) {
        Copy-Item $victory $sm -Force
    }
    $victory = $sm
}

$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR'
Get-ChildItem Env:VICTORY_* | Where-Object { $_.Name -notin $paths } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }

$Exe = (Resolve-Path $Exe).Path
$runArgs = @('run', $Exe, '--execute')
if (-not $SeriesX) { $runArgs += @('--console', 'series-s') }

Push-Location (Join-Path $PSScriptRoot '..')   # victory.toml is looked for here
try {
    if ($Log) { & $victory @runArgs *> $Log } else { & $victory @runArgs }
} finally { Pop-Location }
