//! Native trade logistics and finite money. Resource inventory remains in
//! Economy::stock; in-transit cargo is held exactly once in Shipment.
use crate::{
    diplomacy::Relations, map::Map, Activity, CombatDuty, Commodity, EventKind, NationPolicy,
    Navigation, RelationStatus, Resident, Stock, Tribe,
};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
mod organizations;
pub use organizations::{Organization, OrganizationKind, ProcessRecipe};
const GOODS: [Commodity; 4] = [
    Commodity::Food,
    Commodity::Wood,
    Commodity::Stone,
    Commodity::Planks,
];
const MAX_SHIPMENTS: usize = 32;
const MAX_ROADS: usize = 2048;
const MAX_PATH: usize = 64;
const MAX_SEARCH: usize = 4096;
const HISTORY: usize = 128;
const MAX_MONEY: u64 = 1_000_000;
type Point = (u32, u32);
type Wallet = BTreeMap<u64, u64>;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarketPolicy {
    #[default]
    Open,
    Licensed,
    Embargo,
}
impl MarketPolicy {
    fn is_open(&self) -> bool {
        *self == Self::Open
    }
}
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarketRoute {
    #[default]
    Unclassified,
    Regional,
    International,
    Unlicensed,
}
impl MarketRoute {
    fn is_unclassified(&self) -> bool {
        *self == Self::Unclassified
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MarketEventKind {
    Dispatched,
    Delivered,
    Returning,
    Returned,
    CargoLost,
    CurrencyIssued,
    TaxCollected,
    WagePaid,
    BankDeposit,
    LoanIssued,
    LoanRepaid,
    LoanOverdue,
    Exchange,
    EstateTransferred,
    ReliefFunded,
    RoadBuilt,
    RoadLost,
    TransportBuilt,
    TransportMaterial,
    OrganizationFounded,
    OrganizationBought,
    OrganizationSold,
    OrganizationProcessed,
    OrganizationInput,
    OrganizationInvented,
    OrganizationLeaderChanged,
    OrganizationFee,
    TaxRateChanged,
    MarketPolicyChanged,
    UnlicensedDispatched,
    UnlicensedIntercepted,
    Provisioned,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MarketEvent {
    pub tick: u64,
    pub kind: MarketEventKind,
    pub from: u64,
    pub to: u64,
    pub shipment: Option<u64>,
    pub item: Option<Commodity>,
    pub amount: u64,
    pub currency: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub organization: Option<OrganizationKind>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub consideration: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub route: Option<MarketRoute>,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Loan {
    pub principal: u64,
    pub interest: u64,
    pub due: u64,
    pub overdue: bool,
}
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct MarketTown {
    pub completed_trades: u64,
    pub price: Stock,
    pub issued: u64,
    pub wallet: Wallet,
    pub treasury: Wallet,
    pub bank: u64,
    pub loan: Option<Loan>,
    pub tax_basis_points: u16,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tax_override: Option<u16>,
    #[serde(default, skip_serializing_if = "MarketPolicy::is_open")]
    pub market_policy: MarketPolicy,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub policy_override: Option<MarketPolicy>,
    pub citizen_wallets: BTreeMap<u64, Wallet>,
    #[serde(default, skip_serializing_if = "BTreeSet::is_empty")]
    pub transport_kits: BTreeSet<u64>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub organizations: Vec<Organization>,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CargoEnd {
    Returned,
    Lost,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Cargo {
    pub owner: u64,
    pub receiver: u64,
    pub carrier: u64,
    pub item: Commodity,
    pub count: u16,
    pub position: Point,
    pub path: VecDeque<Point>,
    pub arrived: bool,
    pub terminal: Option<CargoEnd>,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum Payment {
    Barter { cargo: Cargo },
    Coins { currency: u64, amount: u64 },
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Shipment {
    pub id: u64,
    pub cargo: Cargo,
    pub payment: Payment,
    pub returning: bool,
    pub started: u64,
    #[serde(default, skip_serializing_if = "MarketRoute::is_unclassified")]
    pub market_route: MarketRoute,
}
/// A funded, physical road cell constructed by an actual resident.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RoadSegment {
    pub position: Point,
    pub owner: u64,
    pub builder: u64,
    pub built_tick: u64,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Commerce {
    pub towns: BTreeMap<u64, MarketTown>,
    pub shipments: Vec<Shipment>,
    pub history: VecDeque<MarketEvent>,
    pub next_id: u64,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    roads: Vec<RoadSegment>,
}
impl Default for Commerce {
    fn default() -> Self {
        Self {
            towns: BTreeMap::new(),
            shipments: Vec::new(),
            history: VecDeque::new(),
            next_id: 1,
            roads: Vec::new(),
        }
    }
}
fn point(t: &Tribe) -> Point {
    (t.x, t.y)
}
fn dist(a: Point, b: Point) -> u32 {
    a.0.abs_diff(b.0) + a.1.abs_diff(b.1)
}
fn read(w: &Wallet, c: u64) -> u64 {
    w.get(&c).copied().unwrap_or(0)
}
fn credit(w: &mut Wallet, c: u64, a: u64) {
    if a > 0 {
        *w.entry(c).or_default() += a;
    }
}
fn debit(w: &mut Wallet, c: u64, a: u64) -> bool {
    let before = read(w, c);
    if before < a {
        return false;
    }
    if before == a {
        w.remove(&c);
    } else {
        w.insert(c, before - a);
    }
    true
}
fn path(map: &Map, from: Point, to: Point) -> Option<VecDeque<Point>> {
    if !map.passable(from.0, from.1)
        || !map.passable(to.0, to.1)
        || dist(from, to) > MAX_PATH as u32
    {
        return None;
    }
    let mut seen = BTreeMap::from([(from, from)]);
    let mut q = VecDeque::from([from]);
    while let Some(p) = q.pop_front() {
        if p == to {
            let mut out = VecDeque::new();
            let mut at = to;
            while at != from {
                out.push_front(at);
                at = *seen.get(&at)?;
                if out.len() > MAX_PATH {
                    return None;
                }
            }
            return Some(out);
        }
        for n in crate::foraging::neighbors(p).into_iter().flatten() {
            if map.passable(n.0, n.1)
                && !seen.contains_key(&n)
                && seen.len() < MAX_SEARCH
                && dist(n, to) <= MAX_PATH as u32
            {
                seen.insert(n, p);
                q.push_back(n);
            }
        }
    }
    None
}
fn carrier(residents: &[Resident], t: &Tribe, used: &BTreeSet<u64>) -> Option<(u64, Point)> {
    residents
        .iter()
        .filter(|r| {
            r.tribe_id == Some(t.id)
                && r.is_adult()
                && r.health > 0
                && r.energy >= 36
                && r.hunger < 55
                && r.combat_duty == CombatDuty::Civilian
                && !used.contains(&r.id)
                && dist((r.x, r.y), point(t)) <= 4
        })
        .min_by_key(|r| (dist((r.x, r.y), point(t)), r.id))
        .map(|r| (r.id, (r.x, r.y)))
}
fn leg(
    map: &Map,
    residents: &[Resident],
    from: &Tribe,
    to: &Tribe,
    item: Commodity,
    count: u16,
    used: &BTreeSet<u64>,
) -> Option<Cargo> {
    let (carrier, pos) = carrier(residents, from, used)?;
    Some(Cargo {
        owner: from.id,
        receiver: to.id,
        carrier,
        item,
        count,
        position: pos,
        path: path(map, pos, point(to))?,
        arrived: pos == point(to),
        terminal: None,
    })
}
fn move_leg(
    c: &mut Cargo,
    map: &Map,
    tribes: &[Tribe],
    residents: &mut [Resident],
    returning: bool,
    travel: (&[RoadSegment], bool),
    events: &mut Vec<EventKind>,
) -> bool {
    let (roads, equipped) = travel;
    if c.arrived || c.terminal.is_some() {
        return true;
    }
    let dest = point(&tribes[(if returning { c.owner } else { c.receiver }) as usize - 1]);
    let Some(r) = residents.iter_mut().find(|r| {
        r.id == c.carrier
            && r.tribe_id == Some(c.owner)
            && r.health > 0
            && r.combat_duty == CombatDuty::Civilian
            && r.hunger < 80
            && r.energy >= 12
    }) else {
        return false;
    };
    let p = (r.x, r.y);
    if p != c.position
        || c.path
            .front()
            .is_some_and(|n| !map.passable(n.0, n.1) || dist(p, *n) != 1)
        || c.path.back().copied().unwrap_or(p) != dest
    {
        let Some(route) = path(map, p, dest) else {
            return false;
        };
        c.path = route;
        c.position = p;
    }
    // The handcart travels with its actual resident. A connected paved
    // route allows a second adjacent step, never a teleport to the endpoint.
    let paved = |p: Point| roads.binary_search_by_key(&p, |r| r.position).is_ok();
    let steps = if equipped && paved(c.position) && c.path.front().is_some_and(|p| paved(*p)) {
        2
    } else {
        1
    };
    for step in 0..steps {
        let Some(&next) = c.path.front() else { break };
        if !map.passable(next.0, next.1)
            || dist(c.position, next) != 1
            || (step > 0 && !paved(next))
        {
            break;
        }
        c.path.pop_front();
        r.x = next.0;
        r.y = next.1;
        r.nav = Navigation::default();
        r.activity = Activity::Working;
        if !paved(next) {
            r.energy = r.energy.saturating_sub(1);
        }
        c.position = next;
        events.push(EventKind::Moved {
            id: r.id,
            x: next.0,
            y: next.1,
        });
    }
    c.arrived = c.position == dest;
    true
}
fn base_tax(policy: NationPolicy) -> u16 {
    match policy {
        NationPolicy::Subsistence => 500,
        NationPolicy::Craft => 1000,
        NationPolicy::Territorial => 1500,
    }
}
fn target_stock(item: Commodity, living: usize) -> u32 {
    match item {
        Commodity::Food => (living as u32).clamp(5, 20),
        Commodity::Wood | Commodity::Stone => 8,
        Commodity::Planks => 5,
    }
}
fn price(stock: u32, target: u32) -> u32 {
    (1 + target.saturating_mul(2) / (stock + 1)).clamp(1, 24)
}
fn prices(t: &Tribe, living: usize) -> Stock {
    Stock {
        food: price(t.economy.stock.food, target_stock(Commodity::Food, living)),
        wood: price(t.economy.stock.wood, 8),
        stone: price(t.economy.stock.stone, 8),
        planks: price(t.economy.stock.planks, 5),
    }
}
fn event(
    tick: u64,
    kind: MarketEventKind,
    parties: (u64, u64),
    shipment: Option<u64>,
    item: Option<Commodity>,
    amount: u64,
    currency: Option<u64>,
) -> MarketEvent {
    MarketEvent {
        tick,
        kind,
        from: parties.0,
        to: parties.1,
        shipment,
        item,
        amount,
        currency,
        organization: None,
        consideration: None,
        route: None,
    }
}
impl Commerce {
    pub(crate) fn has_market_institutions(&self) -> bool {
        self.towns.values().any(|t| {
            !t.organizations.is_empty()
                || t.tax_override.is_some()
                || t.policy_override.is_some()
                || !t.market_policy.is_open()
        }) || self
            .shipments
            .iter()
            .any(|s| !s.market_route.is_unclassified())
            || self.history.iter().any(|e| {
                e.organization.is_some()
                    || e.route.is_some()
                    || matches!(
                        e.kind,
                        MarketEventKind::TaxRateChanged
                            | MarketEventKind::MarketPolicyChanged
                            | MarketEventKind::UnlicensedIntercepted
                    )
            })
    }
    pub(crate) fn configure_market(&mut self, id: u64, policy: Option<MarketPolicy>, tick: u64) {
        let town = self.towns.entry(id).or_default();
        town.policy_override = policy;
        town.market_policy = policy.unwrap_or_default();
        let e = event(
            tick,
            MarketEventKind::MarketPolicyChanged,
            (id, id),
            None,
            None,
            town.market_policy as u64,
            None,
        );
        if self.history.len() >= HISTORY {
            self.history.pop_front();
        }
        self.history.push_back(e);
    }
    pub(crate) fn configure_tax(
        &mut self,
        id: u64,
        policy: NationPolicy,
        rate: Option<u16>,
        tick: u64,
    ) {
        let town = self.towns.entry(id).or_default();
        town.tax_override = rate;
        town.tax_basis_points = rate.unwrap_or_else(|| base_tax(policy));
        let e = event(
            tick,
            MarketEventKind::TaxRateChanged,
            (id, id),
            None,
            None,
            u64::from(town.tax_basis_points),
            None,
        );
        if self.history.len() >= HISTORY {
            self.history.pop_front();
        }
        self.history.push_back(e);
    }
    pub(crate) fn has_infrastructure(&self) -> bool {
        !self.roads.is_empty()
            || self.towns.values().any(|t| !t.transport_kits.is_empty())
            || self.history.iter().any(|e| {
                matches!(
                    e.kind,
                    MarketEventKind::RoadBuilt
                        | MarketEventKind::RoadLost
                        | MarketEventKind::TransportBuilt
                        | MarketEventKind::TransportMaterial
                )
            })
    }
    fn equipped(&self, cargo: &Cargo) -> bool {
        self.towns
            .get(&cargo.owner)
            .is_some_and(|t| t.transport_kits.contains(&cargo.carrier))
    }

    pub(crate) fn active_carriers(&self) -> BTreeSet<u64> {
        self.shipments
            .iter()
            .flat_map(|s| {
                std::iter::once(s.cargo.carrier).chain(match &s.payment {
                    Payment::Barter { cargo } => Some(cargo.carrier),
                    _ => None,
                })
            })
            .collect()
    }

    pub fn roads(&self) -> &[RoadSegment] {
        &self.roads
    }

    fn road_site(map: &Map, tribes: &[Tribe], p: Point) -> bool {
        map.passable(p.0, p.1)
            && map
                .tile(p.0, p.1)
                .is_some_and(|tile| tile.deposit.is_none())
            && !tribes.iter().any(|t| point(t) == p)
            && crate::footprint::building_at(tribes, p.0, p.1).is_none()
    }

    fn build_road(
        &mut self,
        travel: (&Cargo, Point),
        map: &Map,
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        let (cargo, before) = travel;
        let p = cargo.position;
        if before == p
            || !tick.is_multiple_of(12)
            || self.roads.len() >= MAX_ROADS
            || !Self::road_site(map, tribes, p)
        {
            return;
        }
        let Err(index) = self.roads.binary_search_by_key(&p, |r| r.position) else {
            return;
        };
        let Some(owner) = tribes.iter_mut().find(|t| t.id == cargo.owner) else {
            return;
        };
        if owner.economy.stock.stone < 9 {
            return;
        }
        let Some(worker) = residents.iter_mut().find(|r| {
            r.id == cargo.carrier
                && r.tribe_id == Some(cargo.owner)
                && (r.x, r.y) == p
                && r.health > 0
                && r.is_adult()
                && r.energy >= 20
        }) else {
            return;
        };
        owner.economy.stock.stone -= 1;
        worker.energy -= 3;
        self.roads.insert(
            index,
            RoadSegment {
                position: p,
                owner: cargo.owner,
                builder: cargo.carrier,
                built_tick: tick,
            },
        );
        self.record(
            event(
                tick,
                MarketEventKind::RoadBuilt,
                (cargo.owner, cargo.owner),
                None,
                Some(Commodity::Stone),
                1,
                None,
            ),
            events,
        );
    }

    fn record(&mut self, e: MarketEvent, events: &mut Vec<EventKind>) {
        if self.history.len() >= HISTORY {
            self.history.pop_front();
        }
        self.history.push_back(e.clone());
        events.push(EventKind::Market { event: e });
    }
    pub fn money_conserved(&self) -> bool {
        let mut totals: BTreeMap<u64, u128> = BTreeMap::new();
        for (&id, t) in &self.towns {
            for (&c, &n) in t
                .wallet
                .iter()
                .chain(&t.treasury)
                .chain(t.citizen_wallets.values().flat_map(|w| w.iter()))
                .chain(t.organizations.iter().flat_map(|o| o.funds.iter()))
            {
                *totals.entry(c).or_default() += u128::from(n);
            }
            *totals.entry(id).or_default() += u128::from(t.bank);
        }
        for s in &self.shipments {
            if let Payment::Coins { currency, amount } = s.payment {
                *totals.entry(currency).or_default() += u128::from(amount);
            }
        }
        totals.iter().all(|(&c, &n)| {
            self.towns
                .get(&c)
                .is_some_and(|t| n == u128::from(t.issued))
        }) && self
            .towns
            .iter()
            .all(|(id, t)| totals.get(id).copied().unwrap_or(0) == u128::from(t.issued))
    }
    pub(crate) fn valid(&self, map: &Map, tribes: &[Tribe], tick: u64, next_resident: u64) -> bool {
        let town_exists = |id: u64| id > 0 && id <= tribes.len() as u64;
        let mut courier = BTreeSet::new();
        let mut busy = BTreeSet::new();
        let mut check_cargo = |c: &Cargo, returning: bool| {
            let mut prev = c.position;
            town_exists(c.owner)
                && town_exists(c.receiver)
                && c.owner != c.receiver
                && c.carrier > 0
                && c.carrier < next_resident
                && courier.insert(c.carrier)
                && (c.terminal.is_none() || returning)
                && (c.terminal != Some(CargoEnd::Returned) || c.arrived)
                && (!c.arrived
                    || (c.path.is_empty()
                        && c.position
                            == point(
                                &tribes
                                    [(if returning { c.owner } else { c.receiver }) as usize - 1],
                            )))
                && c.path.back().is_none_or(|p| {
                    *p == point(
                        &tribes[(if returning { c.owner } else { c.receiver }) as usize - 1],
                    )
                })
                && c.count > 0
                && c.count <= 12
                && map.contains(c.position.0, c.position.1)
                && c.path.len() <= MAX_PATH
                && c.path.iter().all(|p| {
                    let ok = map.contains(p.0, p.1) && dist(*p, prev) == 1;
                    prev = *p;
                    ok
                })
        };
        self.towns.len() <= tribes.len()
            && self.next_id > 0
            && self.next_id < (1 << 53)
            && self.roads.len() <= MAX_ROADS
            && self
                .roads
                .windows(2)
                .all(|pair| pair[0].position < pair[1].position)
            && self.roads.iter().all(|r| {
                town_exists(r.owner)
                    && r.builder > 0
                    && r.builder < next_resident
                    && r.built_tick <= tick
                    && map.contains(r.position.0, r.position.1)
            })
            && self.shipments.len() <= MAX_SHIPMENTS
            && self.history.len() <= HISTORY
            && self.money_conserved()
            && self.towns.iter().all(|(&id, t)| {
                let mut members = BTreeSet::new();
                town_exists(id)
                    && t.organizations
                        .iter()
                        .flat_map(|o| o.members.iter())
                        .all(|r| members.insert(*r))
                    && (t.issued == 0
                        || ((100..=500).contains(&t.issued) && (t.issued - 100).is_multiple_of(20)))
                    && t.tax_basis_points <= 2000
                    && t.tax_override
                        .is_none_or(|rate| rate <= 2000 && rate == t.tax_basis_points)
                    && t.policy_override
                        .is_none_or(|policy| policy == t.market_policy)
                    && t.wallet.len() <= tribes.len()
                    && t.treasury.len() <= tribes.len()
                    && t.organizations.len() <= 3
                    && t.organizations.windows(2).all(|o| o[0].kind < o[1].kind)
                    && t.organizations
                        .iter()
                        .all(|o| o.valid(tick, next_resident, tribes.len()))
                    && t.transport_kits.len() <= 1
                    && t.transport_kits.iter().all(|&r| r > 0 && r < next_resident)
                    && t.citizen_wallets.len() <= crate::POPULATION_LIMIT
                    && t.citizen_wallets
                        .iter()
                        .all(|(&r, w)| r > 0 && r < next_resident && w.len() <= tribes.len())
                    && t.loan.as_ref().is_none_or(|l| {
                        l.principal > 0
                            && l.principal <= MAX_MONEY
                            && l.interest <= MAX_MONEY
                            && l.due <= tick.saturating_add(240)
                    })
            })
            && self.shipments.windows(2).all(|p| p[0].id < p[1].id)
            && self.shipments.iter().all(|s| {
                s.id > 0
                    && s.id < self.next_id
                    && s.started <= tick
                    && busy.insert(s.cargo.owner)
                    && busy.insert(s.cargo.receiver)
                    && (s.market_route != MarketRoute::Unlicensed
                        || s.cargo.item == Commodity::Food)
                    && check_cargo(&s.cargo, s.returning)
                    && match &s.payment {
                        Payment::Coins { currency, amount } => {
                            *currency == s.cargo.receiver
                                && *amount <= MAX_MONEY
                                && ((*amount == 0) == s.returning)
                        }
                        Payment::Barter { cargo } => {
                            cargo.owner == s.cargo.receiver
                                && cargo.receiver == s.cargo.owner
                                && cargo.item != s.cargo.item
                                && check_cargo(cargo, s.returning)
                        }
                    }
            })
            && self.history.iter().all(|e| {
                e.tick <= tick
                    && town_exists(e.from)
                    && town_exists(e.to)
                    && e.amount <= MAX_MONEY
                    && e.shipment.is_none_or(|id| id > 0 && id < self.next_id)
                    && e.currency.is_none_or(town_exists)
                    && e.consideration.is_none_or(|a| a <= MAX_MONEY)
            })
            && self
                .history
                .iter()
                .zip(self.history.iter().skip(1))
                .all(|(a, b)| a.tick <= b.tick)
    }
    fn cancel(&mut self, s: &mut Shipment, tick: u64, events: &mut Vec<EventKind>) {
        if s.returning {
            return;
        }
        s.returning = true;
        s.cargo.arrived = false;
        s.cargo.path.clear();
        match &mut s.payment {
            Payment::Coins { currency, amount } => {
                credit(
                    &mut self.towns.entry(s.cargo.receiver).or_default().wallet,
                    *currency,
                    *amount,
                );
                *amount = 0;
            }
            Payment::Barter { cargo } => {
                cargo.arrived = false;
                cargo.path.clear();
            }
        }
        self.record(
            event(
                tick,
                MarketEventKind::Returning,
                (s.cargo.owner, s.cargo.receiver),
                Some(s.id),
                Some(s.cargo.item),
                u64::from(s.cargo.count),
                None,
            ),
            events,
        );
    }
    fn restore_cargo(
        &mut self,
        c: &mut Cargo,
        tick: u64,
        id: u64,
        tribes: &mut [Tribe],
        events: &mut Vec<EventKind>,
    ) -> bool {
        if c.terminal.is_some() {
            return true;
        }
        if !c.arrived {
            return false;
        }
        let t = &mut tribes[c.owner as usize - 1];
        let cap = t.economy.capacity();
        if t.economy
            .stock
            .add(c.item, u32::from(c.count), cap)
            .is_none()
        {
            return false;
        }
        c.terminal = Some(CargoEnd::Returned);
        self.record(
            event(
                tick,
                MarketEventKind::Returned,
                (c.owner, c.receiver),
                Some(id),
                Some(c.item),
                u64::from(c.count),
                None,
            ),
            events,
        );
        true
    }
    fn loss(&mut self, c: &mut Cargo, tick: u64, id: u64, events: &mut Vec<EventKind>) {
        if c.terminal.is_none() {
            c.terminal = Some(CargoEnd::Lost);
            self.record(
                event(
                    tick,
                    MarketEventKind::CargoLost,
                    (c.owner, c.receiver),
                    Some(id),
                    Some(c.item),
                    u64::from(c.count),
                    None,
                ),
                events,
            );
        }
    }
    fn settle(
        &mut self,
        s: &Shipment,
        tick: u64,
        tribes: &mut [Tribe],
        events: &mut Vec<EventKind>,
    ) -> bool {
        let a = (s.cargo.owner - 1) as usize;
        let b = (s.cargo.receiver - 1) as usize;
        let mut sa = tribes[a].economy.stock;
        let mut sb = tribes[b].economy.stock;
        if sb
            .add(
                s.cargo.item,
                u32::from(s.cargo.count),
                tribes[b].economy.capacity(),
            )
            .is_none()
        {
            return false;
        }
        if let Payment::Barter { cargo } = &s.payment {
            if sa
                .add(
                    cargo.item,
                    u32::from(cargo.count),
                    tribes[a].economy.capacity(),
                )
                .is_none()
            {
                return false;
            }
        }
        tribes[a].economy.stock = sa;
        tribes[b].economy.stock = sb;
        if let Payment::Coins { currency, amount } = s.payment {
            let town = self.towns.entry(s.cargo.owner).or_default();
            let tax = amount * u64::from(town.tax_basis_points) / 10_000;
            let wage = (amount - tax).min(1);
            credit(&mut town.treasury, currency, tax);
            credit(&mut town.wallet, currency, amount - tax - wage);
            if wage > 0 {
                credit(
                    town.citizen_wallets.entry(s.cargo.carrier).or_default(),
                    currency,
                    wage,
                );
            }
            if tax > 0 {
                self.record(
                    event(
                        tick,
                        MarketEventKind::TaxCollected,
                        (s.cargo.receiver, s.cargo.owner),
                        Some(s.id),
                        None,
                        tax,
                        Some(currency),
                    ),
                    events,
                );
            }
            if wage > 0 {
                self.record(
                    event(
                        tick,
                        MarketEventKind::WagePaid,
                        (s.cargo.owner, s.cargo.owner),
                        Some(s.id),
                        None,
                        wage,
                        Some(currency),
                    ),
                    events,
                );
            }
        }
        for id in [s.cargo.owner, s.cargo.receiver] {
            let t = self.towns.entry(id).or_default();
            t.completed_trades = t.completed_trades.saturating_add(1);
        }
        self.record(
            event(
                tick,
                MarketEventKind::Delivered,
                (s.cargo.owner, s.cargo.receiver),
                Some(s.id),
                Some(s.cargo.item),
                u64::from(s.cargo.count),
                None,
            ),
            events,
        );
        if let Payment::Barter { cargo } = &s.payment {
            self.record(
                event(
                    tick,
                    MarketEventKind::Delivered,
                    (cargo.owner, cargo.receiver),
                    Some(s.id),
                    Some(cargo.item),
                    u64::from(cargo.count),
                    None,
                ),
                events,
            );
        }
        true
    }
    fn finance(
        &mut self,
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        let busy: BTreeSet<_> = self
            .shipments
            .iter()
            .flat_map(|s| {
                let other = match &s.payment {
                    Payment::Barter { cargo } => Some(cargo.carrier),
                    _ => None,
                };
                std::iter::once(s.cargo.carrier).chain(other)
            })
            .collect();
        let mut tools_built = Vec::new();
        for tribe in tribes.iter_mut() {
            let id = tribe.id;
            let living = residents
                .iter()
                .filter(|r| r.tribe_id == Some(id) && r.health > 0)
                .count();
            if living == 0 || !tribe.economy.settlement {
                continue;
            }
            let town = self.towns.entry(id).or_default();
            let mut finance_events = Vec::new();
            town.transport_kits.retain(|id| {
                residents
                    .iter()
                    .any(|r| r.id == *id && r.health > 0 && r.tribe_id == Some(tribe.id))
            });
            if town.completed_trades > 0
                && town.transport_kits.is_empty()
                && tribe.economy.workshop
                && tribe.economy.stock.planks >= 2
                && tribe.economy.stock.wood >= 2
            {
                if let Some((holder, _)) = carrier(residents, tribe, &busy) {
                    if let Some(worker) = residents.iter_mut().find(|r| r.id == holder) {
                        worker.energy = worker.energy.saturating_sub(4);
                        worker.activity = Activity::Working;
                        tribe.economy.stock.planks -= 2;
                        tribe.economy.stock.wood -= 1;
                        town.transport_kits.insert(holder);
                        tools_built.push(id);
                    }
                }
            }
            // A deceased citizen's existing coins go into the treasury, not out of existence.
            let dead: Vec<_> = town
                .citizen_wallets
                .keys()
                .filter(|id| !residents.iter().any(|r| r.id == **id && r.health > 0))
                .copied()
                .collect();
            for resident in dead {
                if let Some(wallet) = town.citizen_wallets.remove(&resident) {
                    for (currency, amount) in wallet {
                        credit(&mut town.treasury, currency, amount);
                        finance_events.push((MarketEventKind::EstateTransferred, currency, amount));
                    }
                }
            }
            town.price = prices(tribe, living);
            let Some(nation) = tribe.economy.nation else {
                for (kind, currency, amount) in finance_events {
                    self.record(
                        event(
                            tick,
                            kind,
                            (id, id),
                            None,
                            None,
                            amount,
                            (!matches!(
                                kind,
                                MarketEventKind::TaxRateChanged
                                    | MarketEventKind::MarketPolicyChanged
                            ))
                            .then_some(currency),
                        ),
                        events,
                    );
                }
                continue;
            };
            let previous_market = town.market_policy;
            town.market_policy = town.policy_override.unwrap_or_else(|| {
                if nation.policy == NationPolicy::Territorial && tribe.economy.stock.stone < 8 {
                    MarketPolicy::Licensed
                } else {
                    MarketPolicy::Open
                }
            });
            if previous_market != town.market_policy {
                finance_events.push((
                    MarketEventKind::MarketPolicyChanged,
                    id,
                    town.market_policy as u64,
                ));
            }
            let previous_tax = town.tax_basis_points;
            let base = base_tax(nation.policy);
            town.tax_basis_points = town.tax_override.unwrap_or_else(|| {
                // Native fiscal policy adjusts only after economic evidence,
                // and never overwrites an explicit player-selected rate.
                if town.issued > 0 && town.completed_trades >= 2 {
                    if tribe.economy.stock.food < target_stock(Commodity::Food, living) {
                        return base.min(500);
                    }
                    if read(&town.treasury, id) < 10 {
                        return (base + 250).min(2000);
                    }
                }
                base
            });
            if town.tax_basis_points != previous_tax {
                finance_events.push((
                    MarketEventKind::TaxRateChanged,
                    id,
                    u64::from(town.tax_basis_points),
                ));
            }
            if town.issued == 0 && town.completed_trades > 0 && tribe.economy.stock.stone >= 3 {
                tribe.economy.stock.stone -= 2;
                town.issued = 100;
                credit(&mut town.wallet, id, 45);
                credit(&mut town.treasury, id, 35);
                town.bank = 20;
                self.record(
                    event(
                        tick,
                        MarketEventKind::CurrencyIssued,
                        (id, id),
                        None,
                        None,
                        100,
                        Some(id),
                    ),
                    events,
                );
            } else {
                // Fiscal relief is a transfer of existing public funds. It does not
                // spawn food or change the world's actual resource inventory.
                if town.issued > 0
                    && tick.is_multiple_of(120)
                    && tribe.economy.stock.food < target_stock(Commodity::Food, living)
                    && read(&town.treasury, id) >= 15
                    && debit(&mut town.treasury, id, 5)
                {
                    credit(&mut town.wallet, id, 5);
                    finance_events.push((MarketEventKind::ReliefFunded, id, 5));
                }
                // A bounded monetary reform is motivated by persistent trade and
                // a shortage of own liquid funds; physical minting consumes stone.
                if town.issued > 0
                    && town.issued < 500
                    && tick.is_multiple_of(120)
                    && town.completed_trades >= 3
                    && town.loan.is_none()
                    && read(&town.wallet, id) + town.bank < 10
                    && tribe.economy.stock.stone >= 4
                {
                    tribe.economy.stock.stone -= 2;
                    town.issued += 20;
                    credit(&mut town.wallet, id, 10);
                    credit(&mut town.treasury, id, 5);
                    town.bank += 5;
                    finance_events.push((MarketEventKind::CurrencyIssued, id, 20));
                }
                if town.issued > 0
                    && read(&town.treasury, id) > 45
                    && town.bank < 30
                    && debit(&mut town.treasury, id, 5)
                {
                    town.bank += 5;
                    finance_events.push((MarketEventKind::BankDeposit, id, 5));
                }
                if let Some(loan) = town.loan.as_mut() {
                    if tick >= loan.due {
                        let owed = loan.principal + loan.interest;
                        if debit(&mut town.wallet, id, owed) {
                            town.bank += owed;
                            town.loan = None;
                            finance_events.push((MarketEventKind::LoanRepaid, id, owed));
                        } else if !loan.overdue {
                            loan.overdue = true;
                            finance_events.push((MarketEventKind::LoanOverdue, id, owed));
                        }
                    }
                }
            }
            for (kind, currency, amount) in finance_events {
                self.record(
                    event(
                        tick,
                        kind,
                        (id, id),
                        None,
                        None,
                        amount,
                        (!matches!(
                            kind,
                            MarketEventKind::TaxRateChanged | MarketEventKind::MarketPolicyChanged
                        ))
                        .then_some(currency),
                    ),
                    events,
                );
            }
        }
        for id in tools_built {
            self.record(
                event(
                    tick,
                    MarketEventKind::TransportBuilt,
                    (id, id),
                    None,
                    Some(Commodity::Planks),
                    2,
                    None,
                ),
                events,
            );
            self.record(
                event(
                    tick,
                    MarketEventKind::TransportMaterial,
                    (id, id),
                    None,
                    Some(Commodity::Wood),
                    1,
                    None,
                ),
                events,
            );
        }
    }
    /// Bounded market foreign-exchange quotes derived from observed price baskets.
    /// Cash exchange is a true two-currency swap, not an invented conversion.
    fn exchange(&mut self, tick: u64, relations: &Relations, events: &mut Vec<EventKind>) {
        let ids: Vec<_> = self
            .towns
            .iter()
            .filter_map(|(&id, t)| (t.issued > 0).then_some(id))
            .collect();
        for (i, &a) in ids.iter().enumerate() {
            for &b in ids.iter().skip(i + 1).take(8) {
                if relations.status(a, b) == RelationStatus::Hostile {
                    continue;
                }
                let ta = &self.towns[&a];
                let tb = &self.towns[&b];
                let qa = ta.price.total().clamp(1, 96);
                let qb = tb.price.total().clamp(1, 96);
                // Each gives foreign holdings back to the issuer, receives its own.
                let units_a = (qa * 2).div_ceil(qb).clamp(1, 12);
                let units_b = 2;
                if read(&ta.wallet, b) < units_b || read(&tb.wallet, a) < units_a {
                    continue;
                }
                let ta = self.towns.get_mut(&a).unwrap();
                debit(&mut ta.wallet, b, units_b);
                credit(&mut ta.wallet, a, units_a);
                let tb = self.towns.get_mut(&b).unwrap();
                debit(&mut tb.wallet, a, units_a);
                credit(&mut tb.wallet, b, units_b);
                let fee_b = organizations::exchange_fee(tb, b, units_b);
                let fee_a = organizations::exchange_fee(
                    self.towns.get_mut(&a).expect("known exchange town"),
                    a,
                    units_a,
                );
                if fee_a {
                    self.record(organizations::chamber_fee_receipt(tick, a), events);
                }
                if fee_b {
                    self.record(organizations::chamber_fee_receipt(tick, b), events);
                }
                self.record(
                    event(
                        tick,
                        MarketEventKind::Exchange,
                        (a, b),
                        None,
                        None,
                        units_b,
                        Some(b),
                    ),
                    events,
                );
                self.record(
                    event(
                        tick,
                        MarketEventKind::Exchange,
                        (b, a),
                        None,
                        None,
                        units_a,
                        Some(a),
                    ),
                    events,
                );
                break;
            }
        }
    }
    fn unit_quote(&self, seller: u64, buyer: u64, item: Commodity) -> u64 {
        let own_price = self
            .towns
            .get(&seller)
            .map_or(4, |t| t.price.count(item).max(1));
        match (self.towns.get(&seller), self.towns.get(&buyer)) {
            (Some(s), Some(b)) if s.issued > 0 && b.issued > 0 => (u64::from(own_price)
                * b.price.total().clamp(1, 96))
            .div_ceil(s.price.total().clamp(1, 96))
            .clamp(1, 24),
            _ => u64::from(own_price),
        }
    }

    fn dispatch(
        &mut self,
        map: &Map,
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        relations: &Relations,
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        if self.shipments.len() >= MAX_SHIPMENTS || self.next_id >= (1 << 53) - 1 {
            return;
        }
        let busy: BTreeSet<_> = self
            .shipments
            .iter()
            .flat_map(|s| [s.cargo.owner, s.cargo.receiver])
            .collect();
        let used: BTreeSet<_> = self
            .shipments
            .iter()
            .flat_map(|s| {
                std::iter::once(s.cargo.carrier).chain(match &s.payment {
                    Payment::Barter { cargo } => Some(cargo.carrier),
                    _ => None,
                })
            })
            .collect();
        let count = tribes.len();
        if count < 2 {
            return;
        }
        let mut populations = BTreeMap::<u64, usize>::new();
        for r in residents.iter().filter(|r| r.health > 0) {
            if let Some(id) = r.tribe_id {
                *populations.entry(id).or_default() += 1;
            }
        }
        // Spread planning across tribes, no all-pairs scan per tick.
        let start = (tick / 12) as usize % count;
        for j in 0..count.min(16) {
            let b = (start + j) % count;
            let buyer = &tribes[b];
            if busy.contains(&buyer.id) || !buyer.economy.settlement || !buyer.economy.warehouse {
                continue;
            }
            let living = populations.get(&buyer.id).copied().unwrap_or(0);
            if living == 0 {
                continue;
            }
            let mut suppliers: Vec<_> = (1..count.min(17)).map(|k| (b + k) % count).collect();
            suppliers.sort_by_key(|&a| {
                let seller = &tribes[a];
                let n = populations.get(&seller.id).copied().unwrap_or(0);
                let offer = GOODS.iter().enumerate().find(|(_, g)| {
                    buyer.economy.stock.count(**g) < target_stock(**g, living)
                        && seller.economy.stock.count(**g) > target_stock(**g, n)
                });
                let rank = offer.map_or((GOODS.len(), u64::MAX), |(index, item)| {
                    (index, self.unit_quote(seller.id, buyer.id, *item))
                });
                (rank.0, rank.1, dist(point(seller), point(buyer)), seller.id)
            });
            for a in suppliers {
                let seller = &tribes[a];
                if busy.contains(&seller.id)
                    || !seller.economy.settlement
                    || !seller.economy.warehouse
                    || relations.status(seller.id, buyer.id) == RelationStatus::Hostile
                    || dist(point(seller), point(buyer)) > MAX_PATH as u32
                {
                    continue;
                }
                let sn = populations.get(&seller.id).copied().unwrap_or(0);
                if sn == 0 {
                    continue;
                }
                let access = |id| {
                    self.towns
                        .get(&id)
                        .map_or(MarketPolicy::Open, |t| t.market_policy)
                };
                let embargo =
                    [access(buyer.id), access(seller.id)].contains(&MarketPolicy::Embargo);
                let regulated =
                    [access(buyer.id), access(seller.id)].contains(&MarketPolicy::Licensed);
                let unlicensed = embargo
                    && buyer.economy.stock.food < 2
                    && access(buyer.id) == MarketPolicy::Embargo
                    && self.towns.get(&buyer.id).is_some_and(|t| {
                        t.organizations.iter().any(|o| {
                            o.kind == OrganizationKind::MerchantCooperative && o.leader.is_some()
                        })
                    });
                if embargo && !unlicensed {
                    continue;
                }
                let market_route = if unlicensed {
                    MarketRoute::Unlicensed
                } else if buyer.economy.nation.is_some() && seller.economy.nation.is_some() {
                    MarketRoute::International
                } else {
                    MarketRoute::Regional
                };
                let Some(item) = GOODS.into_iter().find(|&g| {
                    (!unlicensed || g == Commodity::Food)
                        && (!regulated
                            || matches!(g, Commodity::Food | Commodity::Wood)
                            || relations.status(seller.id, buyer.id) == RelationStatus::Allied)
                        && buyer.economy.stock.count(g) < target_stock(g, living)
                        && seller.economy.stock.count(g) > target_stock(g, sn)
                }) else {
                    continue;
                };
                let units = seller
                    .economy
                    .stock
                    .count(item)
                    .saturating_sub(target_stock(item, sn))
                    .min(target_stock(item, living).saturating_sub(buyer.economy.stock.count(item)))
                    .min(4) as u16;
                if units == 0 {
                    continue;
                }
                let Some(cargo) = leg(map, residents, seller, buyer, item, units, &used) else {
                    continue;
                };
                let mut payment = None;
                let mut loan_used = None;
                let buyer_id = buyer.id;
                let seller_id = seller.id;
                let mut buy_stock = buyer.economy.stock;
                let mut sell_stock = seller.economy.stock;
                if sell_stock.remove(item, u32::from(units)).is_none() {
                    continue;
                }
                let quote = self.unit_quote(seller_id, buyer_id, item);
                let cost = quote * u64::from(units);
                if let Some(t) = self.towns.get_mut(&buyer_id) {
                    if t.issued > 0 {
                        let cash = read(&t.wallet, buyer_id);
                        if cash < cost && t.loan.is_none() && t.bank >= cost - cash {
                            let principal = cost - cash;
                            let interest = principal.div_ceil(10);
                            t.bank -= principal;
                            credit(&mut t.wallet, buyer_id, principal);
                            t.loan = Some(Loan {
                                principal,
                                interest,
                                due: tick.saturating_add(240),
                                overdue: false,
                            });
                            loan_used = Some(principal);
                        }
                        if debit(&mut t.wallet, buyer_id, cost) {
                            payment = Some(Payment::Coins {
                                currency: buyer_id,
                                amount: cost,
                            });
                        }
                    }
                }
                if payment.is_none() {
                    let eligible = |g: Commodity| {
                        g != item
                            && (!regulated
                                || matches!(g, Commodity::Food | Commodity::Wood)
                                || relations.status(seller.id, buyer.id) == RelationStatus::Allied)
                            && buyer.economy.stock.count(g)
                                >= target_stock(g, living) + u32::from(units)
                    };
                    // A merchant can accept a useful real surplus as barter
                    // even when it already has a basic reserve. Prefer a
                    // needed good first, never take a buyer's safety reserve.
                    let Some(request) = GOODS
                        .into_iter()
                        .find(|&g| {
                            eligible(g) && seller.economy.stock.count(g) < target_stock(g, sn)
                        })
                        .or_else(|| {
                            GOODS
                                .into_iter()
                                .filter(|&g| eligible(g))
                                .min_by_key(|&g| seller.economy.stock.count(g))
                        })
                    else {
                        continue;
                    };
                    let opposite = leg(map, residents, buyer, seller, request, units, &used);
                    let Some(other) = opposite else {
                        continue;
                    };
                    if buy_stock.remove(request, u32::from(units)).is_none() {
                        continue;
                    }
                    payment = Some(Payment::Barter { cargo: other });
                }
                let Some(payment) = payment else {
                    continue;
                };
                tribes[a].economy.stock = sell_stock;
                tribes[b].economy.stock = buy_stock;
                let id = self.next_id;
                self.next_id += 1;
                // Real travel rations are transferred from available local
                // stock only after the transaction can be dispatched.
                for leg in std::iter::once(&cargo).chain(match &payment {
                    Payment::Barter { cargo } => Some(cargo),
                    _ => None,
                }) {
                    let t = &mut tribes[leg.owner as usize - 1];
                    if let Some(worker) = residents.iter_mut().find(|r| r.id == leg.carrier) {
                        let supply = u32::from(crate::MAX_CARRIED_FOOD - worker.food)
                            .min(t.economy.stock.food.saturating_sub(2))
                            .min(4);
                        if supply > 0 && t.economy.stock.remove(Commodity::Food, supply).is_some() {
                            worker.food += supply as u16;
                            self.record(
                                event(
                                    tick,
                                    MarketEventKind::Provisioned,
                                    (leg.owner, leg.owner),
                                    Some(id),
                                    Some(Commodity::Food),
                                    u64::from(supply),
                                    None,
                                ),
                                events,
                            );
                        }
                    }
                }
                self.shipments.push(Shipment {
                    id,
                    cargo,
                    payment,
                    returning: false,
                    started: tick,
                    market_route,
                });
                if let Some(principal) = loan_used {
                    self.record(
                        event(
                            tick,
                            MarketEventKind::LoanIssued,
                            (buyer_id, buyer_id),
                            Some(id),
                            None,
                            principal,
                            Some(buyer_id),
                        ),
                        events,
                    );
                }
                let mut dispatched = event(
                    tick,
                    if unlicensed {
                        MarketEventKind::UnlicensedDispatched
                    } else {
                        MarketEventKind::Dispatched
                    },
                    (seller_id, buyer_id),
                    Some(id),
                    Some(item),
                    u64::from(units),
                    None,
                );
                dispatched.route = Some(market_route);
                self.record(dispatched, events);
                return;
            }
        }
    }
    pub(crate) fn advance(
        &mut self,
        terrain: (&Map, &BTreeSet<Point>),
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        relations: &Relations,
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        let (map, reserved) = terrain;
        if tick.is_multiple_of(12) {
            self.finance(tribes, residents, tick, events);
            organizations::advance(self, tribes, residents, tick, events);
        }
        if tick.is_multiple_of(4) {
            let mut removed = Vec::new();
            self.roads.retain(|r| {
                let keep =
                    Self::road_site(map, tribes, r.position) && !reserved.contains(&r.position);
                if !keep {
                    removed.push(*r);
                }
                keep
            });
            for r in removed {
                self.record(
                    event(
                        tick,
                        MarketEventKind::RoadLost,
                        (r.owner, r.owner),
                        None,
                        Some(Commodity::Stone),
                        1,
                        None,
                    ),
                    events,
                );
            }
            let mut active = std::mem::take(&mut self.shipments);
            for mut s in active.drain(..) {
                let primary_kit = self.equipped(&s.cargo);
                if !s.returning
                    && (relations.status(s.cargo.owner, s.cargo.receiver)
                        == RelationStatus::Hostile
                        || tick.saturating_sub(s.started) > 240)
                {
                    self.cancel(&mut s, tick, events);
                }
                if !s.returning
                    && s.market_route == MarketRoute::Unlicensed
                    && tick.saturating_sub(s.started) >= 12
                    && tick.is_multiple_of(12)
                    && crate::map::mix(s.id ^ tick ^ s.cargo.owner).is_multiple_of(5)
                {
                    let mut stopped = event(
                        tick,
                        MarketEventKind::UnlicensedIntercepted,
                        (s.cargo.owner, s.cargo.receiver),
                        Some(s.id),
                        Some(s.cargo.item),
                        u64::from(s.cargo.count),
                        None,
                    );
                    stopped.route = Some(s.market_route);
                    self.record(stopped, events);
                    self.cancel(&mut s, tick, events);
                }
                if s.returning {
                    if !move_leg(
                        &mut s.cargo,
                        map,
                        tribes,
                        residents,
                        true,
                        (&self.roads, primary_kit),
                        events,
                    ) {
                        self.loss(&mut s.cargo, tick, s.id, events);
                    }
                    let a = self.restore_cargo(&mut s.cargo, tick, s.id, tribes, events);
                    let b = match &mut s.payment {
                        Payment::Barter { cargo } => {
                            let other_kit = self.equipped(cargo);
                            if !move_leg(
                                cargo,
                                map,
                                tribes,
                                residents,
                                true,
                                (&self.roads, other_kit),
                                events,
                            ) {
                                self.loss(cargo, tick, s.id, events);
                            }
                            self.restore_cargo(cargo, tick, s.id, tribes, events)
                        }
                        _ => true,
                    };
                    if a && b {
                        continue;
                    }
                } else {
                    let before = s.cargo.position;
                    let mut ok = move_leg(
                        &mut s.cargo,
                        map,
                        tribes,
                        residents,
                        false,
                        (&self.roads, primary_kit),
                        events,
                    );
                    if ok && !reserved.contains(&s.cargo.position) {
                        self.build_road((&s.cargo, before), map, tribes, residents, tick, events);
                    }
                    if let Payment::Barter { cargo } = &mut s.payment {
                        let other_kit = self.equipped(cargo);
                        let before = cargo.position;
                        let moved = move_leg(
                            cargo,
                            map,
                            tribes,
                            residents,
                            false,
                            (&self.roads, other_kit),
                            events,
                        );
                        if moved && !reserved.contains(&cargo.position) {
                            self.build_road((cargo, before), map, tribes, residents, tick, events);
                        }
                        ok = moved && ok;
                    }
                    if !ok {
                        self.cancel(&mut s, tick, events);
                        self.shipments.push(s);
                        continue;
                    }
                    if s.cargo.arrived
                        && match &s.payment {
                            Payment::Barter { cargo } => cargo.arrived,
                            _ => true,
                        }
                    {
                        if self.settle(&s, tick, tribes, events) {
                            continue;
                        } else {
                            self.cancel(&mut s, tick, events);
                        }
                    }
                }
                self.shipments.push(s);
            }
        }
        if tick.is_multiple_of(12) {
            self.dispatch(map, tribes, residents, relations, tick, events);
        }
        if tick.is_multiple_of(120) {
            self.exchange(tick, relations, events);
        }
    }
}

#[cfg(test)]
mod infrastructure_tests {
    use super::*;
    use crate::{Command, EditArea, EditOperation, MapEdit, Rect, Simulation, Species, Terrain};

    fn fixture() -> (Map, Vec<Tribe>, Vec<Resident>, Cargo) {
        let mut sim = Simulation::with_dimensions(88, 32, 24).unwrap();
        for x in [8, 19] {
            sim.queue(Command::FoundTribe {
                species: Species::Human,
                count: 1,
                x,
                y: 10,
            })
            .unwrap();
        }
        // Ensure the two camps are on actual passable terrain.
        let edit = MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 31,
                y1: 23,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        };
        sim.edit(edit).unwrap();
        sim.step();
        let mut map = Map::new(88, 32, 24);
        map.edit(edit).unwrap();
        let mut snap = sim.snapshot();
        snap.tribes[0].economy.stock.stone = 12;
        let worker = snap
            .entities
            .iter_mut()
            .find(|r| r.tribe_id == Some(1))
            .unwrap();
        worker.age_ticks = 100;
        worker.combat_duty = CombatDuty::Civilian;
        worker.x = 8;
        worker.y = 10;
        worker.energy = 100;
        worker.hunger = 0;
        let cargo = Cargo {
            owner: 1,
            receiver: 2,
            carrier: worker.id,
            item: Commodity::Food,
            count: 4,
            position: (8, 10),
            path: (9..=19).map(|x| (x, 10)).collect(),
            arrived: false,
            terminal: None,
        };
        (map, snap.tribes, snap.entities, cargo)
    }

    #[test]
    fn cart_moves_two_adjacent_paved_cells_while_foot_moves_one() {
        let (map, tribes, mut residents, mut cargo) = fixture();
        let roads: Vec<_> = (8..=10)
            .map(|x| RoadSegment {
                position: (x, 10),
                owner: 1,
                builder: cargo.carrier,
                built_tick: 0,
            })
            .collect();
        let mut foot = cargo.clone();
        let mut foot_people = residents.clone();
        let mut foot_events = Vec::new();
        let actor = foot_people.iter().find(|r| r.id == foot.carrier).unwrap();
        assert_eq!(actor.tribe_id, Some(1));
        assert_eq!(actor.combat_duty, CombatDuty::Civilian);
        assert!(
            actor.health > 0 && actor.energy >= 12 && actor.hunger < 80,
            "{actor:?}"
        );
        assert!(map.passable(8, 10) && map.passable(9, 10) && map.passable(19, 10));
        assert!(move_leg(
            &mut foot,
            &map,
            &tribes,
            &mut foot_people,
            false,
            (&roads, false),
            &mut foot_events
        ));
        assert_eq!(foot.position, (9, 10));
        let mut cart_events = Vec::new();
        assert!(move_leg(
            &mut cargo,
            &map,
            &tribes,
            &mut residents,
            false,
            (&roads, true),
            &mut cart_events
        ));
        assert_eq!(cargo.position, (10, 10));
        assert_eq!(
            cart_events
                .iter()
                .filter_map(|e| match e {
                    EventKind::Moved { x, y, .. } => Some((*x, *y)),
                    _ => None,
                })
                .collect::<Vec<_>>(),
            vec![(9, 10), (10, 10)]
        );
    }

    #[test]
    fn market_chooses_lower_actual_food_price_among_competing_suppliers() {
        let (map, mut tribes, mut residents, _) = fixture();
        let mut third = tribes[0].clone();
        third.id = 3;
        third.x = 25;
        third.y = 10;
        tribes.push(third);
        let mut third_worker = residents
            .iter()
            .find(|r| r.tribe_id == Some(1))
            .unwrap()
            .clone();
        third_worker.id = residents.iter().map(|r| r.id).max().unwrap() + 1;
        third_worker.tribe_id = Some(3);
        third_worker.x = 25;
        third_worker.y = 10;
        residents.push(third_worker);
        for (i, t) in tribes.iter_mut().enumerate() {
            t.economy.settlement = true;
            t.economy.warehouse = true;
            t.economy.stock = Stock {
                food: if i == 1 { 0 } else { 20 },
                wood: 8,
                stone: 8,
                planks: 5,
            };
        }
        for r in &mut residents {
            r.age_ticks = 100;
            r.combat_duty = CombatDuty::Civilian;
            r.energy = 100;
            r.hunger = 0;
        }
        let mut c = Commerce::default();
        let mut costly = MarketTown::default();
        costly.price.food = 4;
        let mut cheap = MarketTown::default();
        cheap.price.food = 1;
        let mut buyer = MarketTown {
            issued: 100,
            bank: 20,
            ..Default::default()
        };
        buyer.wallet.insert(2, 45);
        buyer.treasury.insert(2, 35);
        c.towns.insert(1, cheap);
        c.towns.insert(2, buyer);
        c.towns.insert(3, costly);
        c.dispatch(
            &map,
            &mut tribes,
            &mut residents,
            &Relations::default(),
            12,
            &mut Vec::new(),
        );
        let shipment = &c.shipments[0];
        assert_eq!(
            (
                shipment.cargo.owner,
                shipment.cargo.receiver,
                shipment.cargo.item
            ),
            (1, 2, Commodity::Food)
        );
        assert!(c.money_conserved());
    }

    #[test]
    fn intercepted_game_shipment_refunds_exactly_once_and_returns_cargo() {
        let (map, mut tribes, mut residents, cargo) = fixture();
        let mut commerce = Commerce::default();
        let mut buyer = MarketTown {
            issued: 100,
            bank: 20,
            ..Default::default()
        };
        buyer.wallet.insert(2, 40);
        buyer.treasury.insert(2, 35);
        commerce.towns.insert(2, buyer);
        commerce.next_id = 2;
        commerce.shipments.push(Shipment {
            id: 1,
            cargo,
            payment: Payment::Coins {
                currency: 2,
                amount: 5,
            },
            returning: false,
            started: 0,
            market_route: MarketRoute::Unlicensed,
        });
        assert!(commerce.money_conserved());
        let tick = (12..=240)
            .step_by(12)
            .find(|t| crate::map::mix(1 ^ *t ^ 1).is_multiple_of(5))
            .unwrap();
        let before = tribes[0].economy.stock.food;
        let mut events = Vec::new();
        let reserved = BTreeSet::new();
        commerce.advance(
            (&map, &reserved),
            &mut tribes,
            &mut residents,
            &Relations::default(),
            tick,
            &mut events,
        );
        assert!(commerce
            .history
            .iter()
            .any(|e| e.kind == MarketEventKind::UnlicensedIntercepted));
        assert!(commerce.shipments.is_empty());
        assert_eq!(read(&commerce.towns[&2].wallet, 2), 45);
        assert_eq!(tribes[0].economy.stock.food, before + 4);
        assert!(commerce.money_conserved());
        commerce.advance(
            (&map, &reserved),
            &mut tribes,
            &mut residents,
            &Relations::default(),
            tick + 4,
            &mut events,
        );
        assert_eq!(read(&commerce.towns[&2].wallet, 2), 45);
        assert_eq!(tribes[0].economy.stock.food, before + 4);
    }

    #[test]
    fn a_road_charges_stone_once_and_only_from_the_real_builder_owner() {
        let (mut map, mut tribes, mut residents, mut cargo) = fixture();
        map.edit(MapEdit {
            area: EditArea::Brush {
                x: 9,
                y: 10,
                radius: 0,
            },
            operation: EditOperation::SetDeposit(None),
        })
        .unwrap();
        cargo.position = (9, 10);
        residents
            .iter_mut()
            .find(|r| r.id == cargo.carrier)
            .unwrap()
            .x = 9;
        let mut commerce = Commerce::default();
        let before = tribes[0].economy.stock.stone;
        let mut events = Vec::new();
        commerce.build_road(
            (&cargo, (8, 10)),
            &map,
            &mut tribes,
            &mut residents,
            12,
            &mut events,
        );
        assert_eq!(commerce.roads().len(), 1);
        assert_eq!(tribes[0].economy.stock.stone, before - 1);
        commerce.build_road(
            (&cargo, (8, 10)),
            &map,
            &mut tribes,
            &mut residents,
            24,
            &mut events,
        );
        assert_eq!(commerce.roads().len(), 1);
        assert_eq!(tribes[0].economy.stock.stone, before - 1);
    }
}
