# VIctory-RTX3050-4GB

An NVIDIA RTX 3050 Laptop (4 GB VRAM / 16 GB RAM) optimized fork of [VIctory](https://github.com/Marvisak/VIctory) — a compatibility layer designed to run an Xbox Series S title natively on Windows using game files supplied by the user.

This fork focuses on low-VRAM optimization, laptop GPU performance, memory management, and frame generation for systems with limited hardware resources.

> **Important:** This repository does not contain, distribute, or include any game files, copyrighted code, or game assets. You must supply your own legally obtained copy of the game. This project is not affiliated with, endorsed by, or sponsored by the game's developer or publisher.

## Requirements

| Component | Minimum / Target |
|:---|:---|
| Operating System | Windows 10/11 (64-bit) |
| CPU | AVX2 support (Intel 10th Gen / AMD Zen 2 or newer) |
| GPU | NVIDIA RTX 30-series Laptop GPU |
| GPU Features | SM 6.6, Mesh Shaders, DirectX 12 Ultimate |
| VRAM | 4 GB |
| System RAM | 16 GB |
| Build Toolchain | Rust (pinned via `rust-toolchain.toml`), MSVC C++ Build Tools, Windows SDK |

**Hardware note:** The primary optimization target is the 4 GB RTX 3050 Laptop GPU. Desktop RTX 3050/3060 variants with 8 GB VRAM or more are expected to have substantially more memory headroom and potentially better performance.

## Getting Started

### 1. Clone the repository

```powershell
git clone https://github.com/snre-fluar/VIctory-RTX3050-laptop.git
cd VIctory-RTX3050-laptop
```

### 2. Build

Build the optimized release executable:

```powershell
cargo build --locked --release --bin victory
```

Alternatively, build with diagnostic features enabled:

```powershell
cargo build --locked --profile diag --bin victory --features diagnostics
```

The resulting executable will be located at:

```text
target\release\victory.exe
```

## Launching the Game

There are two supported launch methods.

### Option 1: Frame Generation Launcher (Recommended)

For RTX 3050 Laptop systems, use the dedicated launcher:

```powershell
.\PLAY_FRAMEGEN_LAPTOP.cmd
```

This launcher automatically configures the optimized environment variables and frame-generation settings.

### Option 2: NVIDIA Laptop PowerShell Launcher

Alternatively, launch the game using:

```powershell
.\scripts\play-nvidia.ps1 -Exe "D:\Games\MyDump\game_scarlett_master.exe"
```

The launcher automatically detects systems with:

- 6 GB VRAM or less.
- 20 GB system RAM or less.

It then applies the corresponding low-memory configuration.

## Performance Configuration

The NVIDIA launcher supports several optional parameters for additional control over rendering and performance.

### Render Scale

Control the internal rendering resolution:

```powershell
# Lower GPU load (720p internal rendering)
.\scripts\play-nvidia.ps1 -Exe "D:\Games\MyDump\game_scarlett_master.exe" -RenderScale "0.67"

# Higher image quality (1080p internal rendering)
.\scripts\play-nvidia.ps1 -Exe "D:\Games\MyDump\game_scarlett_master.exe" -RenderScale "1.0"
```

The default render scale for 4 GB VRAM systems is `0.5`, prioritizing GPU memory and rendering performance over image quality.

### Upscaling and Frame Generation

On supported systems with 4–6 GB VRAM, the default configuration enables:

- NVIDIA DLSS Super Resolution.
- AMD FSR 3 Frame Generation at 2×.

The launcher downloads the required vendor runtime DLLs on first use.

**Important:** Frame Generation increases the displayed frame rate through interpolation. It does not increase the underlying simulation or input-processing frame rate and may introduce visual artifacts or additional latency.

To disable frame generation:

```powershell
-NoFrameGeneration
```

To disable the launcher's upscaler configuration:

```powershell
-OwnUpscaler
```

### Additional Options

| Parameter | Description |
|:---|:---|
| `-RenderScale` | Manually configure internal rendering resolution. |
| `-NoFrameGeneration` | Disable frame generation. |
| `-OwnUpscaler` | Disable the launcher's upscaler configuration. |
| `-Build diag` | Launch the diagnostic build from `target\diag\victory.exe`. |
| `-RayTracing` | Keep ray-tracing passes enabled. |

Ray tracing is disabled by default through `scripts/rt_off_hashes.txt` and `VICTORY_BVH_MISS=1` to reduce GPU overhead.

## Verified Performance

**Test configuration:**

- GPU: NVIDIA RTX 3050 Laptop GPU (4 GB VRAM).
- System RAM: 16 GB.
- Platform: Windows.
- Target: Xbox Series S title running through VIctory.

### Observed Performance

| Scenario | Rendered FPS | Presented FPS (2× Frame Generation) |
|:---|---:|---:|
| Menus / Loading Screens | ~30 FPS | ~30 FPS (Frame Generation inactive) |
| In-game World | ~7–10 FPS | ~15–20 FPS |

*Results are based on the tested configuration and may vary depending on the scene, GPU utilization, background processes, and thermal conditions.*

### GPU Frame-Time Breakdown

Observed in-game frame-time measurements:

| Component | Frame Time |
|:---|---:|
| CPU Preparation (Record + Submit) | 47–68 ms |
| GPU Rendering | 39–100 ms |
| Texture Copying / Streaming | 17–25 ms |

**Primary Bottleneck: GPU Rendering**

The RTX 3050 Laptop GPU reaches approximately 100% utilization during gameplay. GPU rendering is currently the primary performance limitation, with texture streaming and memory pressure contributing additional overhead.

DLSS Ultra Performance combined with 2× FSR 3 Frame Generation provides the largest observed improvement in displayed frame rate on the tested hardware.

However, the underlying rendering performance remains limited by the GPU.

## Known Limitations

- Performance is heavily GPU-bound on 4 GB VRAM hardware.
- In-game performance is significantly lower than menu and loading-screen performance.
- Frame Generation improves displayed FPS, not actual simulation FPS.
- Upscaling can reduce image clarity and introduce visual artifacts.
- Ray tracing is disabled by default for performance reasons.
- Texture streaming remains an area for further optimization.

This is an experimental, actively developed fork. Performance, compatibility, and visual quality may change between builds.

## License

This project is licensed under **GPL-3.0-or-later**, following the original VIctory project.

See [LICENSE](LICENSE) for the full license text.

The only file excluded from the general licensing coverage is identified in [docs/asset-policy.md](docs/asset-policy.md).