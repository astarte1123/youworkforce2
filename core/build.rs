// Versione esatta del codice dentro l'eseguibile (03/12/2026, sigillo privacy e sicurezza): il controllo
// «Prove di privacy e sicurezza della versione superate» confronta questo commit con quello registrato
// dal collaudo (compliance-gate.json). Senza git (sorgenti esportati) il commit è «sconosciuto» e il
// controllo resta rosso: non si dichiara collaudata una versione che non si sa quale sia.
// Con modifiche non registrate in git il commit prende «-dirty»: quel codice non è stato collaudato
// (il controllo lo tratta come rosso anche se il collaudo porta lo stesso commit).
use std::process::Command;

fn main() {
    let commit = Command::new("git").args(["rev-parse", "HEAD"]).output().ok()
        .filter(|o| o.status.success())
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .filter(|s| s.len() == 40)
        .unwrap_or_else(|| "sconosciuto".into());
    let dirty = commit.len() == 40 && Command::new("git").args(["status", "--porcelain", "--untracked-files=no"]).output().ok()
        .filter(|o| o.status.success())
        .map(|o| !o.stdout.is_empty())
        .unwrap_or(true);
    println!("cargo:rustc-env=YW_GIT_COMMIT={commit}{}", if dirty { "-dirty" } else { "" });
    // ricalcolo quando cambia il commit o il codice compilato (lo stato «-dirty» deve seguire le modifiche)
    for p in ["../.git/HEAD", "../.git/refs/heads", "../.git/packed-refs", "../.git/index", "src", "migrations", "Cargo.toml", "Cargo.lock"] {
        println!("cargo:rerun-if-changed={p}");
    }
}
