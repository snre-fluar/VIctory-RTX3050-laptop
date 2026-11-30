# VIctory-RTX3050-4gb

An NVIDIA 4 GB VRAM / 16 GB RAM laptop-tuned fork of [VIctory](https://github.com/Marvisak/VIctory), a compatibility layer that runs an Xbox Series S title natively on Windows from files the user supplies.

**This repository contains no game files, code or assets.** You need your own copy of the game. It is not affiliated with or endorsed by the game's developer or publisher.

## Requirements

| Component | Minimum |
|---|---|
| OS | Windows 10/11 x64 |
| CPU | AVX2, e.g. Intel 10th-gen / AMD Zen 2 or newer |
| GPU | NVIDIA RTX 30-series laptop (SM 6.6, mesh shaders, DirectX 12 Ultimate) |
| VRAM | 4 GB (RTX 3050 Laptop reference target) |
| RAM | 16 GB |
| Toolchain | Rust (pinned in `rust-toolchain.toml`) + MSVC C++ build tools + Windows SDK |

> **Note:** A desktop RTX 3050/3060 with 8 GB VRAM will perform significantly better than the 4 GB laptop variant used as the tuning target here.

## How to run it

### Build

```powershell
git clone https://github.com/snre-fluar/VIctory-RTX3050-laptop.git
cd VIctory-RTX-3050-laptop
cargo build --locked --release --bin victory

# Optional diagnostics build:
cargo build --locked --profile diag --bin victory --features diagnostics
```

### Launch

Using the FrameGen launcher (recommended for laptop — sets all optimised env vars automatically):

```powershell
.\PLAY_FRAMEGEN_LAPTOP.cmd
```

Using the NVIDIA laptop PowerShell launcher (auto-detects `<= 6 GB` VRAM and `<= 20 GB` RAM):

```powershell
.\scripts\play-nvidia.ps1 -Exe "D:\Games\MyDump\game_scarlett_master.exe"


Optional overrides on `scripts\play-nvidia.ps1`:
- `-RenderScale '0.67'` (720p internal) or `'1.0'` (1080p) for sharper shadows at lower FPS (default on 4 GB VRAM: `'0.5'`).
- On a 4–6 GB RTX laptop, the default enables DLSS Super Resolution plus AMD FSR 3 frame generation at 2×. The launcher downloads the vendor runtime DLLs on first use. This can substantially increase **displayed** FPS, but does not increase simulation/input FPS and may add interpolation artifacts; use `-NoFrameGeneration` (or `-OwnUpscaler`) to disable it.
- `-Build diag` to launch `target\diag\victory.exe`.
- `-RayTracing` to keep ray-tracing passes enabled (disabled by default via `scripts\rt_off_hashes.txt` and `VICTORY_BVH_MISS=1`).'


## Verified Status (RTX 3050 Laptop 4 GB VRAM, 16 GB RAM)

| Scene | Rendered FPS | Presented FPS (2× FrameGen) |
|---|---|---|
| Menus / loading screens | ~30 fps | ~30 fps (FrameGen inactive) |
| In-game world | **~7–10 fps** | **~15–20 fps** |

**GPU frame time breakdown (in-game):**

- `preparing` (CPU record + submit): 47–68 ms
- `on the GPU` (render): 39–100 ms  ← primary bottleneck (4 GB RTX 3050 at 100% utilization)
- `copying back` (texture streaming): 17–25 ms

The GPU is the hard bottleneck. DLSS Ultra-Performance + 2× FSR 3 FrameGen provide the largest net improvement to displayed frame rate on this hardware.

---

## License

GPL-3.0-or-later, as VIctory. See [LICENSE](LICENSE); the one file that is not
covered is named in [docs/asset-policy.md](docs/asset-policy.md).
