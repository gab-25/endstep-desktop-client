//! Limited dai tavoli (fase 4, progetto B): stato del draft, pool, regole del tavolo e della
//! costruzione del deck, sequenze REST.

pub mod api;
mod build;
mod state;
mod table;

pub use build::{BASICS, MIN_DECK, can_save, deck_body, deck_count, deck_name, initial_split, run_deck_body, run_initial_split};
pub use state::{
    DraftState, Drafter, Pool, PoolSource, Printing, RunDeck, RunPool, idle_warning_at, is_newer, parse_pool, parse_run_pool, parse_state, printing_of,
    seconds_left,
};
pub use table::{Blocked, blocked, editions, has_custom_settings, pack_source_body, reset_body, summary};
pub use api::{RunDeckError, SaveError, SaveProgress};
