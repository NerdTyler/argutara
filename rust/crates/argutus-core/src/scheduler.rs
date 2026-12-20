//! Deterministic scheduled-tick system: node timers, a budgeted fluid
//! queue, and ABM-lite random ticks.
//!
//! Design rules:
//! - No closures are stored. [`Scheduler::tick`] *returns* [`DueEvent`]s and
//!   the caller dispatches them (match on the variant, look the `tag` /
//!   `kind` / `block` id up in its own registry). That keeps the whole
//!   scheduler serializable and replay-deterministic: same seed + same
//!   sequence of calls = same events, on every machine. All ordering is by
//!   explicit keys over `BTreeMap`s; nothing iterates a hash map.
//! - Every lane has a hard per-tick budget. Backlog is never dropped and
//!   never bursts: it stays due and drains over following ticks.
//! - Catch-up is capped. After a save/load or a chunk unload/reload, a huge
//!   tick gap does not replay history: [`Scheduler::catch_up_to`] processes
//!   at most `max_catchup_ticks` ticks, one-shot timers/fluid fire once
//!   (subject to budget), and repeating timers / random-tick rules coalesce
//!   every interval missed before the processed window into one firing,
//!   re-arming on their original phase boundary (normal cadence then
//!   resumes inside the window).
//! - Ambient random ticks are not "work" for [`Scheduler::is_settled`]:
//!   settled means no node timers and no fluid cells are pending, so a
//!   settled world costs one empty `tick()` call and nothing else.
//!
//! Lane order inside one tick is fixed: node timers, then fluid, then
//! random ticks. Within a lane: node timers by `(due_tick, seq)`, fluid by
//! `(distance to focus, due_tick, seq)`, random ticks by `(rule, pos)`
//! after budget selection.
//!
//! Standalone: no dependencies, no `crate::` references, compiles under
//! `rustc --test scheduler.rs` (default edition) as well as as a module.
//!
//! ```ignore
//! let mut sched = Scheduler::default();
//! sched.schedule_node(Pos::new(1, 64, 1), 20, TAG_FURNACE);
//! sched.enqueue_fluid(Pos::new(2, 64, 1), KIND_WATER, 5);
//! let report = sched.tick();
//! for event in &report.events { /* dispatch */ }
//! ```

use std::collections::{BTreeMap, BTreeSet};
use std::fmt;

/// Absolute tick number. The clock only moves forward and saturates.
pub type Tick = u64;
/// Caller-defined node-timer tag (registry/palette id of the behaviour).
pub type Tag = u32;
/// Caller-defined block id (palette id) for random-tick rules/tracking.
pub type BlockId = u32;
/// Caller-defined fluid kind id (palette id).
pub type FluidKind = u32;

/// Chunk column width used by [`Scheduler::extract_chunk`].
pub const CHUNK_COLUMN_SIZE: i32 = 16;

pub const DEFAULT_NODE_BUDGET: usize = 1024;
pub const DEFAULT_FLUID_BUDGET: usize = 512;
pub const DEFAULT_RANDOM_BUDGET: usize = 128;
pub const DEFAULT_MAX_CATCHUP_TICKS: u64 = 600;
pub const DEFAULT_SEED: u64 = 0xA262_7574_7573_0001; // "Argutus" + 1

// ---------------------------------------------------------------------------
// Positions and ids
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Pos {
    pub x: i32,
    pub y: i32,
    pub z: i32,
}

impl Pos {
    pub const ORIGIN: Pos = Pos { x: 0, y: 0, z: 0 };

    pub fn new(x: i32, y: i32, z: i32) -> Self {
        Pos { x, y, z }
    }

    /// Manhattan distance (the fluid-priority metric). `i64` math, so
    /// extreme coordinates cannot overflow.
    pub fn manhattan(self, other: Pos) -> u64 {
        let dx = (self.x as i64 - other.x as i64).abs();
        let dy = (self.y as i64 - other.y as i64).abs();
        let dz = (self.z as i64 - other.z as i64).abs();
        (dx + dy + dz) as u64
    }

    /// Chunk column `(cx, cz)` containing this position (y is ignored).
    pub fn chunk_column(self) -> (i32, i32) {
        (
            self.x.div_euclid(CHUNK_COLUMN_SIZE),
            self.z.div_euclid(CHUNK_COLUMN_SIZE),
        )
    }
}

impl fmt::Display for Pos {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "({}, {}, {})", self.x, self.y, self.z)
    }
}

/// Monotonic, never reused within a scheduler (survives save/load).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct TimerId(pub u64);

/// Monotonic, never reused within a scheduler (survives save/load).
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct RuleId(pub u64);

// ---------------------------------------------------------------------------
// Config and errors
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SchedulerConfig {
    /// Hard cap on node-timer events emitted per tick. `0` pauses the lane
    /// (timers stay due); it does not mean "unlimited".
    pub node_budget_per_tick: usize,
    /// Hard cap on fluid events emitted per tick. `0` pauses the lane.
    pub fluid_budget_per_tick: usize,
    /// Hard cap on random-tick events emitted per tick, across all rules.
    pub random_budget_per_tick: usize,
    /// Most ticks [`Scheduler::catch_up_to`] will actually process for one
    /// jump; any larger gap is skipped (coalesced), never replayed.
    /// Must be at least 1.
    pub max_catchup_ticks: u64,
    /// Seed for the deterministic random-tick RNG. The live RNG state is
    /// what gets serialized; the seed only matters at construction.
    pub seed: u64,
}

impl Default for SchedulerConfig {
    fn default() -> Self {
        SchedulerConfig {
            node_budget_per_tick: DEFAULT_NODE_BUDGET,
            fluid_budget_per_tick: DEFAULT_FLUID_BUDGET,
            random_budget_per_tick: DEFAULT_RANDOM_BUDGET,
            max_catchup_ticks: DEFAULT_MAX_CATCHUP_TICKS,
            seed: DEFAULT_SEED,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SchedulerError {
    InvalidConfig(String),
    InvalidRule(String),
    /// Text-format parse failure; `line` is 1-based.
    Parse { line: usize, message: String },
    /// Binary-format parse failure.
    Binary(String),
}

impl fmt::Display for SchedulerError {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self {
            SchedulerError::InvalidConfig(m) => write!(f, "invalid scheduler config: {}", m),
            SchedulerError::InvalidRule(m) => write!(f, "invalid random-tick rule: {}", m),
            SchedulerError::Parse { line, message } => {
                write!(f, "scheduler text parse error at line {}: {}", line, message)
            }
            SchedulerError::Binary(m) => write!(f, "scheduler binary parse error: {}", m),
        }
    }
}
impl std::error::Error for SchedulerError {}

// ---------------------------------------------------------------------------
// Events and reports (the "callbacks": returned, never stored)
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DueEvent {
    NodeTimer {
        timer: TimerId,
        pos: Pos,
        tag: Tag,
        due_tick: Tick,
        fired_tick: Tick,
        /// `Some(interval)` if this is a repeating timer (already re-armed
        /// for a future tick before this event was returned).
        interval: Option<u64>,
    },
    Fluid {
        pos: Pos,
        kind: FluidKind,
        due_tick: Tick,
        fired_tick: Tick,
        /// Manhattan distance to the fluid focus at drain time.
        distance: u64,
    },
    RandomTick {
        rule: RuleId,
        pos: Pos,
        block: BlockId,
        due_tick: Tick,
        fired_tick: Tick,
    },
}

impl DueEvent {
    pub fn pos(&self) -> Pos {
        match *self {
            DueEvent::NodeTimer { pos, .. } => pos,
            DueEvent::Fluid { pos, .. } => pos,
            DueEvent::RandomTick { pos, .. } => pos,
        }
    }

    pub fn due_tick(&self) -> Tick {
        match *self {
            DueEvent::NodeTimer { due_tick, .. } => due_tick,
            DueEvent::Fluid { due_tick, .. } => due_tick,
            DueEvent::RandomTick { due_tick, .. } => due_tick,
        }
    }

    pub fn fired_tick(&self) -> Tick {
        match *self {
            DueEvent::NodeTimer { fired_tick, .. } => fired_tick,
            DueEvent::Fluid { fired_tick, .. } => fired_tick,
            DueEvent::RandomTick { fired_tick, .. } => fired_tick,
        }
    }

    /// How late this firing is (`0` = on time). After a capped catch-up
    /// this can be large; the cap limits *work*, not reported lateness.
    pub fn late_by(&self) -> u64 {
        self.fired_tick().saturating_sub(self.due_tick())
    }
}

/// Result of one [`Scheduler::tick`] / [`Scheduler::poll_due`] drain.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TickReport {
    /// Clock value the events were drained at.
    pub tick: Tick,
    pub events: Vec<DueEvent>,
    pub node_fired: usize,
    pub fluid_fired: usize,
    pub random_fired: usize,
    /// Due-but-not-emitted counts after this drain (budget backlog).
    pub node_backlog: usize,
    pub fluid_backlog: usize,
    /// Random-tick rules still due after this drain (budget-deferred).
    pub random_rules_backlog: usize,
}

impl TickReport {
    pub fn is_empty(&self) -> bool {
        self.events.is_empty()
    }
    pub fn len(&self) -> usize {
        self.events.len()
    }
}

/// Result of [`Scheduler::catch_up_to`] / [`Scheduler::advance_to`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CatchUpReport {
    pub from_tick: Tick,
    pub to_tick: Tick,
    /// Ticks jumped over without processing (gap beyond the catch-up cap).
    pub skipped_ticks: u64,
    /// One report per processed tick, oldest first.
    pub reports: Vec<TickReport>,
}

impl CatchUpReport {
    pub fn processed_ticks(&self) -> usize {
        self.reports.len()
    }
    pub fn total_events(&self) -> usize {
        self.reports.iter().map(|r| r.events.len()).sum()
    }
    pub fn events(&self) -> impl Iterator<Item = &DueEvent> {
        self.reports.iter().flat_map(|r| r.events.iter())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct PendingCounts {
    pub node_timers: usize,
    pub fluid_cells: usize,
    pub tracked_blocks: usize,
    pub random_rules: usize,
}

/// Outcome of [`Scheduler::enqueue_fluid`]: the queue deduplicates by
/// `(pos, kind)`, keeping the earliest due tick.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EnqueueOutcome {
    Inserted { due_tick: Tick },
    Merged { previous_due: Tick, due_tick: Tick },
}

impl EnqueueOutcome {
    pub fn was_inserted(&self) -> bool {
        matches!(self, EnqueueOutcome::Inserted { .. })
    }
    pub fn due_tick(&self) -> Tick {
        match *self {
            EnqueueOutcome::Inserted { due_tick } => due_tick,
            EnqueueOutcome::Merged { due_tick, .. } => due_tick,
        }
    }
}

/// What a [`Scheduler::merge`] (chunk reload / save merge) actually did.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct MergeReport {
    pub node_added: usize,
    pub fluid_added: usize,
    pub fluid_merged: usize,
    pub tracked_added: usize,
    pub rules_added: usize,
    /// Entries that collided with existing state and lost (existing active
    /// state wins; a colliding timer id is re-minted, not dropped, and is
    /// not counted here).
    pub conflicts: usize,
    /// Incoming node/fluid entries already overdue at merge time. They fire
    /// on the next drains, bounded by the per-tick budgets.
    pub overdue_node: usize,
    pub overdue_fluid: usize,
}

/// Read-only view of a pending node timer.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NodeTimer {
    pub id: TimerId,
    pub pos: Pos,
    pub tag: Tag,
    pub due_tick: Tick,
    /// `None` = one-shot, `Some(n)` = repeats every `n` ticks.
    pub interval: Option<u64>,
}

/// Read-only view of a pending fluid cell.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FluidCell {
    pub pos: Pos,
    pub kind: FluidKind,
    pub due_tick: Tick,
}

/// An ABM-lite random-tick rule: every `interval_ticks`, each tracked
/// position holding `block` rolls `chance_numer / chance_denom`; passing
/// positions emit events up to the shared per-tick random budget (selected
/// deterministically at random when more pass than the budget allows, so
/// low coordinates are not systematically favoured).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RandomRule {
    pub id: RuleId,
    pub block: BlockId,
    pub interval_ticks: u64,
    pub chance_numer: u32,
    pub chance_denom: u32,
    pub next_due: Tick,
}

// ---------------------------------------------------------------------------
// Internal entries
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy)]
struct NodeEntry {
    pos: Pos,
    tag: Tag,
    due: Tick,
    seq: u64,
    interval: Option<u64>,
}

#[derive(Debug, Clone, Copy)]
struct FluidEntry {
    due: Tick,
    seq: u64,
}

/// SplitMix64: tiny, fast, fully deterministic across platforms.
#[derive(Debug, Clone, Copy)]
struct Rng(u64);

impl Rng {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    /// Uniform-ish value in `0..n` (multiply-shift; `n` must be > 0).
    fn next_below(&mut self, n: u64) -> u64 {
        debug_assert!(n > 0);
        ((self.next_u64() as u128 * n as u128) >> 64) as u64
    }
}

// ---------------------------------------------------------------------------
// Scheduler
// ---------------------------------------------------------------------------

#[derive(Debug, Clone)]
pub struct Scheduler {
    config: SchedulerConfig,
    now: Tick,
    rng: Rng,
    focus: Pos,
    next_timer_id: u64,
    next_rule_id: u64,
    next_seq: u64,
    // Per-tick budget consumption, so tick()+poll_due() in the same tick
    // cannot double-spend a lane's budget. Reset when the clock moves.
    budget_tick: Tick,
    node_used: usize,
    fluid_used: usize,
    random_used: usize,
    node_timers: BTreeMap<TimerId, NodeEntry>,
    node_index: BTreeMap<(Pos, Tag), TimerId>,
    fluid: BTreeMap<(Pos, FluidKind), FluidEntry>,
    tracked: BTreeMap<Pos, BlockId>,
    tracked_by_block: BTreeMap<BlockId, BTreeSet<Pos>>,
    rules: BTreeMap<RuleId, RandomRule>,
}

impl Default for Scheduler {
    fn default() -> Self {
        Scheduler::new(SchedulerConfig::default())
    }
}

impl Scheduler {
    /// Panics on an invalid config (only `max_catchup_ticks == 0` is
    /// invalid); use [`Scheduler::try_new`] to handle it as an error.
    pub fn new(config: SchedulerConfig) -> Self {
        Scheduler::try_new(config).expect("invalid scheduler config")
    }

    pub fn try_new(config: SchedulerConfig) -> Result<Self, SchedulerError> {
        if config.max_catchup_ticks == 0 {
            return Err(SchedulerError::InvalidConfig(
                "max_catchup_ticks must be at least 1".to_string(),
            ));
        }
        Ok(Scheduler {
            rng: Rng(config.seed),
            config,
            now: 0,
            focus: Pos::ORIGIN,
            next_timer_id: 1,
            next_rule_id: 1,
            next_seq: 1,
            budget_tick: 0,
            node_used: 0,
            fluid_used: 0,
            random_used: 0,
            node_timers: BTreeMap::new(),
            node_index: BTreeMap::new(),
            fluid: BTreeMap::new(),
            tracked: BTreeMap::new(),
            tracked_by_block: BTreeMap::new(),
            rules: BTreeMap::new(),
        })
    }

    pub fn config(&self) -> SchedulerConfig {
        self.config
    }

    /// Replace budgets/catch-up cap live (seed is ignored after
    /// construction). Budget already spent this tick still counts.
    pub fn set_config(&mut self, config: SchedulerConfig) -> Result<(), SchedulerError> {
        if config.max_catchup_ticks == 0 {
            return Err(SchedulerError::InvalidConfig(
                "max_catchup_ticks must be at least 1".to_string(),
            ));
        }
        self.config = config;
        Ok(())
    }

    pub fn now(&self) -> Tick {
        self.now
    }

    // -- fluid focus -------------------------------------------------------

    pub fn focus(&self) -> Pos {
        self.focus
    }

    /// Centre of fluid priority: among due fluid cells, nearest to the
    /// focus drains first. Distances are computed at drain time, so moving
    /// the focus re-prioritises the existing backlog (call it when the
    /// player moves; it is O(1)).
    pub fn set_focus(&mut self, focus: Pos) {
        self.focus = focus;
    }

    // -- node timers -------------------------------------------------------

    /// One-shot timer at `pos` firing `delay_ticks` from now. There is at
    /// most one timer per `(pos, tag)`: scheduling again replaces the old
    /// one (its id stops resolving). `delay_ticks == 0` means due now and
    /// fires on the next [`Scheduler::poll_due`] or [`Scheduler::tick`].
    pub fn schedule_node(&mut self, pos: Pos, delay_ticks: u64, tag: Tag) -> TimerId {
        let due = self.now.saturating_add(delay_ticks);
        self.insert_node(pos, tag, due, None)
    }

    /// One-shot timer at an absolute tick (past ticks fire next drain).
    pub fn schedule_node_at(&mut self, pos: Pos, due_tick: Tick, tag: Tag) -> TimerId {
        self.insert_node(pos, tag, due_tick, None)
    }

    /// Repeating timer: first firing after `interval_ticks`, then every
    /// `interval_ticks`. Missed intervals coalesce into one firing; the
    /// timer re-arms to the first interval boundary strictly after now.
    pub fn schedule_repeating_node(
        &mut self,
        pos: Pos,
        interval_ticks: u64,
        tag: Tag,
    ) -> Result<TimerId, SchedulerError> {
        if interval_ticks == 0 {
            return Err(SchedulerError::InvalidRule(
                "repeating node timer interval must be at least 1".to_string(),
            ));
        }
        let due = self.now.saturating_add(interval_ticks);
        Ok(self.insert_node(pos, tag, due, Some(interval_ticks)))
    }

    fn insert_node(&mut self, pos: Pos, tag: Tag, due: Tick, interval: Option<u64>) -> TimerId {
        if let Some(old) = self.node_index.remove(&(pos, tag)) {
            self.node_timers.remove(&old);
        }
        let id = TimerId(self.next_timer_id);
        self.next_timer_id = self.next_timer_id.saturating_add(1);
        let seq = self.alloc_seq();
        self.node_timers.insert(
            id,
            NodeEntry {
                pos,
                tag,
                due,
                seq,
                interval,
            },
        );
        self.node_index.insert((pos, tag), id);
        id
    }

    pub fn peek_node(&self, pos: Pos, tag: Tag) -> Option<NodeTimer> {
        let id = self.node_index.get(&(pos, tag))?;
        self.node_timers.get(id).map(|e| NodeTimer {
            id: *id,
            pos: e.pos,
            tag: e.tag,
            due_tick: e.due,
            interval: e.interval,
        })
    }

    /// Ticks until the `(pos, tag)` timer fires (`0` = due now/overdue).
    pub fn node_time_remaining(&self, pos: Pos, tag: Tag) -> Option<u64> {
        self.peek_node(pos, tag)
            .map(|t| t.due_tick.saturating_sub(self.now))
    }

    pub fn cancel_timer(&mut self, id: TimerId) -> bool {
        match self.node_timers.remove(&id) {
            Some(entry) => {
                self.node_index.remove(&(entry.pos, entry.tag));
                true
            }
            None => false,
        }
    }

    pub fn cancel_node(&mut self, pos: Pos, tag: Tag) -> bool {
        match self.node_index.get(&(pos, tag)).copied() {
            Some(id) => self.cancel_timer(id),
            None => false,
        }
    }

    /// Move a timer to `delay_ticks` from now, keeping its id and
    /// one-shot/repeating nature. A rescheduled timer queues behind other
    /// timers due the same tick (fresh sequence number).
    pub fn reschedule_timer(&mut self, id: TimerId, delay_ticks: u64) -> bool {
        let due = self.now.saturating_add(delay_ticks);
        self.reschedule_timer_at(id, due)
    }

    pub fn reschedule_timer_at(&mut self, id: TimerId, due_tick: Tick) -> bool {
        if !self.node_timers.contains_key(&id) {
            return false;
        }
        let seq = self.alloc_seq();
        if let Some(entry) = self.node_timers.get_mut(&id) {
            entry.due = due_tick;
            entry.seq = seq;
        }
        true
    }

    pub fn reschedule_node(&mut self, pos: Pos, tag: Tag, delay_ticks: u64) -> bool {
        match self.node_index.get(&(pos, tag)).copied() {
            Some(id) => self.reschedule_timer(id, delay_ticks),
            None => false,
        }
    }

    // -- fluid queue -------------------------------------------------------

    /// Queue a fluid cell to be processed `delay_ticks` from now.
    /// Deduplicated by `(pos, kind)`: re-enqueueing a pending cell merges
    /// into the existing entry, keeping the earliest due tick, so a cell
    /// can never be processed twice for one enqueue wave.
    pub fn enqueue_fluid(
        &mut self,
        pos: Pos,
        kind: FluidKind,
        delay_ticks: u64,
    ) -> EnqueueOutcome {
        let due = self.now.saturating_add(delay_ticks);
        self.enqueue_fluid_at(pos, kind, due)
    }

    pub fn enqueue_fluid_at(
        &mut self,
        pos: Pos,
        kind: FluidKind,
        due_tick: Tick,
    ) -> EnqueueOutcome {
        match self.fluid.get(&(pos, kind)).copied() {
            Some(existing) => {
                if due_tick < existing.due {
                    let seq = self.alloc_seq();
                    if let Some(entry) = self.fluid.get_mut(&(pos, kind)) {
                        entry.due = due_tick;
                        entry.seq = seq;
                    }
                }
                EnqueueOutcome::Merged {
                    previous_due: existing.due,
                    due_tick: existing.due.min(due_tick),
                }
            }
            None => {
                let seq = self.alloc_seq();
                self.fluid.insert(
                    (pos, kind),
                    FluidEntry {
                        due: due_tick,
                        seq,
                    },
                );
                EnqueueOutcome::Inserted { due_tick }
            }
        }
    }

    pub fn peek_fluid(&self, pos: Pos, kind: FluidKind) -> Option<FluidCell> {
        self.fluid.get(&(pos, kind)).map(|e| FluidCell {
            pos,
            kind,
            due_tick: e.due,
        })
    }

    pub fn is_fluid_pending(&self, pos: Pos, kind: FluidKind) -> bool {
        self.fluid.contains_key(&(pos, kind))
    }

    pub fn cancel_fluid(&mut self, pos: Pos, kind: FluidKind) -> bool {
        self.fluid.remove(&(pos, kind)).is_some()
    }

    /// Cancel every fluid kind pending at `pos`; returns how many.
    pub fn cancel_fluid_at(&mut self, pos: Pos) -> usize {
        let keys: Vec<(Pos, FluidKind)> = self
            .fluid
            .keys()
            .filter(|(p, _)| *p == pos)
            .copied()
            .collect();
        let n = keys.len();
        for key in keys {
            self.fluid.remove(&key);
        }
        n
    }

    pub fn reschedule_fluid(&mut self, pos: Pos, kind: FluidKind, delay_ticks: u64) -> bool {
        let due = self.now.saturating_add(delay_ticks);
        if !self.fluid.contains_key(&(pos, kind)) {
            return false;
        }
        let seq = self.alloc_seq();
        if let Some(entry) = self.fluid.get_mut(&(pos, kind)) {
            entry.due = due;
            entry.seq = seq;
        }
        true
    }

    // -- random ticks (ABM-lite) -------------------------------------------

    /// Register a random-tick rule. First roll is one interval from now.
    /// `chance_numer / chance_denom` is the per-position probability each
    /// interval (Minetest ABM style: `1 / chance`). `chance_numer == 0`
    /// registers a rule that never fires.
    pub fn register_random_tick(
        &mut self,
        block: BlockId,
        interval_ticks: u64,
        chance_numer: u32,
        chance_denom: u32,
    ) -> Result<RuleId, SchedulerError> {
        // First roll one full interval out, so a rule registered mid-tick
        // never fires in the same tick it was registered.
        self.register_random_tick_inner(
            block,
            interval_ticks,
            chance_numer,
            chance_denom,
            interval_ticks,
        )
    }

    /// Like [`Scheduler::register_random_tick`], but the first roll is
    /// `phase_ticks` from now (`0` = due on the next drain), letting the
    /// caller stagger rules so they do not all roll on the same tick.
    pub fn register_random_tick_phased(
        &mut self,
        block: BlockId,
        interval_ticks: u64,
        chance_numer: u32,
        chance_denom: u32,
        phase_ticks: u64,
    ) -> Result<RuleId, SchedulerError> {
        self.register_random_tick_inner(
            block,
            interval_ticks,
            chance_numer,
            chance_denom,
            phase_ticks,
        )
    }

    fn register_random_tick_inner(
        &mut self,
        block: BlockId,
        interval_ticks: u64,
        chance_numer: u32,
        chance_denom: u32,
        first_delay: u64,
    ) -> Result<RuleId, SchedulerError> {
        if interval_ticks == 0 {
            return Err(SchedulerError::InvalidRule(
                "random-tick interval must be at least 1".to_string(),
            ));
        }
        if chance_denom == 0 {
            return Err(SchedulerError::InvalidRule(
                "random-tick chance denominator must be at least 1".to_string(),
            ));
        }
        if chance_numer > chance_denom {
            return Err(SchedulerError::InvalidRule(
                "random-tick chance numerator exceeds denominator".to_string(),
            ));
        }
        let id = RuleId(self.next_rule_id);
        self.next_rule_id = self.next_rule_id.saturating_add(1);
        let first = self.now.saturating_add(first_delay);
        self.rules.insert(
            id,
            RandomRule {
                id,
                block,
                interval_ticks,
                chance_numer,
                chance_denom,
                next_due: first,
            },
        );
        Ok(id)
    }

    pub fn unregister_random_tick(&mut self, id: RuleId) -> bool {
        self.rules.remove(&id).is_some()
    }

    pub fn random_rules(&self) -> Vec<RandomRule> {
        self.rules.values().copied().collect()
    }

    /// Tell the scheduler a block exists at `pos` (placement / chunk load).
    /// Only tracked positions can receive random ticks; tracking a block
    /// with no rule is harmless. Returns the previously tracked block.
    pub fn track_block(&mut self, pos: Pos, block: BlockId) -> Option<BlockId> {
        let previous = self.tracked.insert(pos, block);
        if let Some(old) = previous {
            if old != block {
                if let Some(set) = self.tracked_by_block.get_mut(&old) {
                    set.remove(&pos);
                }
            }
        }
        self.tracked_by_block.entry(block).or_default().insert(pos);
        previous
    }

    /// Forget the block at `pos` (removal / chunk unload without saving).
    pub fn untrack_block(&mut self, pos: Pos) -> Option<BlockId> {
        let previous = self.tracked.remove(&pos)?;
        if let Some(set) = self.tracked_by_block.get_mut(&previous) {
            set.remove(&pos);
        }
        Some(previous)
    }

    pub fn tracked_block(&self, pos: Pos) -> Option<BlockId> {
        self.tracked.get(&pos).copied()
    }

    // -- bulk cancellation ---------------------------------------------------

    /// Cancel all node timers and fluid cells at `pos` (block removed).
    /// Tracked-block state is separate; see [`Scheduler::untrack_block`].
    /// Returns `(node_timers_cancelled, fluid_cells_cancelled)`.
    pub fn cancel_all_at(&mut self, pos: Pos) -> (usize, usize) {
        let ids: Vec<TimerId> = self
            .node_index
            .keys()
            .filter(|(p, _)| *p == pos)
            .filter_map(|key| self.node_index.get(key).copied())
            .collect();
        let mut nodes = 0;
        for id in ids {
            if self.cancel_timer(id) {
                nodes += 1;
            }
        }
        let fluid = self.cancel_fluid_at(pos);
        (nodes, fluid)
    }

    // -- introspection -------------------------------------------------------

    pub fn pending_counts(&self) -> PendingCounts {
        PendingCounts {
            node_timers: self.node_timers.len(),
            fluid_cells: self.fluid.len(),
            tracked_blocks: self.tracked.len(),
            random_rules: self.rules.len(),
        }
    }

    /// No node timers and no fluid cells pending. Random-tick rules and
    /// tracked blocks are ambient state, not pending work: a settled
    /// scheduler emits nothing from the node/fluid lanes ever again until
    /// new work is scheduled.
    pub fn is_settled(&self) -> bool {
        self.node_timers.is_empty() && self.fluid.is_empty()
    }

    /// Earliest due tick across node timers, fluid cells, and rules.
    pub fn next_due_tick(&self) -> Option<Tick> {
        let node = self.node_timers.values().map(|e| e.due).min();
        let fluid = self.fluid.values().map(|e| e.due).min();
        let rule = self.rules.values().map(|r| r.next_due).min();
        let mut best: Option<Tick> = None;
        for candidate in [node, fluid, rule].iter() {
            if let Some(tick) = *candidate {
                best = Some(match best {
                    Some(current) => current.min(tick),
                    None => tick,
                });
            }
        }
        best
    }

    // -- clock ----------------------------------------------------------------

    fn alloc_seq(&mut self) -> u64 {
        let seq = self.next_seq;
        self.next_seq = self.next_seq.saturating_add(1);
        seq
    }

    /// Advance the clock one tick and drain everything due, lane by lane,
    /// under the per-tick budgets. This is the normal per-tick call.
    pub fn tick(&mut self) -> TickReport {
        self.now = self.now.saturating_add(1);
        self.collect_due()
    }

    /// Drain everything due at the current tick without advancing the
    /// clock (delay-0 work, or overdue work right after a load/merge).
    /// Shares the current tick's budgets with [`Scheduler::tick`], so the
    /// two together can never exceed a lane's per-tick cap.
    pub fn poll_due(&mut self) -> TickReport {
        self.collect_due()
    }

    /// Advance `ticks` ticks, one report each. For large gaps (load,
    /// unload, server restart) prefer [`Scheduler::catch_up_to`], which
    /// caps how many ticks are actually processed.
    pub fn advance(&mut self, ticks: u64) -> Vec<TickReport> {
        let mut reports = Vec::new();
        let mut i = 0;
        while i < ticks {
            reports.push(self.tick());
            i += 1;
        }
        reports
    }

    /// Move the clock to `target`, processing at most
    /// `max_catchup_ticks` ticks. Semantics for a gap beyond the cap:
    /// - the clock jumps to `target - max_catchup_ticks`; skipped ticks are
    ///   reported, never replayed;
    /// - one-shot node timers and fluid cells that came due during the gap
    ///   fire once during the processed window, bounded by budget, with
    ///   any remainder left as backlog for subsequent ticks;
    /// - repeating timers and random-tick rules coalesce every interval
    ///   missed before the processed window into one firing and re-arm on
    ///   their original phase boundary strictly after that firing tick
    ///   (phase never drifts with load time; normal cadence resumes inside
    ///   the window, so a window spanning a boundary can fire again);
    /// - random ticks do not roll for skipped intervals at all.
    /// A `target` at or before now is a no-op (the clock never rewinds).
    pub fn catch_up_to(&mut self, target: Tick) -> CatchUpReport {
        let from = self.now;
        if target <= self.now {
            return CatchUpReport {
                from_tick: from,
                to_tick: self.now,
                skipped_ticks: 0,
                reports: Vec::new(),
            };
        }
        let gap = target - self.now;
        let mut skipped = 0;
        if gap > self.config.max_catchup_ticks {
            skipped = gap - self.config.max_catchup_ticks;
            self.now = target - self.config.max_catchup_ticks;
        }
        let mut reports = Vec::new();
        while self.now < target {
            reports.push(self.tick());
        }
        CatchUpReport {
            from_tick: from,
            to_tick: self.now,
            skipped_ticks: skipped,
            reports,
        }
    }

    /// Alias for [`Scheduler::catch_up_to`]: advancing to an absolute tick
    /// always uses capped catch-up semantics.
    pub fn advance_to(&mut self, target: Tick) -> CatchUpReport {
        self.catch_up_to(target)
    }

    fn collect_due(&mut self) -> TickReport {
        if self.budget_tick != self.now {
            self.budget_tick = self.now;
            self.node_used = 0;
            self.fluid_used = 0;
            self.random_used = 0;
        }
        let now = self.now;
        let mut events: Vec<DueEvent> = Vec::new();

        // Lane 1: node timers, (due, seq) order, hard budget.
        let node_budget = self
            .config
            .node_budget_per_tick
            .saturating_sub(self.node_used);
        let mut due_nodes: Vec<(Tick, u64, TimerId)> = self
            .node_timers
            .iter()
            .filter(|(_, e)| e.due <= now)
            .map(|(id, e)| (e.due, e.seq, *id))
            .collect();
        due_nodes.sort();
        let node_backlog_total = due_nodes.len();
        let node_take = node_budget.min(node_backlog_total);
        let mut node_fired = 0;
        for i in 0..node_take {
            let id = due_nodes[i].2;
            let entry = match self.node_timers.get(&id).copied() {
                Some(e) => e,
                None => continue,
            };
            match entry.interval {
                Some(interval) => {
                    // Coalesce missed intervals: re-arm to the first
                    // boundary strictly after now, fire once.
                    let missed = (now - entry.due) / interval + 1;
                    let next_due = entry.due.saturating_add(interval.saturating_mul(missed));
                    let seq = self.alloc_seq();
                    if let Some(e) = self.node_timers.get_mut(&id) {
                        e.due = next_due;
                        e.seq = seq;
                    }
                }
                None => {
                    self.node_timers.remove(&id);
                    self.node_index.remove(&(entry.pos, entry.tag));
                }
            }
            events.push(DueEvent::NodeTimer {
                timer: id,
                pos: entry.pos,
                tag: entry.tag,
                due_tick: entry.due,
                fired_tick: now,
                interval: entry.interval,
            });
            node_fired += 1;
        }
        self.node_used += node_fired;

        // Lane 2: fluid, (distance to focus, due, seq) order, hard budget.
        let fluid_budget = self
            .config
            .fluid_budget_per_tick
            .saturating_sub(self.fluid_used);
        let focus = self.focus;
        let mut due_fluid: Vec<(u64, Tick, u64, Pos, FluidKind)> = self
            .fluid
            .iter()
            .filter(|(_, e)| e.due <= now)
            .map(|((pos, kind), e)| (pos.manhattan(focus), e.due, e.seq, *pos, *kind))
            .collect();
        due_fluid.sort();
        let fluid_backlog_total = due_fluid.len();
        let fluid_take = fluid_budget.min(fluid_backlog_total);
        let mut fluid_fired = 0;
        for i in 0..fluid_take {
            let (distance, due, _seq, pos, kind) = due_fluid[i];
            self.fluid.remove(&(pos, kind));
            events.push(DueEvent::Fluid {
                pos,
                kind,
                due_tick: due,
                fired_tick: now,
                distance,
            });
            fluid_fired += 1;
        }
        self.fluid_used += fluid_fired;

        // Lane 3: random ticks. Rules in id order share one hard budget.
        // A rule that cannot fire because the budget is already spent stays
        // due for the next tick; a rule that does roll aligns its next due
        // strictly into the future (missed intervals never replay, and
        // positions that passed the roll but lost the budget lottery are
        // dropped for this interval, ABM-style).
        let mut random_budget = self
            .config
            .random_budget_per_tick
            .saturating_sub(self.random_used);
        let mut random_fired = 0;
        let due_rules: Vec<RuleId> = self
            .rules
            .values()
            .filter(|r| r.next_due <= now)
            .map(|r| r.id)
            .collect();
        for rule_id in due_rules {
            if random_budget == 0 {
                break;
            }
            let rule = match self.rules.get(&rule_id).copied() {
                Some(r) => r,
                None => continue,
            };
            let mut passing: Vec<Pos> = Vec::new();
            if rule.chance_numer > 0 {
                if let Some(positions) = self.tracked_by_block.get(&rule.block) {
                    for pos in positions.iter() {
                        if self.rng.next_below(rule.chance_denom as u64)
                            < rule.chance_numer as u64
                        {
                            passing.push(*pos);
                        }
                    }
                }
            }
            if passing.len() > random_budget {
                // Deterministic Fisher-Yates, then truncate: every passing
                // position had an equal shot at the budget.
                let mut i = passing.len() - 1;
                while i > 0 {
                    let j = self.rng.next_below((i + 1) as u64) as usize;
                    passing.swap(i, j);
                    i -= 1;
                }
                passing.truncate(random_budget);
                passing.sort();
            }
            for pos in passing.iter() {
                events.push(DueEvent::RandomTick {
                    rule: rule_id,
                    pos: *pos,
                    block: rule.block,
                    due_tick: rule.next_due,
                    fired_tick: now,
                });
                random_fired += 1;
                random_budget -= 1;
            }
            let missed = (now - rule.next_due) / rule.interval_ticks + 1;
            let next_due = rule
                .next_due
                .saturating_add(rule.interval_ticks.saturating_mul(missed));
            if let Some(r) = self.rules.get_mut(&rule_id) {
                r.next_due = next_due;
            }
        }
        self.random_used += random_fired;

        TickReport {
            tick: now,
            node_backlog: node_backlog_total - node_fired,
            fluid_backlog: fluid_backlog_total - fluid_fired,
            random_rules_backlog: self.rules.values().filter(|r| r.next_due <= now).count(),
            events,
            node_fired,
            fluid_fired,
            random_fired,
        }
    }

    // -- chunk unload / reload -------------------------------------------------

    /// Remove and return everything belonging to chunk column `(cx, cz)`:
    /// node timers, fluid cells, and tracked blocks in that column.
    /// Random-tick rules are global registry state and stay behind.
    /// Serialize the returned scheduler with the chunk; on reload,
    /// [`Scheduler::merge`] it back and catch up under the usual caps.
    /// Entries keep their absolute due ticks, so time spent unloaded is
    /// simply lateness, coalesced/budgeted on return — never replayed.
    pub fn extract_chunk(&mut self, cx: i32, cz: i32) -> Scheduler {
        let in_chunk = |pos: Pos| pos.chunk_column() == (cx, cz);
        let mut out = Scheduler {
            config: self.config,
            now: self.now,
            rng: self.rng,
            focus: self.focus,
            next_timer_id: self.next_timer_id,
            next_rule_id: self.next_rule_id,
            next_seq: self.next_seq,
            budget_tick: self.now,
            node_used: 0,
            fluid_used: 0,
            random_used: 0,
            node_timers: BTreeMap::new(),
            node_index: BTreeMap::new(),
            fluid: BTreeMap::new(),
            tracked: BTreeMap::new(),
            tracked_by_block: BTreeMap::new(),
            rules: BTreeMap::new(),
        };

        let timer_ids: Vec<TimerId> = self
            .node_timers
            .iter()
            .filter(|(_, e)| in_chunk(e.pos))
            .map(|(id, _)| *id)
            .collect();
        for id in timer_ids {
            if let Some(entry) = self.node_timers.remove(&id) {
                self.node_index.remove(&(entry.pos, entry.tag));
                out.node_index.insert((entry.pos, entry.tag), id);
                out.node_timers.insert(id, entry);
            }
        }

        let fluid_keys: Vec<(Pos, FluidKind)> = self
            .fluid
            .keys()
            .filter(|(pos, _)| in_chunk(*pos))
            .copied()
            .collect();
        for key in fluid_keys {
            if let Some(entry) = self.fluid.remove(&key) {
                out.fluid.insert(key, entry);
            }
        }

        let tracked_positions: Vec<Pos> = self
            .tracked
            .keys()
            .filter(|pos| in_chunk(**pos))
            .copied()
            .collect();
        for pos in tracked_positions {
            if let Some(block) = self.untrack_block(pos) {
                out.track_block(pos, block);
            }
        }
        out
    }

    /// Merge another scheduler's state into this one (chunk reload, or
    /// loading a save into a running world). The clock does not move and
    /// the incoming RNG/budget state is ignored. Conflicts resolve in
    /// favour of existing active state, except fluid cells, which merge
    /// keeping the earliest due tick, and timer ids, which are re-minted
    /// on collision so no timer is lost. Overdue incoming work fires on
    /// subsequent drains under the per-tick budgets.
    pub fn merge(&mut self, other: Scheduler) -> MergeReport {
        let mut report = MergeReport::default();

        for (id, entry) in other.node_timers.iter() {
            if entry.due <= self.now {
                report.overdue_node += 1;
            }
            if self.node_index.contains_key(&(entry.pos, entry.tag)) {
                report.conflicts += 1;
                continue;
            }
            let id = if self.node_timers.contains_key(id) {
                let fresh = TimerId(self.next_timer_id);
                self.next_timer_id = self.next_timer_id.saturating_add(1);
                fresh
            } else {
                if id.0 >= self.next_timer_id {
                    self.next_timer_id = id.0.saturating_add(1);
                }
                *id
            };
            let seq = self.alloc_seq();
            self.node_timers.insert(
                id,
                NodeEntry {
                    pos: entry.pos,
                    tag: entry.tag,
                    due: entry.due,
                    seq,
                    interval: entry.interval,
                },
            );
            self.node_index.insert((entry.pos, entry.tag), id);
            report.node_added += 1;
        }

        for ((pos, kind), entry) in other.fluid.iter() {
            if entry.due <= self.now {
                report.overdue_fluid += 1;
            }
            match self.enqueue_fluid_at(*pos, *kind, entry.due) {
                EnqueueOutcome::Inserted { .. } => report.fluid_added += 1,
                EnqueueOutcome::Merged { .. } => report.fluid_merged += 1,
            }
        }

        for (pos, block) in other.tracked.iter() {
            match self.tracked.get(pos) {
                Some(existing) if existing == block => {}
                Some(_) => report.conflicts += 1,
                None => {
                    self.track_block(*pos, *block);
                    report.tracked_added += 1;
                }
            }
        }

        for (id, rule) in other.rules.iter() {
            match self.rules.get(id) {
                Some(existing) if existing == rule => {}
                Some(_) => report.conflicts += 1,
                None => {
                    self.rules.insert(*id, *rule);
                    if id.0 >= self.next_rule_id {
                        self.next_rule_id = id.0.saturating_add(1);
                    }
                    report.rules_added += 1;
                }
            }
        }
        report
    }

    /// Merge, then catch up to `target` under the cap. The standard
    /// chunk-reload / save-load path.
    pub fn merge_and_catch_up(
        &mut self,
        other: Scheduler,
        target: Tick,
    ) -> (MergeReport, CatchUpReport) {
        let merged = self.merge(other);
        let caught_up = self.catch_up_to(target);
        (merged, caught_up)
    }

    fn rebuild_indexes(&mut self) {
        self.node_index = self
            .node_timers
            .iter()
            .map(|(id, e)| ((e.pos, e.tag), *id))
            .collect();
        self.tracked_by_block = BTreeMap::new();
        for (pos, block) in self.tracked.iter() {
            self.tracked_by_block
                .entry(*block)
                .or_default()
                .insert(*pos);
        }
        // Counters are normalised upward so a hand-edited or older save can
        // never reissue a live id/sequence.
        if let Some(max_id) = self.node_timers.keys().map(|id| id.0).max() {
            if self.next_timer_id <= max_id {
                self.next_timer_id = max_id.saturating_add(1);
            }
        }
        if let Some(max_id) = self.rules.keys().map(|id| id.0).max() {
            if self.next_rule_id <= max_id {
                self.next_rule_id = max_id.saturating_add(1);
            }
        }
        let max_seq = self
            .node_timers
            .values()
            .map(|e| e.seq)
            .chain(self.fluid.values().map(|e| e.seq))
            .max();
        if let Some(max_seq) = max_seq {
            if self.next_seq <= max_seq {
                self.next_seq = max_seq.saturating_add(1);
            }
        }
    }

    // -- serialization: text ---------------------------------------------------
    //
    // Canonical (sorted) line format, version 1:
    //   argutus-scheduler 1
    //   tick <now>
    //   config <node_budget> <fluid_budget> <random_budget> <max_catchup>
    //   rng <state>
    //   focus <x> <y> <z>
    //   counters <next_timer_id> <next_rule_id> <next_seq>
    //   budget-used <tick> <node> <fluid> <random>
    //   node <id> <due> <seq> <x> <y> <z> <tag> <interval|0>
    //   fluid <due> <seq> <x> <y> <z> <kind>
    //   tracked <x> <y> <z> <block>
    //   rule <id> <block> <interval> <numer> <denom> <next_due>
    //   end
    // Blank lines and `#` comments are ignored on read.

    pub fn serialize_text(&self) -> String {
        let mut out = String::new();
        out.push_str("argutus-scheduler 1\n");
        out.push_str(&format!("tick {}\n", self.now));
        out.push_str(&format!(
            "config {} {} {} {}\n",
            self.config.node_budget_per_tick,
            self.config.fluid_budget_per_tick,
            self.config.random_budget_per_tick,
            self.config.max_catchup_ticks
        ));
        out.push_str(&format!("rng {}\n", self.rng.0));
        out.push_str(&format!(
            "focus {} {} {}\n",
            self.focus.x, self.focus.y, self.focus.z
        ));
        out.push_str(&format!(
            "counters {} {} {}\n",
            self.next_timer_id, self.next_rule_id, self.next_seq
        ));
        out.push_str(&format!(
            "budget-used {} {} {} {}\n",
            self.budget_tick, self.node_used, self.fluid_used, self.random_used
        ));
        for (id, e) in self.node_timers.iter() {
            out.push_str(&format!(
                "node {} {} {} {} {} {} {} {}\n",
                id.0,
                e.due,
                e.seq,
                e.pos.x,
                e.pos.y,
                e.pos.z,
                e.tag,
                e.interval.unwrap_or(0)
            ));
        }
        for ((pos, kind), e) in self.fluid.iter() {
            out.push_str(&format!(
                "fluid {} {} {} {} {} {}\n",
                e.due, e.seq, pos.x, pos.y, pos.z, kind
            ));
        }
        for (pos, block) in self.tracked.iter() {
            out.push_str(&format!("tracked {} {} {} {}\n", pos.x, pos.y, pos.z, block));
        }
        for rule in self.rules.values() {
            out.push_str(&format!(
                "rule {} {} {} {} {} {}\n",
                rule.id.0,
                rule.block,
                rule.interval_ticks,
                rule.chance_numer,
                rule.chance_denom,
                rule.next_due
            ));
        }
        out.push_str("end\n");
        out
    }

    pub fn deserialize_text(text: &str) -> Result<Scheduler, SchedulerError> {
        fn parse_err(line: usize, message: &str) -> SchedulerError {
            SchedulerError::Parse {
                line,
                message: message.to_string(),
            }
        }
        fn num<T: std::str::FromStr>(parts: &[&str], idx: usize, line: usize) -> Result<T, SchedulerError> {
            parts
                .get(idx)
                .ok_or_else(|| parse_err(line, "missing field"))
                .and_then(|s| {
                    s.parse::<T>()
                        .map_err(|_| parse_err(line, "bad number"))
                })
        }
        fn arity(parts: &[&str], want: usize, line: usize) -> Result<(), SchedulerError> {
            if parts.len() == want {
                Ok(())
            } else {
                Err(parse_err(line, "wrong number of fields"))
            }
        }

        let mut sched = Scheduler::default();
        let mut seen_header = false;
        let mut seen_end = false;
        let mut seen_node_keys: BTreeSet<(Pos, Tag)> = BTreeSet::new();
        for (idx, raw) in text.lines().enumerate() {
            let line = idx + 1;
            let trimmed = raw.trim();
            if trimmed.is_empty() || trimmed.starts_with('#') {
                continue;
            }
            if seen_end {
                return Err(parse_err(line, "content after end"));
            }
            let parts: Vec<&str> = trimmed.split_whitespace().collect();
            match parts[0] {
                "argutus-scheduler" => {
                    arity(&parts, 2, line)?;
                    if seen_header || parts[1] != "1" {
                        return Err(parse_err(line, "unsupported header/version"));
                    }
                    seen_header = true;
                }
                _ if !seen_header => {
                    return Err(parse_err(line, "missing argutus-scheduler header"));
                }
                "tick" => {
                    arity(&parts, 2, line)?;
                    sched.now = num(&parts, 1, line)?;
                }
                "config" => {
                    arity(&parts, 5, line)?;
                    sched.config.node_budget_per_tick = num(&parts, 1, line)?;
                    sched.config.fluid_budget_per_tick = num(&parts, 2, line)?;
                    sched.config.random_budget_per_tick = num(&parts, 3, line)?;
                    sched.config.max_catchup_ticks = num(&parts, 4, line)?;
                    if sched.config.max_catchup_ticks == 0 {
                        return Err(parse_err(line, "max_catchup_ticks must be at least 1"));
                    }
                }
                "rng" => {
                    arity(&parts, 2, line)?;
                    sched.rng = Rng(num(&parts, 1, line)?);
                }
                "focus" => {
                    arity(&parts, 4, line)?;
                    sched.focus = Pos::new(
                        num(&parts, 1, line)?,
                        num(&parts, 2, line)?,
                        num(&parts, 3, line)?,
                    );
                }
                "counters" => {
                    arity(&parts, 4, line)?;
                    sched.next_timer_id = num(&parts, 1, line)?;
                    sched.next_rule_id = num(&parts, 2, line)?;
                    sched.next_seq = num(&parts, 3, line)?;
                }
                "budget-used" => {
                    arity(&parts, 5, line)?;
                    sched.budget_tick = num(&parts, 1, line)?;
                    sched.node_used = num(&parts, 2, line)?;
                    sched.fluid_used = num(&parts, 3, line)?;
                    sched.random_used = num(&parts, 4, line)?;
                }
                "node" => {
                    arity(&parts, 9, line)?;
                    let id = TimerId(num(&parts, 1, line)?);
                    let interval_raw: u64 = num(&parts, 8, line)?;
                    let entry = NodeEntry {
                        due: num(&parts, 2, line)?,
                        seq: num(&parts, 3, line)?,
                        pos: Pos::new(
                            num(&parts, 4, line)?,
                            num(&parts, 5, line)?,
                            num(&parts, 6, line)?,
                        ),
                        tag: num(&parts, 7, line)?,
                        interval: if interval_raw == 0 {
                            None
                        } else {
                            Some(interval_raw)
                        },
                    };
                    if !seen_node_keys.insert((entry.pos, entry.tag)) {
                        return Err(parse_err(line, "duplicate (pos, tag) node timer"));
                    }
                    if sched.node_timers.insert(id, entry).is_some() {
                        return Err(parse_err(line, "duplicate timer id"));
                    }
                }
                "fluid" => {
                    arity(&parts, 7, line)?;
                    let pos = Pos::new(
                        num(&parts, 3, line)?,
                        num(&parts, 4, line)?,
                        num(&parts, 5, line)?,
                    );
                    let kind: FluidKind = num(&parts, 6, line)?;
                    let entry = FluidEntry {
                        due: num(&parts, 1, line)?,
                        seq: num(&parts, 2, line)?,
                    };
                    if sched.fluid.insert((pos, kind), entry).is_some() {
                        return Err(parse_err(line, "duplicate fluid cell"));
                    }
                }
                "tracked" => {
                    arity(&parts, 5, line)?;
                    let pos = Pos::new(
                        num(&parts, 1, line)?,
                        num(&parts, 2, line)?,
                        num(&parts, 3, line)?,
                    );
                    let block: BlockId = num(&parts, 4, line)?;
                    if sched.tracked.insert(pos, block).is_some() {
                        return Err(parse_err(line, "duplicate tracked position"));
                    }
                }
                "rule" => {
                    arity(&parts, 7, line)?;
                    let rule = RandomRule {
                        id: RuleId(num(&parts, 1, line)?),
                        block: num(&parts, 2, line)?,
                        interval_ticks: num(&parts, 3, line)?,
                        chance_numer: num(&parts, 4, line)?,
                        chance_denom: num(&parts, 5, line)?,
                        next_due: num(&parts, 6, line)?,
                    };
                    if rule.interval_ticks == 0
                        || rule.chance_denom == 0
                        || rule.chance_numer > rule.chance_denom
                    {
                        return Err(parse_err(line, "invalid random-tick rule"));
                    }
                    if sched.rules.insert(rule.id, rule).is_some() {
                        return Err(parse_err(line, "duplicate rule id"));
                    }
                }
                "end" => {
                    arity(&parts, 1, line)?;
                    seen_end = true;
                }
                _ => return Err(parse_err(line, "unknown record")),
            }
        }
        if !seen_header {
            return Err(parse_err(1, "missing argutus-scheduler header"));
        }
        if !seen_end {
            return Err(parse_err(text.lines().count().max(1), "missing end"));
        }
        sched.rebuild_indexes();
        Ok(sched)
    }

    // -- serialization: binary -------------------------------------------------
    //
    // Magic "ARGSCH01", then little-endian fixed-width fields in the same
    // order as the text format, each collection prefixed with a u64 count.

    pub fn serialize_binary(&self) -> Vec<u8> {
        fn put_u32(out: &mut Vec<u8>, v: u32) {
            out.extend_from_slice(&v.to_le_bytes());
        }
        fn put_u64(out: &mut Vec<u8>, v: u64) {
            out.extend_from_slice(&v.to_le_bytes());
        }
        fn put_i32(out: &mut Vec<u8>, v: i32) {
            out.extend_from_slice(&v.to_le_bytes());
        }
        fn put_pos(out: &mut Vec<u8>, pos: Pos) {
            put_i32(out, pos.x);
            put_i32(out, pos.y);
            put_i32(out, pos.z);
        }

        let mut out = Vec::new();
        out.extend_from_slice(b"ARGSCH01");
        put_u64(&mut out, self.now);
        put_u64(&mut out, self.config.node_budget_per_tick as u64);
        put_u64(&mut out, self.config.fluid_budget_per_tick as u64);
        put_u64(&mut out, self.config.random_budget_per_tick as u64);
        put_u64(&mut out, self.config.max_catchup_ticks);
        put_u64(&mut out, self.rng.0);
        put_pos(&mut out, self.focus);
        put_u64(&mut out, self.next_timer_id);
        put_u64(&mut out, self.next_rule_id);
        put_u64(&mut out, self.next_seq);
        put_u64(&mut out, self.budget_tick);
        put_u64(&mut out, self.node_used as u64);
        put_u64(&mut out, self.fluid_used as u64);
        put_u64(&mut out, self.random_used as u64);

        put_u64(&mut out, self.node_timers.len() as u64);
        for (id, e) in self.node_timers.iter() {
            put_u64(&mut out, id.0);
            put_u64(&mut out, e.due);
            put_u64(&mut out, e.seq);
            put_pos(&mut out, e.pos);
            put_u32(&mut out, e.tag);
            put_u64(&mut out, e.interval.unwrap_or(0));
        }
        put_u64(&mut out, self.fluid.len() as u64);
        for ((pos, kind), e) in self.fluid.iter() {
            put_u64(&mut out, e.due);
            put_u64(&mut out, e.seq);
            put_pos(&mut out, *pos);
            put_u32(&mut out, *kind);
        }
        put_u64(&mut out, self.tracked.len() as u64);
        for (pos, block) in self.tracked.iter() {
            put_pos(&mut out, *pos);
            put_u32(&mut out, *block);
        }
        put_u64(&mut out, self.rules.len() as u64);
        for rule in self.rules.values() {
            put_u64(&mut out, rule.id.0);
            put_u32(&mut out, rule.block);
            put_u64(&mut out, rule.interval_ticks);
            put_u32(&mut out, rule.chance_numer);
            put_u32(&mut out, rule.chance_denom);
            put_u64(&mut out, rule.next_due);
        }
        out
    }

    pub fn deserialize_binary(bytes: &[u8]) -> Result<Scheduler, SchedulerError> {
        struct Reader<'a> {
            bytes: &'a [u8],
            at: usize,
        }
        impl<'a> Reader<'a> {
            fn take(&mut self, n: usize) -> Result<&'a [u8], SchedulerError> {
                if self.bytes.len() - self.at < n {
                    return Err(SchedulerError::Binary("truncated".to_string()));
                }
                let slice = &self.bytes[self.at..self.at + n];
                self.at += n;
                Ok(slice)
            }
            fn u32(&mut self) -> Result<u32, SchedulerError> {
                let b = self.take(4)?;
                Ok(u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
            }
            fn u64(&mut self) -> Result<u64, SchedulerError> {
                let b = self.take(8)?;
                Ok(u64::from_le_bytes([
                    b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                ]))
            }
            fn i32(&mut self) -> Result<i32, SchedulerError> {
                Ok(self.u32()? as i32)
            }
            fn pos(&mut self) -> Result<Pos, SchedulerError> {
                Ok(Pos::new(self.i32()?, self.i32()?, self.i32()?))
            }
            fn count(&mut self, min_record_bytes: usize) -> Result<usize, SchedulerError> {
                let n = self.u64()?;
                // Reject counts the remaining bytes cannot possibly hold,
                // before allocating or looping on a corrupt save.
                let remaining = (self.bytes.len() - self.at) as u64;
                if n > remaining / (min_record_bytes as u64).max(1) && n > 0 {
                    // A zero-record section is fine with no bytes left; any
                    // positive count must fit.
                    if remaining < n.saturating_mul(min_record_bytes as u64) {
                        return Err(SchedulerError::Binary(
                            "collection count exceeds remaining bytes".to_string(),
                        ));
                    }
                }
                if n > usize::MAX as u64 {
                    return Err(SchedulerError::Binary("count too large".to_string()));
                }
                Ok(n as usize)
            }
        }

        let mut r = Reader { bytes, at: 0 };
        if r.take(8)? != b"ARGSCH01" {
            return Err(SchedulerError::Binary("bad magic/version".to_string()));
        }
        let mut sched = Scheduler::default();
        sched.now = r.u64()?;
        sched.config.node_budget_per_tick = r.u64()? as usize;
        sched.config.fluid_budget_per_tick = r.u64()? as usize;
        sched.config.random_budget_per_tick = r.u64()? as usize;
        sched.config.max_catchup_ticks = r.u64()?;
        if sched.config.max_catchup_ticks == 0 {
            return Err(SchedulerError::Binary(
                "max_catchup_ticks must be at least 1".to_string(),
            ));
        }
        sched.rng = Rng(r.u64()?);
        sched.focus = r.pos()?;
        sched.next_timer_id = r.u64()?;
        sched.next_rule_id = r.u64()?;
        sched.next_seq = r.u64()?;
        sched.budget_tick = r.u64()?;
        sched.node_used = r.u64()? as usize;
        sched.fluid_used = r.u64()? as usize;
        sched.random_used = r.u64()? as usize;

        let node_count = r.count(44)?;
        for _ in 0..node_count {
            let id = TimerId(r.u64()?);
            let due = r.u64()?;
            let seq = r.u64()?;
            let pos = r.pos()?;
            let tag = r.u32()?;
            let interval_raw = r.u64()?;
            let entry = NodeEntry {
                pos,
                tag,
                due,
                seq,
                interval: if interval_raw == 0 {
                    None
                } else {
                    Some(interval_raw)
                },
            };
            if sched.node_timers.insert(id, entry).is_some() {
                return Err(SchedulerError::Binary("duplicate timer id".to_string()));
            }
        }
        // Duplicate (pos, tag) check via the rebuilt index size.
        sched.rebuild_indexes();
        if sched.node_index.len() != sched.node_timers.len() {
            return Err(SchedulerError::Binary(
                "duplicate (pos, tag) node timer".to_string(),
            ));
        }

        let fluid_count = r.count(32)?;
        for _ in 0..fluid_count {
            let due = r.u64()?;
            let seq = r.u64()?;
            let pos = r.pos()?;
            let kind = r.u32()?;
            if sched
                .fluid
                .insert((pos, kind), FluidEntry { due, seq })
                .is_some()
            {
                return Err(SchedulerError::Binary("duplicate fluid cell".to_string()));
            }
        }

        let tracked_count = r.count(16)?;
        for _ in 0..tracked_count {
            let pos = r.pos()?;
            let block = r.u32()?;
            if sched.tracked.insert(pos, block).is_some() {
                return Err(SchedulerError::Binary(
                    "duplicate tracked position".to_string(),
                ));
            }
        }

        let rule_count = r.count(36)?;
        for _ in 0..rule_count {
            let rule = RandomRule {
                id: RuleId(r.u64()?),
                block: r.u32()?,
                interval_ticks: r.u64()?,
                chance_numer: r.u32()?,
                chance_denom: r.u32()?,
                next_due: r.u64()?,
            };
            if rule.interval_ticks == 0
                || rule.chance_denom == 0
                || rule.chance_numer > rule.chance_denom
            {
                return Err(SchedulerError::Binary("invalid random-tick rule".to_string()));
            }
            if sched.rules.insert(rule.id, rule).is_some() {
                return Err(SchedulerError::Binary("duplicate rule id".to_string()));
            }
        }

        if r.at != bytes.len() {
            return Err(SchedulerError::Binary("trailing bytes".to_string()));
        }
        sched.rebuild_indexes();
        Ok(sched)
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    fn config(node: usize, fluid: usize, random: usize, catchup: u64) -> SchedulerConfig {
        SchedulerConfig {
            node_budget_per_tick: node,
            fluid_budget_per_tick: fluid,
            random_budget_per_tick: random,
            max_catchup_ticks: catchup,
            seed: 42,
        }
    }

    fn node_tags(report: &TickReport) -> Vec<Tag> {
        report
            .events
            .iter()
            .filter_map(|e| match *e {
                DueEvent::NodeTimer { tag, .. } => Some(tag),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn ordering_due_then_seq_and_lane_priority() {
        let mut s = Scheduler::new(config(100, 100, 100, 10));
        // Scheduled out of due order; same-due ties keep schedule order.
        s.schedule_node(Pos::new(0, 0, 0), 3, 30);
        s.schedule_node(Pos::new(1, 0, 0), 1, 10);
        s.schedule_node(Pos::new(2, 0, 0), 1, 11);
        s.schedule_node(Pos::new(3, 0, 0), 2, 20);
        s.enqueue_fluid(Pos::new(9, 0, 0), 1, 1);
        s.track_block(Pos::new(5, 0, 0), 7);
        s.register_random_tick_phased(7, 100, 1, 1, 1).unwrap();

        let first = s.tick();
        // Node lane first (due, seq), then fluid, then random.
        assert_eq!(node_tags(&first), vec![10, 11]);
        assert!(matches!(first.events[2], DueEvent::Fluid { .. }));
        assert!(matches!(first.events[3], DueEvent::RandomTick { .. }));
        assert_eq!(first.tick, 1);
        assert!(first.events.iter().all(|e| e.late_by() == 0));

        assert_eq!(node_tags(&s.tick()), vec![20]);
        assert_eq!(node_tags(&s.tick()), vec![30]);
        assert!(s.is_settled());
    }

    #[test]
    fn deterministic_replay_same_seed_same_events() {
        let build = || {
            let mut s = Scheduler::new(config(10, 10, 5, 10));
            for i in 0..200 {
                s.track_block(Pos::new(i, 64, i % 7), 7);
            }
            s.register_random_tick(7, 3, 1, 4).unwrap();
            s.schedule_node(Pos::new(0, 0, 0), 2, 1);
            s.enqueue_fluid(Pos::new(3, 0, 0), 1, 2);
            s
        };
        let mut a = build();
        let mut b = build();
        for _ in 0..12 {
            assert_eq!(a.tick().events, b.tick().events);
        }
    }

    #[test]
    fn cancellation_and_reschedule() {
        let mut s = Scheduler::new(config(100, 100, 100, 10));
        let a = s.schedule_node(Pos::new(0, 0, 0), 5, 1);
        let b = s.schedule_node(Pos::new(1, 0, 0), 5, 2);
        // Re-scheduling the same (pos, tag) replaces, never duplicates.
        let a2 = s.schedule_node(Pos::new(0, 0, 0), 5, 1);
        assert_ne!(a, a2);
        assert!(!s.cancel_timer(a), "replaced id must not resolve");
        assert_eq!(s.pending_counts().node_timers, 2);

        // Reschedule b earlier; it fires first, a2 on its original tick.
        assert!(s.reschedule_timer(b, 1));
        assert_eq!(s.node_time_remaining(Pos::new(1, 0, 0), 2), Some(1));
        assert_eq!(node_tags(&s.tick()), vec![2]);
        assert!(!s.reschedule_timer(b, 1), "fired one-shot is gone");

        // Cancel by (pos, tag); cancelling twice reports false.
        assert!(s.cancel_node(Pos::new(0, 0, 0), 1));
        assert!(!s.cancel_node(Pos::new(0, 0, 0), 1));
        assert!(s.is_settled());

        // Fluid cancel / reschedule, and cancel_all_at.
        s.enqueue_fluid(Pos::new(4, 0, 0), 1, 10);
        s.enqueue_fluid(Pos::new(4, 0, 0), 2, 10);
        s.schedule_node(Pos::new(4, 0, 0), 10, 9);
        assert!(s.reschedule_fluid(Pos::new(4, 0, 0), 1, 1));
        let report = s.tick();
        assert_eq!(report.fluid_fired, 1);
        assert_eq!(s.cancel_all_at(Pos::new(4, 0, 0)), (1, 1));
        assert!(s.is_settled());
        assert!(!s.cancel_fluid(Pos::new(4, 0, 0), 1));
    }

    #[test]
    fn repeating_timer_coalesces_missed_intervals() {
        let mut s = Scheduler::new(config(100, 100, 100, 10));
        s.schedule_repeating_node(Pos::new(0, 0, 0), 10, 1).unwrap();
        assert!(s.schedule_repeating_node(Pos::new(1, 0, 0), 0, 2).is_err());
        // Jump far past the first due tick (cap 10: ticks 90..=99 are
        // processed): all intervals missed before the window coalesce into
        // one firing, re-armed on phase (due 100, not 20, 30, ...).
        let report = s.catch_up_to(99);
        let fired: Vec<&DueEvent> = report
            .events()
            .filter(|e| matches!(e, DueEvent::NodeTimer { .. }))
            .collect();
        assert_eq!(fired.len(), 1);
        assert_eq!(s.peek_node(Pos::new(0, 0, 0), 1).unwrap().due_tick, 100);
        // And it keeps its original cadence afterwards.
        assert_eq!(node_tags(&s.catch_up_to(100).reports[0]), vec![1]);
    }

    #[test]
    fn fluid_dedup_distance_priority_and_focus_move() {
        let mut s = Scheduler::new(config(100, 2, 100, 10));
        s.set_focus(Pos::ORIGIN);
        // Enqueued far-to-near; drain must be nearest-first.
        assert!(s.enqueue_fluid(Pos::new(50, 0, 0), 1, 1).was_inserted());
        assert!(s.enqueue_fluid(Pos::new(5, 0, 0), 1, 1).was_inserted());
        assert!(s.enqueue_fluid(Pos::new(20, 0, 0), 1, 1).was_inserted());
        // Duplicate merges and keeps the earliest due tick.
        match s.enqueue_fluid(Pos::new(5, 0, 0), 1, 99) {
            EnqueueOutcome::Merged {
                previous_due,
                due_tick,
            } => assert_eq!((previous_due, due_tick), (1, 1)),
            other => panic!("expected merge, got {:?}", other),
        }
        assert_eq!(s.pending_counts().fluid_cells, 3);

        let first = s.tick(); // budget 2
        let xs: Vec<i32> = first.events.iter().map(|e| e.pos().x).collect();
        assert_eq!(xs, vec![5, 20]);
        assert_eq!(first.fluid_backlog, 1);

        // Moving the focus re-prioritises the remaining backlog.
        s.enqueue_fluid(Pos::new(1, 0, 0), 1, 0);
        s.set_focus(Pos::new(100, 0, 0));
        let second = s.tick();
        let xs: Vec<i32> = second.events.iter().map(|e| e.pos().x).collect();
        assert_eq!(xs, vec![50, 1], "nearest to the new focus first");
        assert!(s.is_settled());
    }

    #[test]
    fn fluid_10k_cells_settle_under_budget_then_zero_work() {
        // Simulation harness: water floods a 100x100 plane from one corner.
        // Each fluid event settles its cell and enqueues unsettled
        // neighbours (duplicates merge). Budget must cap every tick, all
        // 10,000 cells must settle exactly once, and a settled world must
        // do zero work forever after.
        const SIDE: i32 = 100;
        const CELLS: usize = (SIDE * SIDE) as usize;
        const BUDGET: usize = 256;
        let mut s = Scheduler::new(config(16, BUDGET, 16, 10));
        s.set_focus(Pos::new(0, 64, 0));
        s.enqueue_fluid(Pos::new(0, 64, 0), 1, 0);

        let mut settled: BTreeSet<Pos> = BTreeSet::new();
        let mut merged = 0usize;
        let mut total_events = 0usize;
        let mut ticks = 0u64;
        while settled.len() < CELLS {
            let report = s.tick();
            ticks += 1;
            assert!(ticks < 10_000, "flood failed to settle");
            assert!(
                report.fluid_fired <= BUDGET,
                "tick {} fired {} fluid events over budget {}",
                report.tick,
                report.fluid_fired,
                BUDGET
            );
            assert!(
                report.fluid_fired > 0,
                "no progress at tick {} with {} cells settled",
                report.tick,
                settled.len()
            );
            for event in report.events.iter() {
                let pos = event.pos();
                assert!(settled.insert(pos), "cell {:?} settled twice", pos);
                total_events += 1;
                for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let n = Pos::new(pos.x + dx, 64, pos.z + dz);
                    if n.x >= 0 && n.x < SIDE && n.z >= 0 && n.z < SIDE && !settled.contains(&n)
                    {
                        if !s.enqueue_fluid(n, 1, 0).was_inserted() {
                            merged += 1;
                        }
                    }
                }
            }
        }
        assert_eq!(total_events, CELLS);
        assert!(merged > 0, "harness must exercise dedup merges");
        assert!(
            ticks >= (CELLS / BUDGET) as u64,
            "budget must actually stretch the flood over ticks ({} ticks)",
            ticks
        );
        assert!(s.is_settled());
        assert_eq!(s.pending_counts().fluid_cells, 0);

        // Zero work once settled.
        for _ in 0..10 {
            let report = s.tick();
            assert!(report.is_empty());
            assert_eq!(report.fluid_backlog, 0);
            assert_eq!(report.node_backlog, 0);
        }
        assert_eq!(s.next_due_tick(), None);
    }

    #[test]
    fn random_tick_budget_interval_and_chance() {
        let mut s = Scheduler::new(config(10, 10, 37, 10));
        for i in 0..5000 {
            s.track_block(Pos::new(i, 64, 0), 7);
        }
        // Every tracked block passes (chance 1/1), every tick (interval 1):
        // the hard budget is the only thing bounding output.
        s.register_random_tick_phased(7, 1, 1, 1, 1).unwrap();
        for _ in 0..5 {
            let report = s.tick();
            assert_eq!(report.random_fired, 37);
            let mut seen = BTreeSet::new();
            for event in report.events.iter() {
                assert!(seen.insert(event.pos()), "duplicate random tick in one tick");
            }
        }

        // Interval gating: fires only every 10 ticks.
        let mut s = Scheduler::new(config(10, 10, 1000, 10));
        for i in 0..100 {
            s.track_block(Pos::new(i, 64, 0), 7);
        }
        s.register_random_tick(7, 10, 1, 1).unwrap();
        for tick in 1..=25 {
            let report = s.tick();
            if tick % 10 == 0 {
                assert_eq!(report.random_fired, 100, "tick {}", tick);
            } else {
                assert_eq!(report.random_fired, 0, "tick {}", tick);
            }
        }

        // Chance 0 never fires; untracking/unregistering stops the lane.
        let mut s = Scheduler::new(config(10, 10, 1000, 10));
        for i in 0..100 {
            s.track_block(Pos::new(i, 64, 0), 7);
        }
        let rule = s.register_random_tick_phased(7, 1, 0, 1, 1).unwrap();
        assert_eq!(s.tick().random_fired, 0);
        assert!(s.unregister_random_tick(rule));
        assert!(!s.unregister_random_tick(rule));
        let rule = s.register_random_tick_phased(7, 1, 1, 1, 1).unwrap();
        for i in 0..100 {
            assert_eq!(s.untrack_block(Pos::new(i, 64, 0)), Some(7));
        }
        assert_eq!(s.tick().random_fired, 0);
        assert!(s.unregister_random_tick(rule));

        // Validation.
        assert!(s.register_random_tick(7, 0, 1, 1).is_err());
        assert!(s.register_random_tick(7, 1, 1, 0).is_err());
        assert!(s.register_random_tick(7, 1, 2, 1).is_err());
    }

    #[test]
    fn random_selection_is_deterministic_and_seed_sensitive() {
        let run = |seed: u64| {
            let mut cfg = config(10, 10, 20, 10);
            cfg.seed = seed;
            let mut s = Scheduler::new(cfg);
            for i in 0..1000 {
                s.track_block(Pos::new(i, 64, 0), 7);
            }
            s.register_random_tick_phased(7, 1, 1, 1, 1).unwrap();
            s.tick()
                .events
                .iter()
                .map(|e| e.pos())
                .collect::<Vec<Pos>>()
        };
        assert_eq!(run(1), run(1));
        assert_ne!(run(1), run(2));
        // Budget selection is not just the lowest coordinates.
        assert!(run(1).iter().any(|p| p.x >= 20));
    }

    #[test]
    fn poll_due_shares_the_tick_budget() {
        let mut s = Scheduler::new(config(3, 3, 3, 10));
        for i in 0..10 {
            s.schedule_node(Pos::new(i, 0, 0), 0, i as Tag);
            s.enqueue_fluid(Pos::new(i, 1, 0), 1, 0);
        }
        // Delay-0 work fires on poll without advancing the clock...
        let polled = s.poll_due();
        assert_eq!(s.now(), 0);
        assert_eq!((polled.node_fired, polled.fluid_fired), (3, 3));
        assert_eq!((polled.node_backlog, polled.fluid_backlog), (7, 7));
        // ...and a second poll in the same tick gets no fresh budget.
        let again = s.poll_due();
        assert!(again.is_empty());
        // The next tick refills the budget.
        let ticked = s.tick();
        assert_eq!((ticked.node_fired, ticked.fluid_fired), (3, 3));
    }

    #[test]
    fn save_load_catchup_is_capped() {
        // Build a busy world, save it, then load it a million ticks later.
        let mut s = Scheduler::new(config(10, 100, 10, 5));
        s.schedule_repeating_node(Pos::new(0, 64, 0), 10, 99).unwrap();
        for i in 0..40 {
            s.schedule_node(Pos::new(i, 64, 1), 1, i as Tag);
        }
        for i in 0..5000 {
            s.enqueue_fluid(Pos::new(i, 64, 2), 1, 1);
        }
        for i in 0..1000 {
            s.track_block(Pos::new(i, 64, 3), 7);
        }
        s.register_random_tick(7, 10, 1, 1).unwrap();

        let saved = s.serialize_text();
        let mut loaded = Scheduler::deserialize_text(&saved).unwrap();
        assert_eq!(loaded.now(), 0);

        let report = loaded.catch_up_to(1_000_000);
        assert_eq!(loaded.now(), 1_000_000);
        assert_eq!(report.processed_ticks(), 5, "catch-up cap is hard");
        assert_eq!(report.skipped_ticks, 1_000_000 - 5);
        for tick_report in report.reports.iter() {
            assert!(tick_report.node_fired <= 10);
            assert!(tick_report.fluid_fired <= 100);
            assert!(tick_report.random_fired <= 10);
        }
        // Fluid: 5 ticks x budget 100, the rest is backlog, not a burst.
        let fluid_total: usize = report.reports.iter().map(|r| r.fluid_fired).sum();
        assert_eq!(fluid_total, 500);
        assert_eq!(loaded.pending_counts().fluid_cells, 4500);
        // Repeating timer coalesced: once for the whole million ticks.
        let repeating = report
            .events()
            .filter(|e| matches!(e, DueEvent::NodeTimer { tag: 99, .. }))
            .count();
        assert_eq!(repeating, 1);
        // Random rule: one coalesced roll for the skipped span on the
        // first processed tick, then normal cadence resumes and its phase
        // boundary lands on the final tick -- two budget-capped rolls
        // total, not one per missed interval (~100k).
        let random_total: usize = report.reports.iter().map(|r| r.random_fired).sum();
        assert_eq!(random_total, 20);
        // Backlog keeps draining at budget rate on normal ticks.
        assert_eq!(loaded.tick().fluid_fired, 100);
        assert_eq!(loaded.pending_counts().fluid_cells, 4400);
    }

    #[test]
    fn text_and_binary_roundtrip_are_canonical() {
        let mut s = Scheduler::new(config(11, 22, 33, 44));
        s.set_focus(Pos::new(-5, 70, 9));
        s.schedule_node(Pos::new(-1, 64, -2), 30, 5);
        s.schedule_repeating_node(Pos::new(3, 64, 3), 20, 6).unwrap();
        s.enqueue_fluid(Pos::new(0, 63, 0), 1, 7);
        s.enqueue_fluid(Pos::new(0, 63, 0), 2, 9);
        s.track_block(Pos::new(8, 64, 8), 7);
        s.track_block(Pos::new(9, 64, 8), 8);
        s.register_random_tick(7, 100, 1, 16).unwrap();
        s.tick();
        s.tick();

        let text = s.serialize_text();
        let from_text = Scheduler::deserialize_text(&text).unwrap();
        assert_eq!(from_text.serialize_text(), text);
        assert_eq!(from_text.now(), s.now());
        assert_eq!(from_text.focus(), s.focus());
        assert_eq!(from_text.pending_counts(), s.pending_counts());

        let binary = s.serialize_binary();
        let from_binary = Scheduler::deserialize_binary(&binary).unwrap();
        assert_eq!(from_binary.serialize_binary(), binary);
        assert_eq!(from_binary.serialize_text(), text);

        // Both loads continue identically (RNG state included).
        let mut a = from_text;
        let mut b = from_binary;
        for _ in 0..30 {
            assert_eq!(a.tick().events, b.tick().events);
        }
    }

    #[test]
    fn deserialize_rejects_corrupt_input() {
        assert!(Scheduler::deserialize_text("").is_err());
        assert!(Scheduler::deserialize_text("argutus-scheduler 2\nend\n").is_err());
        assert!(Scheduler::deserialize_text("argutus-scheduler 1\nbogus 1\nend\n").is_err());
        assert!(Scheduler::deserialize_text("argutus-scheduler 1\ntick nope\nend\n").is_err());
        assert!(Scheduler::deserialize_text("argutus-scheduler 1\ntick 5\n").is_err());
        // Duplicate (pos, tag).
        let dup = "argutus-scheduler 1\nnode 1 5 1 0 0 0 7 0\nnode 2 6 2 0 0 0 7 0\nend\n";
        assert!(Scheduler::deserialize_text(dup).is_err());

        assert!(Scheduler::deserialize_binary(b"").is_err());
        assert!(Scheduler::deserialize_binary(b"ARGSCH02").is_err());
        let mut s = Scheduler::default();
        s.schedule_node(Pos::ORIGIN, 5, 1);
        let mut bytes = s.serialize_binary();
        bytes.truncate(bytes.len() - 3);
        assert!(Scheduler::deserialize_binary(&bytes).is_err());
        let mut bytes = s.serialize_binary();
        bytes.push(0);
        assert!(Scheduler::deserialize_binary(&bytes).is_err());
    }

    #[test]
    fn chunk_extract_merge_and_catchup() {
        let mut s = Scheduler::new(config(10, 10, 10, 5));
        // Chunk column (0,0) vs (1,0); negative coords floor correctly.
        s.schedule_node(Pos::new(1, 64, 1), 5, 1);
        s.schedule_node(Pos::new(17, 64, 1), 5, 2);
        s.enqueue_fluid(Pos::new(2, 64, 2), 1, 5);
        s.enqueue_fluid(Pos::new(18, 64, 2), 1, 5);
        s.track_block(Pos::new(3, 64, 3), 7);
        s.track_block(Pos::new(-1, 64, 3), 7); // chunk (-1, 0)
        s.register_random_tick(7, 10, 1, 1).unwrap();

        let extracted = s.extract_chunk(0, 0);
        assert_eq!(
            s.pending_counts(),
            PendingCounts {
                node_timers: 1,
                fluid_cells: 1,
                tracked_blocks: 1,
                random_rules: 1
            }
        );
        assert_eq!(
            extracted.pending_counts(),
            PendingCounts {
                node_timers: 1,
                fluid_cells: 1,
                tracked_blocks: 1,
                random_rules: 0
            }
        );

        // Chunk sits unloaded (serialized) while the world runs far ahead.
        let saved = extracted.serialize_text();
        let _ = s.catch_up_to(100_000);
        let reloaded = Scheduler::deserialize_text(&saved).unwrap();
        let (merged, caught_up) = s.merge_and_catch_up(reloaded, 100_000);
        assert_eq!(merged.node_added, 1);
        assert_eq!(merged.fluid_added, 1);
        assert_eq!(merged.tracked_added, 1);
        assert_eq!(merged.overdue_node, 1);
        assert_eq!(merged.overdue_fluid, 1);
        assert_eq!(merged.conflicts, 0);
        // Already at target: no catch-up ticks; overdue work fires on the
        // next normal tick, inside budget, exactly once.
        assert_eq!(caught_up.processed_ticks(), 0);
        let report = s.tick();
        assert_eq!(node_tags(&report), vec![1]);
        assert_eq!(report.fluid_fired, 1);
        assert_eq!(s.tracked_block(Pos::new(3, 64, 3)), Some(7));
        assert!(s.is_settled());
    }

    #[test]
    fn merge_conflicts_keep_active_state_and_remint_timer_ids() {
        let mut active = Scheduler::new(config(10, 10, 10, 5));
        active.schedule_node(Pos::new(0, 0, 0), 50, 1); // id 1
        active.track_block(Pos::new(0, 0, 0), 7);
        active.enqueue_fluid(Pos::new(1, 0, 0), 1, 50);

        let mut incoming = Scheduler::new(config(10, 10, 10, 5));
        incoming.schedule_node(Pos::new(0, 0, 0), 1, 1); // same (pos,tag), id 1
        incoming.schedule_node(Pos::new(2, 0, 0), 1, 2); // id 2, no conflict
        incoming.track_block(Pos::new(0, 0, 0), 8); // different block
        incoming.enqueue_fluid(Pos::new(1, 0, 0), 1, 1); // merges, earlier due

        let report = active.merge(incoming);
        assert_eq!(report.node_added, 1);
        assert_eq!(report.fluid_merged, 1);
        assert_eq!(report.conflicts, 2);
        // Active timer kept its later due; fluid took the earlier due.
        assert_eq!(active.peek_node(Pos::new(0, 0, 0), 1).unwrap().due_tick, 50);
        assert_eq!(active.peek_fluid(Pos::new(1, 0, 0), 1).unwrap().due_tick, 1);
        assert_eq!(active.tracked_block(Pos::new(0, 0, 0)), Some(7));
    }

    #[test]
    fn config_validation_and_zero_budgets_pause_lanes() {
        let mut bad = config(1, 1, 1, 0);
        assert!(Scheduler::try_new(bad).is_err());
        bad.max_catchup_ticks = 1;
        assert!(Scheduler::try_new(bad).is_ok());

        let mut s = Scheduler::new(config(0, 0, 0, 5));
        s.schedule_node(Pos::ORIGIN, 1, 1);
        s.enqueue_fluid(Pos::new(1, 0, 0), 1, 1);
        let report = s.tick();
        assert!(report.is_empty(), "zero budget pauses, never unlimits");
        assert_eq!((report.node_backlog, report.fluid_backlog), (1, 1));
        assert!(!s.is_settled());
        // Raising the budget resumes draining the same backlog.
        s.set_config(config(10, 10, 10, 5)).unwrap();
        let report = s.tick();
        assert_eq!((report.node_fired, report.fluid_fired), (1, 1));
        assert!(s.is_settled());
    }
}
