//! Domestic institutions own finite assets, and every purchase and production
//! receipt is applied to the same native resource and currency accounting.
use super::*;

const ORGANIZATION_CAPACITY: u32 = 12;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OrganizationKind {
    MerchantCooperative,
    ArtisanGuild,
    ChamberOfCommerce,
}
/// Native AI explores finite combinations of existing materials. No arbitrary
/// item names, executable recipes, or output beyond the bounded input budget.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProcessRecipe {
    pub wood: u16,
    pub stone: u16,
    pub planks: u16,
    pub work: u16,
}
impl ProcessRecipe {
    pub const fn baseline() -> Self {
        Self {
            wood: 2,
            stone: 0,
            planks: 1,
            work: 3,
        }
    }
    pub fn valid(self) -> bool {
        (2..=6).contains(&self.wood)
            && self.stone <= 2
            && (1..=3).contains(&self.planks)
            && self.wood >= self.planks
            && self.planks * 2 <= self.wood + self.stone
            && self.work == self.wood + self.stone + self.planks
    }
    fn cost(self, price: Stock) -> u64 {
        u64::from(self.wood) * u64::from(price.wood.max(1))
            + u64::from(self.stone) * u64::from(price.stone.max(1))
            + u64::from(self.work)
    }
    fn choose(price: Stock, available: Stock) -> Self {
        let mut best = Self::baseline();
        for wood in 2..=6 {
            for stone in 0..=2 {
                for planks in 1..=3 {
                    let candidate = Self {
                        wood,
                        stone,
                        planks,
                        work: wood + stone + planks,
                    };
                    if candidate.valid()
                        && available.wood >= u32::from(wood)
                        && available.stone >= u32::from(stone)
                        && candidate.cost(price) * u64::from(best.planks)
                            < best.cost(price) * u64::from(candidate.planks)
                    {
                        best = candidate;
                    }
                }
            }
        }
        best
    }
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Organization {
    pub kind: OrganizationKind,
    pub leader: Option<u64>,
    pub members: Vec<u64>,
    pub funds: BTreeMap<u64, u64>,
    pub stock: Stock,
    pub founded_tick: u64,
    pub transactions: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub process: Option<ProcessRecipe>,
}
impl Organization {
    pub(super) fn valid(&self, tick: u64, next_resident: u64, tribes: usize) -> bool {
        self.founded_tick <= tick
            && self.transactions < (1 << 53)
            && self.stock.total() <= u64::from(ORGANIZATION_CAPACITY)
            && (self.kind == OrganizationKind::ArtisanGuild || self.stock.stone == 0)
            && self
                .process
                .is_none_or(|p| self.kind == OrganizationKind::ArtisanGuild && p.valid())
            && self.funds.len() <= tribes
            && self.members.len() <= 3
            && self.members.windows(2).all(|p| p[0] < p[1])
            && self.members.iter().all(|&r| r > 0 && r < next_resident)
            && self.leader.is_none_or(|r| self.members.contains(&r))
            && (self.leader.is_some() || self.members.is_empty())
    }
}
fn receipt(
    tick: u64,
    kind: MarketEventKind,
    id: u64,
    org: OrganizationKind,
    item: Option<Commodity>,
    amount: u64,
    paid: Option<u64>,
) -> MarketEvent {
    let mut e = event(tick, kind, (id, id), None, item, amount, paid.map(|_| id));
    e.organization = Some(org);
    e.consideration = paid;
    e
}
fn buy_stock(
    town_stock: &mut Stock,
    town_wallet: &mut Wallet,
    org: &mut Organization,
    id: u64,
    item: Commodity,
    count: u32,
    price: u64,
) -> bool {
    let cost = price * u64::from(count);
    let mut supply = *town_stock;
    let mut inventory = org.stock;
    if supply.remove(item, count).is_none()
        || inventory.add(item, count, ORGANIZATION_CAPACITY).is_none()
        || !debit(&mut org.funds, id, cost)
    {
        return false;
    }
    credit(town_wallet, id, cost);
    *town_stock = supply;
    org.stock = inventory;
    org.transactions = org.transactions.saturating_add(1).min((1 << 53) - 1);
    true
}
fn sell_stock(
    town_stock: &mut Stock,
    capacity: u32,
    town_wallet: &mut Wallet,
    org: &mut Organization,
    id: u64,
    item: Commodity,
    price: u64,
) -> bool {
    let mut supply = *town_stock;
    let mut inventory = org.stock;
    if inventory.remove(item, 1).is_none()
        || supply.add(item, 1, capacity).is_none()
        || !debit(town_wallet, id, price)
    {
        return false;
    }
    credit(&mut org.funds, id, price);
    *town_stock = supply;
    org.stock = inventory;
    org.transactions = org.transactions.saturating_add(1).min((1 << 53) - 1);
    true
}
pub(super) fn advance(
    commerce: &mut Commerce,
    tribes: &mut [Tribe],
    residents: &mut [Resident],
    tick: u64,
    events: &mut Vec<EventKind>,
) {
    let busy: BTreeSet<_> = commerce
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
    let mut records = Vec::new();
    for tribe in tribes {
        let id = tribe.id;
        let Some(town) = commerce.towns.get_mut(&id) else {
            continue;
        };
        if town.issued == 0 || !tribe.economy.settlement {
            continue;
        }
        let home = point(tribe);
        let eligible: Vec<_> = residents
            .iter()
            .filter(|r| {
                r.tribe_id == Some(id)
                    && r.health > 0
                    && r.is_adult()
                    && r.combat_duty == CombatDuty::Civilian
                    && r.energy >= 20
                    && r.hunger < 70
                    && dist((r.x, r.y), home) <= 5
                    && !busy.contains(&r.id)
            })
            .map(|r| r.id)
            .collect();
        let living = residents
            .iter()
            .filter(|r| r.tribe_id == Some(id) && r.health > 0)
            .count();
        if living == 0 {
            for org in &mut town.organizations {
                if org.leader.take().is_some() {
                    records.push(receipt(
                        tick,
                        MarketEventKind::OrganizationLeaderChanged,
                        id,
                        org.kind,
                        None,
                        0,
                        None,
                    ));
                }
                org.members.clear();
            }
            continue;
        }
        let used: BTreeSet<_> = town
            .organizations
            .iter()
            .flat_map(|o| o.members.iter().copied())
            .collect();
        for kind in [
            OrganizationKind::MerchantCooperative,
            OrganizationKind::ArtisanGuild,
            OrganizationKind::ChamberOfCommerce,
        ] {
            if town.organizations.iter().any(|o| o.kind == kind) {
                continue;
            }
            let (required, capital) = match kind {
                OrganizationKind::MerchantCooperative => (town.completed_trades >= 2, 5),
                OrganizationKind::ArtisanGuild => {
                    (town.completed_trades >= 3 && tribe.economy.workshop, 7)
                }
                OrganizationKind::ChamberOfCommerce => (
                    town.completed_trades >= 4
                        && town.wallet.iter().any(|(&c, &n)| c != id && n > 0),
                    5,
                ),
            };
            if !required || read(&town.wallet, id) < capital + 5 {
                continue;
            }
            let current: BTreeSet<_> = town
                .organizations
                .iter()
                .flat_map(|o| o.members.iter().copied())
                .chain(used.iter().copied())
                .collect();
            let Some(leader) = eligible.iter().copied().find(|r| !current.contains(r)) else {
                continue;
            };
            if !debit(&mut town.wallet, id, capital) {
                continue;
            }
            let mut members = vec![leader];
            if let Some(other) = eligible
                .iter()
                .copied()
                .find(|r| *r != leader && !current.contains(r))
            {
                members.push(other);
            }
            members.sort_unstable();
            town.organizations.push(Organization {
                kind,
                leader: Some(leader),
                members,
                funds: BTreeMap::from([(id, capital)]),
                stock: Stock::default(),
                founded_tick: tick,
                transactions: 0,
                process: None,
            });
            records.push(receipt(
                tick,
                MarketEventKind::OrganizationFounded,
                id,
                kind,
                None,
                capital,
                Some(capital),
            ));
        }
        town.organizations.sort_by_key(|o| o.kind);
        let mut assigned = BTreeSet::new();
        for org in &mut town.organizations {
            org.members.retain(|r| {
                residents
                    .iter()
                    .any(|p| p.id == *r && p.tribe_id == Some(id) && p.health > 0)
                    && assigned.insert(*r)
            });
            if org.leader.is_none_or(|r| !org.members.contains(&r)) {
                org.leader = org.members.first().copied();
                if org.leader.is_none() {
                    org.leader = eligible.iter().copied().find(|r| !assigned.contains(r));
                    if let Some(leader) = org.leader {
                        org.members.push(leader);
                        assigned.insert(leader);
                    }
                }
                if org.leader.is_some() {
                    records.push(receipt(
                        tick,
                        MarketEventKind::OrganizationLeaderChanged,
                        id,
                        org.kind,
                        None,
                        1,
                        None,
                    ));
                }
            }
            let Some(leader) = org.leader else { continue };
            if !eligible.contains(&leader) {
                continue;
            }
            let capacity = tribe.economy.capacity();
            match org.kind {
                OrganizationKind::MerchantCooperative => {
                    let price = u64::from(town.price.food.max(1));
                    if tribe.economy.stock.food >= target_stock(Commodity::Food, living) + 2
                        && org.stock.food < 4
                        && buy_stock(
                            &mut tribe.economy.stock,
                            &mut town.wallet,
                            org,
                            id,
                            Commodity::Food,
                            2,
                            price,
                        )
                    {
                        records.push(receipt(
                            tick,
                            MarketEventKind::OrganizationBought,
                            id,
                            org.kind,
                            Some(Commodity::Food),
                            2,
                            Some(price * 2),
                        ));
                    }
                    if org.stock.food > 0 {
                        if let Some(buyer) = residents
                            .iter_mut()
                            .filter(|r| {
                                r.tribe_id == Some(id)
                                    && r.health > 0
                                    && r.food < 12
                                    && r.hunger >= 20
                                    && dist((r.x, r.y), home) <= 5
                                    && town
                                        .citizen_wallets
                                        .get(&r.id)
                                        .is_some_and(|w| read(w, id) >= price)
                            })
                            .min_by_key(|r| (std::cmp::Reverse(r.hunger), r.id))
                        {
                            if debit(
                                town.citizen_wallets
                                    .get_mut(&buyer.id)
                                    .expect("verified wallet"),
                                id,
                                price,
                            ) {
                                let tax = price * u64::from(town.tax_basis_points) / 10_000;
                                credit(&mut org.funds, id, price - tax);
                                credit(&mut town.treasury, id, tax);
                                if tax > 0 {
                                    records.push(receipt(
                                        tick,
                                        MarketEventKind::TaxCollected,
                                        id,
                                        org.kind,
                                        None,
                                        tax,
                                        Some(tax),
                                    ));
                                }
                                org.stock.food -= 1;
                                buyer.food += 1;
                                org.transactions =
                                    org.transactions.saturating_add(1).min((1 << 53) - 1);
                                records.push(receipt(
                                    tick,
                                    MarketEventKind::OrganizationSold,
                                    id,
                                    org.kind,
                                    Some(Commodity::Food),
                                    1,
                                    Some(price),
                                ));
                            }
                        }
                    }
                }
                OrganizationKind::ArtisanGuild if tribe.economy.workshop => {
                    let wood_price = u64::from(town.price.wood.max(1));
                    let stone_price = u64::from(town.price.stone.max(1));
                    let current = org.process.unwrap_or_else(ProcessRecipe::baseline);
                    let wood_need = u32::from(current.wood).saturating_sub(org.stock.wood);
                    if wood_need > 0
                        && tribe.economy.stock.wood >= 8 + wood_need
                        && buy_stock(
                            &mut tribe.economy.stock,
                            &mut town.wallet,
                            org,
                            id,
                            Commodity::Wood,
                            wood_need,
                            wood_price,
                        )
                    {
                        records.push(receipt(
                            tick,
                            MarketEventKind::OrganizationBought,
                            id,
                            org.kind,
                            Some(Commodity::Wood),
                            u64::from(wood_need),
                            Some(wood_price * u64::from(wood_need)),
                        ));
                    }
                    // An established guild can acquire stone for a small
                    // material experiment; purchasing is itself accounted.
                    let stone_need = u32::from(current.stone)
                        .max(if org.transactions > 0 { 2 } else { 0 })
                        .saturating_sub(org.stock.stone);
                    if stone_need > 0
                        && tribe.economy.stock.stone >= 8 + stone_need
                        && buy_stock(
                            &mut tribe.economy.stock,
                            &mut town.wallet,
                            org,
                            id,
                            Commodity::Stone,
                            stone_need,
                            stone_price,
                        )
                    {
                        records.push(receipt(
                            tick,
                            MarketEventKind::OrganizationBought,
                            id,
                            org.kind,
                            Some(Commodity::Stone),
                            u64::from(stone_need),
                            Some(stone_price * u64::from(stone_need)),
                        ));
                    }
                    let best = ProcessRecipe::choose(town.price, org.stock);
                    let mut active = current;
                    if org.transactions >= 2
                        && best != current
                        && best.cost(town.price) * u64::from(current.planks)
                            < current.cost(town.price) * u64::from(best.planks)
                        && tribe.economy.stock.stone >= 2
                        && read(&org.funds, id) >= 2
                    {
                        // Research consumes public stone paid from the guild's
                        // existing funds and costs real workshop effort.
                        if let Some(worker) = residents
                            .iter_mut()
                            .find(|r| r.id == leader && r.energy >= 25)
                        {
                            debit(&mut org.funds, id, 2);
                            credit(&mut town.wallet, id, 2);
                            tribe.economy.stock.stone -= 1;
                            worker.energy -= 5;
                            org.process = Some(best);
                            active = best;
                            records.push(receipt(
                                tick,
                                MarketEventKind::OrganizationInvented,
                                id,
                                org.kind,
                                Some(Commodity::Stone),
                                1,
                                Some(2),
                            ));
                        }
                    }
                    let mut stock = org.stock;
                    if stock
                        .remove(Commodity::Wood, u32::from(active.wood))
                        .is_some()
                        && stock
                            .remove(Commodity::Stone, u32::from(active.stone))
                            .is_some()
                        && stock
                            .add(
                                Commodity::Planks,
                                u32::from(active.planks),
                                ORGANIZATION_CAPACITY,
                            )
                            .is_some()
                    {
                        if let Some(worker) = residents
                            .iter_mut()
                            .find(|r| r.id == leader && r.energy >= active.work)
                        {
                            worker.energy -= active.work;
                            worker.activity = Activity::Working;
                            org.stock = stock;
                            records.push(receipt(
                                tick,
                                MarketEventKind::OrganizationInput,
                                id,
                                org.kind,
                                Some(Commodity::Wood),
                                u64::from(active.wood),
                                None,
                            ));
                            if active.stone > 0 {
                                records.push(receipt(
                                    tick,
                                    MarketEventKind::OrganizationInput,
                                    id,
                                    org.kind,
                                    Some(Commodity::Stone),
                                    u64::from(active.stone),
                                    None,
                                ));
                            }
                            records.push(receipt(
                                tick,
                                MarketEventKind::OrganizationProcessed,
                                id,
                                org.kind,
                                Some(Commodity::Planks),
                                u64::from(active.planks),
                                None,
                            ));
                        }
                    }
                    let price = u64::from(town.price.planks.max(1));
                    if tribe.economy.stock.planks < 8
                        && sell_stock(
                            &mut tribe.economy.stock,
                            capacity,
                            &mut town.wallet,
                            org,
                            id,
                            Commodity::Planks,
                            price,
                        )
                    {
                        records.push(receipt(
                            tick,
                            MarketEventKind::OrganizationSold,
                            id,
                            org.kind,
                            Some(Commodity::Planks),
                            1,
                            Some(price),
                        ));
                    }
                }
                _ => {}
            }
        }
    }
    for record in records {
        commerce.record(record, events);
    }
}

pub(super) fn exchange_fee(town: &mut MarketTown, id: u64, received: u64) -> bool {
    if received < 2 {
        return false;
    }
    let Some(chamber) = town
        .organizations
        .iter_mut()
        .find(|o| o.kind == OrganizationKind::ChamberOfCommerce && o.leader.is_some())
    else {
        return false;
    };
    if !debit(&mut town.wallet, id, 1) {
        return false;
    }
    credit(&mut chamber.funds, id, 1);
    chamber.transactions = chamber.transactions.saturating_add(1).min((1 << 53) - 1);
    true
}
pub(super) fn chamber_fee_receipt(tick: u64, id: u64) -> MarketEvent {
    receipt(
        tick,
        MarketEventKind::OrganizationFee,
        id,
        OrganizationKind::ChamberOfCommerce,
        None,
        1,
        Some(1),
    )
}
