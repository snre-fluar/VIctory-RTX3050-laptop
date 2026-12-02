@echo off
setlocal EnableExtensions DisableDelayedExpansion
if not defined VICTORY_GAME_DIR set "VICTORY_GAME_DIR=C:\Users\raulf\Desktop\pro\GTA6.Xbox.v1.0.2.1-CYBERLEEK"
if not exist "%VICTORY_GAME_DIR%\game_scarlett_master.exe" (
  echo Set VICTORY_GAME_DIR to your own dump folder containing game_scarlett_master.exe. 1>&2
  exit /b 2
)
set "runner=%~dp0target\release\victory.exe"
if not exist "%runner%" (
  echo Run cargo build --release -p victory first. 1>&2
  exit /b 2
)
if not exist "%~dp0nvidia-sdk\Streamline\bin\x64\sl.interposer.dll" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\get-nvidia-sdks.ps1"
)
if not exist "%~dp0amd-sdk\FidelityFX\bin\amd_fidelityfx_framegeneration_dx12.dll" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\get-amd-fsr.ps1"
)

rem ── Cache ──────────────────────────────────────────────────────────────────
set "VICTORY_CACHE_DIR=%LOCALAPPDATA%\VIctory\cache-pareto"

rem ── Display ────────────────────────────────────────────────────────────────
set "VICTORY_DISPLAY_MODE=1920x1080"

rem ── Upscaling: DLSS Ultra-Performance (renders at ~540p, outputs 1080p) ───
set "VICTORY_DLSS=1"
set "VICTORY_DLSS_MODE=ultraperformance"
rem  OWN_UPSCALER=1: keep the title's own FidelityFX upscaler running.
rem  FSR 3 frame generation REQUIRES the title's own FidelityFX to supply
rem  depth + motion vectors on Series S.  Setting this to 0 disables the
rem  game's upscaler entirely and FSR 3 framegen has no inputs → stays off.
set "VICTORY_OWN_UPSCALER=1"

rem ── Frame generation: AMD FSR 3 × 2 on top of DLSS SR ────────────────────
set "VICTORY_FSR_FRAMEGEN=1"
if not defined VICTORY_FRAMEGEN_X set "VICTORY_FRAMEGEN_X=2"
set "VICTORY_FRAMEGEN_ROOM_RESERVE=1"
set "VICTORY_STREAMLINE_DIR=%~dp0nvidia-sdk\Streamline\bin\x64"
set "VICTORY_FIDELITYFX_DIR=%~dp0amd-sdk\FidelityFX\bin"
rem  series-s: tells the framegen hudless-detection to use the Series S path
rem  (a colour plane separate from the UI composite, not a copy in front of it).
set "VICTORY_MENU_CONSOLE=series-s"

rem ── Frame pacing ───────────────────────────────────────────────────────────
rem  VICTORY_BASE_FPS: minimum frame interval. Kept at 30 so the game's own
rem  frame clock targets 30 Hz; FSR 3 2× then shows 60 presented frames/s.
if not defined VICTORY_BASE_FPS set "VICTORY_BASE_FPS=30"

rem ── Submission pipeline ────────────────────────────────────────────────────
rem  RELAY=2: relay stage 2 (direct + relay queue) — highest throughput on
rem  the RTX 3050 laptop.
set "VICTORY_RELAY=2"
set "VICTORY_RELAY_COPY=1"
rem  Thin lists: needed for FSR 3 frame-gen to present in submission order.
set "VICTORY_THIN=1"
rem  Merge indirect dispatches → fewer GPU ring-buffer flushes.
set "VICTORY_INDIRECT_MERGE=1"
set "VICTORY_INDIRECT_BATCH=2"
set "VICTORY_INDIRECT_WINDOW=1"
set "VICTORY_RANGE_LOCK=1"

rem ── Card steps (avoid CPU stalls waiting for flights) ─────────────────────
set "VICTORY_CARD_STEPS=2"
set "VICTORY_CARD_REHASH_RUNS=1"

rem ── GPU clock keepalive ────────────────────────────────────────────────────
rem  CARD_AWAKE=0: avoids burning SM/power headroom on 40-75W RTX 3050 laptops.
set "VICTORY_CARD_AWAKE=0"

rem ── Lazy compare: 2.2 GB → ~2.6 MB of card reads per frame ───────────────
rem  The 174 MB constants heap is GPU-write-declared. Without lazy compare,
rem  EVERY submission reads ALL 174 MB back to find the ~2.6 MB shaders wrote.
rem  LAZY_COMPARE_MB=128 enables the smart per-piece tracking for buffers >=128 MB.
rem  LAZY_NARROW=1 further restricts flight-write tracking to only hot pieces,
rem  cutting 5.5 ms/frame of CPU planning on the submission thread.
set "VICTORY_LAZY_COMPARE_MB=128"
set "VICTORY_LAZY_NARROW=1"
set "VICTORY_LAZY_HOT=64"
set "VICTORY_LAZY_SWEEP=128"

rem ── CPU / thread tuning ────────────────────────────────────────────────────
rem  MAP_THREADS=1: single-threaded map so the 6P+4E laptop scheduler does
rem  not schedule them on efficiency cores at render time.
set "VICTORY_MAP_THREADS=1"
set "VICTORY_TITLE_PRIORITIES=0"
rem  Suppress D3D12 background shader recompile threads competing with game
rem  threads on 10-core laptop CPUs.
set "VICTORY_D3D12_BACKGROUND=0"

rem ── Frame-wait: skip sleeping to the next tick when late ──────────────────
rem  Without this, a frame that took longer than a tick wastes 16–17 ms
rem  sleeping into the next one before even starting. LATE_WAIT_LISTS
rem  controls how many in-flight waits we're willing to tolerate.
set "VICTORY_LATE_WAIT_LISTS=208"
rem  LATE_WAITS=0 is the default (fast: skip to current tick when already late).
rem  Explicitly unset in case another script set it.
set "VICTORY_LATE_WAITS="

rem ── Port / descriptor optimization ────────────────────────────────────────
set "VICTORY_PORT_CONSTANTS=1"
set "VICTORY_PORT_DESCRIPTORS=0"
set "VICTORY_PORT_CBV=0"
set "VICTORY_PORT_GUARD=1"
set "VICTORY_PORT_JOURNAL=1"

rem ── NaN scrub + visual fixes ───────────────────────────────────────────────
set "VICTORY_NAN_SCRUB=1"
set "VICTORY_WIDE_BACK=1"
set "VICTORY_SHOW_AFTER=1"

rem ── Lighting tweaks (ambient / shadow lift for perceptual quality) ─────────
set "VICTORY_AMBIENT=1.2"
set "VICTORY_AMBIENT_FLOOR=1.2"
set "VICTORY_SHADOW_LIFT=1.2"
set "VICTORY_AMBIENT_AIR=1.5"
set "VICTORY_AMBIENT_MOST=2"

rem ── Ray tracing: DISABLED (single biggest GPU saver on 4 GB VRAM) ─────────
set "VICTORY_BVH_MISS=1"
if exist "%~dp0scripts\rt_off_hashes.txt" (
  set "VICTORY_SKIP_PIPELINES_FILE=%~dp0scripts\rt_off_hashes.txt"
)

rem ── Shader / pipeline ──────────────────────────────────────────────────────
set "VICTORY_DYNAMIC_SLOTS=524288"
set "VICTORY_PIPELINE_WAIT_MS=500"

rem ── VRAM budget (4 GB card) ────────────────────────────────────────────────
rem  384 MB card buffers: freed 64 MB vs before for FSR 3 frame-gen buffer.
rem  CARD_BUFFERS_MIN_MB=1 lets the residency system shrink below 384 MB
rem  under VRAM pressure (texture-streaming spikes) rather than OOM.
set "VICTORY_CARD_BUFFERS_MB=384"
set "VICTORY_CARD_BUFFERS_MIN_MB=1"
rem  Keep BAR windows off so local VRAM is not spilled to shared RAM.
set "VICTORY_WINDOWS_BAR_MB=0"

rem ── Texture streaming (tuned for 4 GB VRAM / 16 GB RAM) ───────────────────
rem  512px max dim drops VRAM by ~30% vs 1024px with DLSS UP hiding the loss.
set "VICTORY_TEXTURE_MAX_DIM=512"
rem  On-demand mip levels off: pre-load all mips to avoid mid-frame pops.
set "VICTORY_LEVELS_ON_DEMAND=0"
set "VICTORY_TEXTURE_NO_WAIT=1"
set "VICTORY_SLOT_EVICT=1"
set "VICTORY_SAMPLED_MARKS=1"
set "VICTORY_SAMPLED_EVICT=1"
rem  90% of VRAM may be used by textures before eviction kicks in.
set "VICTORY_TEXTURE_ROOM_PERCENT=90"
rem  Stage up to 256 MB / 500 ms per frame (smooth streaming without hitches).
set "VICTORY_TEXTURE_STAGE_MB=256"
set "VICTORY_TEXTURE_STAGE_MS=500"
rem  Give textures 20 ms head-start before the first draw (reduces pop-in).
set "VICTORY_EARLY_TEXTURES_MS=20"
rem  2500 ms bake window: pre-cook all material bakes before the first frame.
set "VICTORY_BAKE_TEXTURES_MS=2500"

rem ── Buffer pool: recycle per-list upload/shared buffers ──────────────────
rem  Without this, each list makes and frees buffers fresh: ~11,000 allocs/min
rem  during streaming (7.5 s of waits on recording threads, run 2026-11-27).
rem  BUFFER_POOL=1 hands them out from a pool instead of going to the kernel.
set "VICTORY_BUFFER_POOL=1"

rem ── Wide merge: shader-write-back on many threads ─────────────────────────
rem  630 pieces × 40 MB/frame were merged one-by-one on the submit thread.
rem  WIDE_MERGE=1 uses 8 threads (not with relay, which has its own landing
rem  threads — but staging benefit still applies on the CPU side).
set "VICTORY_WIDE_MERGE=1"

rem ── Card rehash runs: batch GPU re-hash passes ────────────────────────────
rem  Was 514 individual GPU passes/frame (one per range sent up). Runs merges
rem  contiguous ranges into one pass, saving 500+ per-pass GPU ring-flushes.
set "VICTORY_CARD_REHASH_RUNS=1"

rem ── Card buffers threshold (avoid 400+ small-buffer compare passes/frame) ─
set "VICTORY_CARD_BUFFERS_MIN_KB=1024"
set "VICTORY_CARD_ALL=0"

rem ── Disable trail logging (saves mutex writes on every GPU object op) ──────
set "VICTORY_TRAIL=0"

rem ── Diagnostics panel: press F3 in-game to see FPS / VRAM overlay ─────────
rem  Shows real rendered FPS, generated FPS, GPU busy %, VRAM usage.
rem  Remove or set to 0 once framegen is confirmed working.
set "VICTORY_PANEL=1"

rem ── Submission batch / join ────────────────────────────────────────────────
set "VICTORY_JOIN_PARTS=8"
set "VICTORY_JOIN_COPIES=1"
set "VICTORY_UPLOAD_AHEAD=1"

rem ── Logging (set to info to diagnose framegen startup, then back to warn) ──
rem  With info level, check the console output for:
rem    "FSR 3 frame generation: its context was made"  → framegen running ✓
rem    "FSR 3 frame generation stays off: it needs DLSS" → DLSS not init'd
rem    "DLSS and frame generation stay off"              → Streamline DLL failed
rem  Set back to warn for max FPS once confirmed working.
set "VICTORY_LOG=warn"
rem  Streamline SDK log folder (optional; creates files with NVIDIA's own log):
rem set "VICTORY_STREAMLINE_LOG=%LOCALAPPDATA%\VIctory\streamline-log"

"%runner%" run --execute --console series-s "%VICTORY_GAME_DIR%\game_scarlett_master.exe"
