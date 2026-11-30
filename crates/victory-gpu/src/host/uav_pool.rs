//! Pooled device-local scratch buffers (`UAV_SPARE`) for [`HostList`].
//!
//! Creating a committed `D3D12_HEAP_TYPE_DEFAULT` UAV buffer costs a synchronous
//! `CreateCommittedResource` (64 KiB minimum alignment), `MakeResident`, and
//! [`mapped`] copy-queue fence wait (`0.30-1.60 ms` per call). `HostList`
//! recycles its outgrown `indirect_args` on [`HostList::reset`] and its
//! `card_budget`, `indirect_args`, and `batch_args` buffers when dropped or
//! trimmed through [`UAV_SPARE`], keyed by exact `Width` in power-of-two
//! multiples of 64 KiB.
//!
//! Only buffers verified to be back in `D3D12_RESOURCE_STATE_COMMON` and past
//! every in-flight GPU submission ([`retire_uavs`]) enter [`UAV_SPARE`], and
//! only scratch consumers that overwrite their ranges before reading take from
//! it (`Host::uav_buffer` preserves zero-initialized semantics for `Shadow`).

use std::collections::VecDeque;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

use super::*;

/// Byte width of [`HostList::card_budget`]: 64 KiB matches D3D12 default-heap
/// placement alignment.
pub(super) const CARD_BUDGET_BYTES: u64 = 64 << 10;

/// Byte width of one [`HostList::batch_args`] buffer (`8 * 256 * 32 == 64 KiB`).
pub(super) const BATCH_ARGS_BYTES: u64 =
    (BATCHES as u64) * (crate::indirect::batch::JOBS as u64) * (crate::indirect::batch::SLOT as u64);

/// Maximum bytes kept in [`UAV_SPARE`] on >= 32+ GiB hosts.
const UAV_SPARE_MOST: u64 = 256 << 20;

/// Maximum bytes kept in [`UAV_SPARE`] when [`crate::residency::limited_host_ram`] is true.
const UAV_SPARE_LIMITED: u64 = 128 << 20;

/// Largest single scratch UAV buffer rounded to a power of two and cached.
const UAV_SPARE_MAX_ITEM: u64 = 16 << 20;

/// Warm floor retained under mild pressure or 10 s idle-watermark trims so
/// steady-state command list churn does not fall back to `mapped()` stalls.
const UAV_SPARE_WARM_FLOOR: u64 = 16 << 20;

static UAV_SPARE: Mutex<Spare<ID3D12Resource>> = Mutex::new(Spare::new());

type RetiredBatch = (u64, Vec<(ID3D12Resource, u64)>);
static RETIRED_UAVS: Mutex<VecDeque<RetiredBatch>> = Mutex::new(VecDeque::new());

/// `[hits, misses, kept_count, kept_bytes, trimmed_bytes]`.
pub(crate) static UAV_SPARE_STATS: [AtomicU64; 5] = [const { AtomicU64::new(0) }; 5];

#[cfg(test)]
static TEST_POOL_MODE: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(0);

/// Whether [`HostList`] shares device-local scratch UAV buffers through
/// [`UAV_SPARE`] (`VICTORY_UAV_POOL=0` disables pooling for A/B comparisons).
pub(super) fn uav_pool() -> bool {
    #[cfg(test)]
    match TEST_POOL_MODE.load(Ordering::Relaxed) {
        1 => return false,
        2 => return true,
        _ => {}
    }
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_UAV_POOL").is_none_or(|v| v != "0"))
}

pub(super) fn uav_spare_limit() -> u64 {
    if crate::residency::limited_host_ram() {
        UAV_SPARE_LIMITED
    } else {
        UAV_SPARE_MOST
    }
}

/// Rounds a scratch UAV request to a power-of-two multiple of 64 KiB up to
/// [`UAV_SPARE_MAX_ITEM`] (64 KiB multiples above that), keeping bucket counts
/// small while every buffer keeps `GetDesc().Width == requested_bucket_size`.
pub(super) fn uav_bucket_size(size: u64) -> u64 {
    let min = CARD_BUDGET_BYTES;
    let clamped = size.max(min);
    if clamped <= UAV_SPARE_MAX_ITEM {
        clamped
            .checked_next_power_of_two()
            .unwrap_or_else(|| clamped.next_multiple_of(min))
    } else {
        clamped.next_multiple_of(min)
    }
}

/// Takes a `COMMON`-state device-local UAV buffer of exact `size` bytes from
/// [`UAV_SPARE`], falling back to [`Host::uav_buffer`].
pub(super) fn take_uav(host: &Host, size: u64) -> Option<ID3D12Resource> {
    if uav_pool()
        && size <= UAV_SPARE_MAX_ITEM
        && let Some(buffer) = UAV_SPARE.lock().unwrap_or_else(|e| e.into_inner()).take(size)
    {
        UAV_SPARE_STATS[0].fetch_add(1, Ordering::Relaxed);
        UAV_SPARE_STATS[2].fetch_sub(1, Ordering::Relaxed);
        UAV_SPARE_STATS[3].fetch_sub(size, Ordering::Relaxed);
        return Some(buffer);
    }
    UAV_SPARE_STATS[1].fetch_add(1, Ordering::Relaxed);
    host.uav_buffer(size)
}

/// Returns `COMMON`-state UAV buffers whose GPU work has completed to
/// [`UAV_SPARE`], freeing any overflow past [`uav_spare_limit`] outside the lock.
pub(super) fn give_uavs(buffers: Vec<(ID3D12Resource, u64)>) {
    if buffers.is_empty() {
        return;
    }
    let pool_on = uav_pool();
    let limit = uav_spare_limit();
    let mut freed = Vec::new();
    {
        let mut spare = UAV_SPARE.lock().unwrap_or_else(|e| e.into_inner());
        for (buffer, size) in buffers {
            let rejected = if pool_on && size <= UAV_SPARE_MAX_ITEM {
                spare.give(buffer, size, limit)
            } else {
                Some(buffer)
            };
            match rejected {
                None => {
                    UAV_SPARE_STATS[2].fetch_add(1, Ordering::Relaxed);
                    UAV_SPARE_STATS[3].fetch_add(size, Ordering::Relaxed);
                }
                Some(buffer) => freed.push(buffer),
            }
        }
    }
    maybe_window_trim();
    drop(freed);
}

/// Returns `buffers` to [`UAV_SPARE`] once all currently started or queued GPU
/// submissions have completed, or immediately when none are in flight.
pub(super) fn retire_uavs(buffers: Vec<(ID3D12Resource, u64)>) {
    let started = STARTED.load(Ordering::Acquire) + crate::queue::queued();
    let finished = FINISHED.load(Ordering::Acquire);
    retire_uavs_at(buffers, started, finished);
}

fn retire_uavs_at(buffers: Vec<(ID3D12Resource, u64)>, started: u64, finished: u64) {
    if buffers.is_empty() {
        return;
    }
    if !uav_pool() {
        drop(buffers);
        return;
    }
    if started <= finished {
        give_uavs(buffers);
        return;
    }
    RETIRED_UAVS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .push_back((started, buffers));
}

/// Drains UAV batches whose in-flight submission fence `finished` has completed.
pub(super) fn drain_retired_uavs(finished: u64) {
    let ready: Vec<Vec<(ID3D12Resource, u64)>> = {
        let mut retired = RETIRED_UAVS.lock().unwrap_or_else(|e| e.into_inner());
        let n = retired.iter().take_while(|(at, _)| *at <= finished).count();
        if n == 0 {
            return;
        }
        retired.drain(..n).map(|(_, list)| list).collect()
    };
    for list in ready {
        give_uavs(list);
    }
}

fn high_vram_usage() -> (bool, bool) {
    let Some([budget, used, ..]) = host().and_then(|h| h.video_memory()) else {
        return (false, false);
    };
    if budget == 0 {
        return (false, false);
    }
    let pct = u128::from(used) * 100 / u128::from(budget);
    (pct >= 88, pct >= 95)
}

fn maybe_window_trim() {
    if allocator_trim().is_none() {
        return;
    }
    static LAST: AtomicU64 = AtomicU64::new(0);
    let now = now_ms();
    let last = LAST.load(Ordering::Relaxed);
    if now >= last + 10_000
        && LAST
            .compare_exchange(last, now, Ordering::Relaxed, Ordering::Relaxed)
            .is_ok()
    {
        let (vram_high, _) = high_vram_usage();
        let floor = if vram_high { 0 } else { UAV_SPARE_WARM_FLOOR };
        window_trim_uav_spare(floor);
    }
}

fn window_trim_uav_spare(floor: u64) {
    let trimmed = UAV_SPARE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .trim_above(floor);
    account_trimmed(trimmed);
}

/// Trims [`UAV_SPARE`] down to `max_bytes` immediately.
pub(super) fn trim_uav_spare_to(max_bytes: u64) {
    let trimmed = UAV_SPARE
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .trim_to(max_bytes);
    account_trimmed(trimmed);
}

/// Called when host memory is pressured (`trim_spare_chunks`).
pub(super) fn trim_uav_spare_pressure() {
    let keep = keep_freed() && !crate::residency::limited_host_ram();
    let floor = if crate::residency::critical_commit() || !keep {
        0
    } else {
        UAV_SPARE_WARM_FLOOR
    };
    trim_uav_spare_to(floor);
}

/// Once-per-second sweep hook (`Host::sweep`): trims on VRAM or host pressure
/// and advances the 10-second idle-watermark window when `allocator_trim` is on.
pub(super) fn sweep_uav_spare() {
    let keep = keep_freed() && !crate::residency::limited_host_ram();
    let (vram_high, vram_critical) = high_vram_usage();
    if crate::residency::critical_commit() || vram_critical || (crate::residency::pressured() && !keep) {
        trim_uav_spare_to(0);
    } else if crate::residency::pressured() || vram_high {
        trim_uav_spare_to(UAV_SPARE_WARM_FLOOR);
    } else {
        maybe_window_trim();
    }
}

fn account_trimmed(trimmed: Vec<(ID3D12Resource, u64)>) {
    if trimmed.is_empty() {
        return;
    }
    let count = trimmed.len() as u64;
    let bytes: u64 = trimmed.iter().map(|(_, s)| *s).sum();
    UAV_SPARE_STATS[2].fetch_sub(count, Ordering::Relaxed);
    UAV_SPARE_STATS[3].fetch_sub(bytes, Ordering::Relaxed);
    UAV_SPARE_STATS[4].fetch_add(bytes, Ordering::Relaxed);
    drop(trimmed);
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Instant;

    static SERIAL: Mutex<()> = Mutex::new(());

    struct PoolModeGuard(u8);

    impl PoolModeGuard {
        fn set(mode: u8) -> Self {
            let prev = TEST_POOL_MODE.swap(mode, Ordering::SeqCst);
            Self(prev)
        }
    }

    impl Drop for PoolModeGuard {
        fn drop(&mut self) {
            TEST_POOL_MODE.store(self.0, Ordering::SeqCst);
        }
    }

    fn clear_pool_for_test() {
        trim_uav_spare_to(0);
        for v in &UAV_SPARE_STATS {
            v.store(0, Ordering::SeqCst);
        }
    }

    #[test]
    fn bucket_sizes_are_exact_power_of_two_multiples_up_to_cap() {
        assert_eq!(uav_bucket_size(0), 64 << 10);
        assert_eq!(uav_bucket_size(256), 64 << 10);
        assert_eq!(uav_bucket_size(64 << 10), 64 << 10);
        assert_eq!(uav_bucket_size((64 << 10) + 1), 128 << 10);
        assert_eq!(uav_bucket_size(192 << 10), 256 << 10);
        assert_eq!(uav_bucket_size(16 << 20), 16 << 20);
        assert_eq!(uav_bucket_size((16 << 20) + 1), (16 << 20) + (64 << 10));
        assert_eq!(CARD_BUDGET_BYTES, 64 << 10);
        assert_eq!(BATCH_ARGS_BYTES, 64 << 10);
    }

    #[test]
    fn trim_above_and_trim_to_preserve_warm_floor_and_evict_oldest() {
        let mut spare: Spare<u32> = Spare::new();
        for id in 1..=6 {
            assert_eq!(spare.give(id, 8 << 20, 256 << 20), None);
        }
        assert_eq!(spare.bytes, 48 << 20);
        assert!(spare.trim_above(16 << 20).is_empty());
        assert_eq!(spare.low, 48 << 20);

        let evicted = spare.trim_above(16 << 20);
        assert_eq!(evicted.iter().map(|(id, _)| *id).collect::<Vec<_>>(), vec![1, 2, 3, 4]);
        assert_eq!(spare.bytes, 16 << 20);

        let rest = spare.trim_to(0);
        assert_eq!(rest.iter().map(|(id, _)| *id).collect::<Vec<_>>(), vec![5, 6]);
        assert_eq!(spare.bytes, 0);
    }

    fn spare_has(raw: usize, size: u64) -> bool {
        UAV_SPARE
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .kept
            .iter()
            .any(|(b, s)| b.as_raw() as usize == raw && *s == size)
    }

    fn wait_submissions_idle() {
        let start = Instant::now();
        while STARTED.load(Ordering::Acquire) + crate::queue::queued() > FINISHED.load(Ordering::Acquire)
            && start.elapsed().as_millis() < 500
        {
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
    }

    #[test]
    fn host_list_uav_pool_lifecycle_and_retirement() {
        let _guard = SERIAL.lock().unwrap_or_else(|e| e.into_inner());
        let Some(host) = host() else {
            return;
        };
        clear_pool_for_test();
        let _mode = PoolModeGuard::set(2);
        let _ = host.log_messages();

        let ind2m_raw = {
            let list = host.new_list().expect("new_list");
            let _budget_gpu = list.budget().expect("budget with card_budget");
            let card_ref = list.card_budget.get().and_then(|c| c.as_ref()).expect("card_budget");
            assert_eq!(unsafe { card_ref.GetDesc() }.Width, 64 << 10);

            let ind1m = list.indirect_scratch(700 << 10).expect("indirect 1 MiB");
            assert_eq!(unsafe { ind1m.GetDesc() }.Width, 1 << 20);
            let ind2m = list.indirect_scratch((1 << 20) + 4096).expect("indirect 2 MiB");
            assert_eq!(unsafe { ind2m.GetDesc() }.Width, 2 << 20);

            let (batch_buf, batch_off, batch_state) = list.batch_place().expect("batch_place");
            assert_eq!(batch_off, 0);
            assert_eq!(batch_state, D3D12_RESOURCE_STATE_COMMON);
            assert_eq!(unsafe { batch_buf.GetDesc() }.Width, 64 << 10);

            list.close();
            host.execute(&[&list]);
            assert_eq!(host.log_messages(), None);

            let raw = ind2m.as_raw() as usize;
            drop((ind1m, ind2m, batch_buf));
            wait_submissions_idle();
            list.reset();
            assert!(!spare_has(raw, 2 << 20));

            wait_submissions_idle();
            drop(list);
            assert!(spare_has(raw, 2 << 20));
            raw
        };

        let hits_before = UAV_SPARE_STATS[0].load(Ordering::Relaxed);
        {
            let list2 = host.new_list().expect("new_list 2");
            let _ = list2.budget().expect("budget 2");
            let ind2 = list2.indirect_scratch((1 << 20) + 4096).expect("indirect 2 MiB reuse");
            assert_eq!(unsafe { ind2.GetDesc() }.Width, 2 << 20);
            assert_eq!(ind2.as_raw() as usize, ind2m_raw);
        }
        assert!(UAV_SPARE_STATS[0].load(Ordering::Relaxed) >= hits_before + 2);
        clear_pool_for_test();
    }
}
