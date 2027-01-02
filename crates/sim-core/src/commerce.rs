//! Native trade logistics and finite money. Resource inventory remains in
//! Economy::stock; in-transit cargo is held exactly once in Shipment.
use crate::{
    diplomacy::Relations, map::Map, Activity, CombatDuty, Commodity, EventKind, NationPolicy,
    Navigation, RelationStatus, Resident, Stock, Tribe,
};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
const GOODS: [Commodity; 4] = [
    Commodity::Food,
    Commodity::Wood,
    Commodity::Stone,
    Commodity::Planks,
];
const MAX_SHIPMENTS: usize = 32;
const MAX_PATH: usize = 64;
const MAX_SEARCH: usize = 4096;
const HISTORY: usize = 128;
const MAX_MONEY: u64 = 1_000_000;
type Point = (u32, u32);
type Wallet = BTreeMap<u64, u64>;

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
    pub citizen_wallets: BTreeMap<u64, Wallet>,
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
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Commerce {
    pub towns: BTreeMap<u64, MarketTown>,
    pub shipments: Vec<Shipment>,
    pub history: VecDeque<MarketEvent>,
    pub next_id: u64,
}
impl Default for Commerce {
    fn default() -> Self {
        Self {
            towns: BTreeMap::new(),
            shipments: Vec::new(),
            history: VecDeque::new(),
            next_id: 1,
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
    events: &mut Vec<EventKind>,
) -> bool {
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
    if let Some((x, y)) = c.path.pop_front() {
        r.x = x;
        r.y = y;
        r.nav = Navigation::default();
        r.activity = Activity::Working;
        r.energy = r.energy.saturating_sub(1);
        c.position = (x, y);
        events.push(EventKind::Moved { id: r.id, x, y });
    }
    c.arrived = c.position == dest;
    true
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
    }
}
impl Commerce {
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
            && self.shipments.len() <= MAX_SHIPMENTS
            && self.history.len() <= HISTORY
            && self.money_conserved()
            && self.towns.iter().all(|(&id, t)| {
                town_exists(id)
                    && (t.issued == 0
                        || ((100..=500).contains(&t.issued) && (t.issued - 100).is_multiple_of(20)))
                    && t.tax_basis_points <= 2000
                    && t.wallet.len() <= tribes.len()
                    && t.treasury.len() <= tribes.len()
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
                    && check_cargo(&s.cargo, s.returning)
                    && match &s.payment {
                        Payment::Coins { currency, amount } => {
                            *currency == s.cargo.receiver
                                && *amount <= MAX_MONEY
                                && (*amount > 0 || s.returning)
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
        residents: &[Resident],
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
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
                        event(tick, kind, (id, id), None, None, amount, Some(currency)),
                        events,
                    );
                }
                continue;
            };
            town.tax_basis_points = match nation.policy {
                NationPolicy::Subsistence => 500,
                NationPolicy::Craft => 1000,
                NationPolicy::Territorial => 1500,
            };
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
                    event(tick, kind, (id, id), None, None, amount, Some(currency)),
                    events,
                );
            }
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
    fn dispatch(
        &mut self,
        map: &Map,
        tribes: &mut [Tribe],
        residents: &[Resident],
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
        // Spread planning across tribes, no all-pairs scan per tick.
        let start = (tick / 12) as usize % count;
        for j in 0..count.min(16) {
            let b = (start + j) % count;
            let buyer = &tribes[b];
            if busy.contains(&buyer.id) || !buyer.economy.settlement || !buyer.economy.warehouse {
                continue;
            }
            let living = residents
                .iter()
                .filter(|r| r.tribe_id == Some(buyer.id) && r.health > 0)
                .count();
            if living == 0 {
                continue;
            }
            for k in 1..count.min(17) {
                let a = (b + k) % count;
                let seller = &tribes[a];
                if busy.contains(&seller.id)
                    || !seller.economy.settlement
                    || !seller.economy.warehouse
                    || relations.status(seller.id, buyer.id) == RelationStatus::Hostile
                    || dist(point(seller), point(buyer)) > MAX_PATH as u32
                {
                    continue;
                }
                let sn = residents
                    .iter()
                    .filter(|r| r.tribe_id == Some(seller.id) && r.health > 0)
                    .count();
                if sn == 0 {
                    continue;
                }
                let Some(item) = GOODS.into_iter().find(|&g| {
                    buyer.economy.stock.count(g) < target_stock(g, living)
                        && seller.economy.stock.count(g) >= target_stock(g, sn) + 4
                }) else {
                    continue;
                };
                let units = 4u16;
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
                let own_price = self
                    .towns
                    .get(&seller_id)
                    .map_or(4, |t| t.price.count(item).max(1));
                let quote = match (self.towns.get(&seller_id), self.towns.get(&buyer_id)) {
                    (Some(s), Some(b)) if s.issued > 0 && b.issued > 0 => (u64::from(own_price)
                        * b.price.total().clamp(1, 96))
                    .div_ceil(s.price.total().clamp(1, 96))
                    .clamp(1, 24),
                    _ => u64::from(own_price),
                };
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
                    let Some(request) = GOODS.into_iter().find(|&g| {
                        g != item
                            && seller.economy.stock.count(g) < target_stock(g, sn)
                            && buyer.economy.stock.count(g) >= target_stock(g, living) + 4
                    }) else {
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
                self.shipments.push(Shipment {
                    id,
                    cargo,
                    payment,
                    returning: false,
                    started: tick,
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
                self.record(
                    event(
                        tick,
                        MarketEventKind::Dispatched,
                        (seller_id, buyer_id),
                        Some(id),
                        Some(item),
                        u64::from(units),
                        None,
                    ),
                    events,
                );
                return;
            }
        }
    }
    pub(crate) fn advance(
        &mut self,
        map: &Map,
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        relations: &Relations,
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        if tick.is_multiple_of(12) {
            self.finance(tribes, residents, tick, events);
        }
        if tick.is_multiple_of(4) {
            let mut active = std::mem::take(&mut self.shipments);
            for mut s in active.drain(..) {
                if !s.returning
                    && (relations.status(s.cargo.owner, s.cargo.receiver)
                        == RelationStatus::Hostile
                        || tick.saturating_sub(s.started) > 240)
                {
                    self.cancel(&mut s, tick, events);
                }
                if s.returning {
                    if !move_leg(&mut s.cargo, map, tribes, residents, true, events) {
                        self.loss(&mut s.cargo, tick, s.id, events);
                    }
                    let a = self.restore_cargo(&mut s.cargo, tick, s.id, tribes, events);
                    let b = match &mut s.payment {
                        Payment::Barter { cargo } => {
                            if !move_leg(cargo, map, tribes, residents, true, events) {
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
                    let mut ok = move_leg(&mut s.cargo, map, tribes, residents, false, events);
                    if let Payment::Barter { cargo } = &mut s.payment {
                        ok = move_leg(cargo, map, tribes, residents, false, events) && ok;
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
