//! Headless entry point for replay tests, CI, and development without Godot.
use genesis_core::{Command, Simulation, Species, POPULATION_LIMIT};
use std::process::ExitCode;

fn run() -> Result<(), String> {
    let mut args = std::env::args().skip(1);
    let (mut seed, mut ticks, mut population): (u64, u64, usize) = (1, 10, 4);
    while let Some(flag) = args.next() {
        if flag == "--help" || flag == "-h" {
            println!("genesis-core [--seed U64] [--ticks 0..1000000] [--population 0..1000]");
            return Ok(());
        }
        let value = args
            .next()
            .ok_or_else(|| format!("missing value for {flag}"))?;
        match flag.as_str() {
            "--seed" => seed = value.parse().map_err(|_| "invalid seed")?,
            "--ticks" => ticks = value.parse().map_err(|_| "invalid ticks")?,
            "--population" => population = value.parse().map_err(|_| "invalid population")?,
            _ => return Err(format!("unknown argument: {flag}")),
        }
    }
    if ticks > 1_000_000 || population > POPULATION_LIMIT {
        return Err("ticks or population outside allowed range; see --help".into());
    }
    let mut sim = Simulation::new(seed);
    let species = [Species::Human, Species::Elf, Species::Dwarf, Species::Orc];
    for n in 0..population {
        sim.queue(Command::Spawn {
            species: species[n % species.len()],
        })?;
    }
    for _ in 0..ticks {
        sim.step();
    }
    println!(
        "{}",
        serde_json::to_string(&sim.snapshot()).map_err(|err| err.to_string())?
    );
    Ok(())
}

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(reason) => {
            eprintln!("genesis-core: {reason}");
            ExitCode::FAILURE
        }
    }
}
