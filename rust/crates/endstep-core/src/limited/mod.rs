//! Limited dai tavoli (fase 4, progetto B): stato del draft, pool, regole del tavolo e della
//! costruzione del deck, sequenze REST.

mod state;

pub use state::{
    DraftState, Drafter, Pool, PoolSource, Printing, idle_warning_at, is_newer, parse_pool, parse_state, printing_of,
    seconds_left,
};
