//! Catalogo carte locale (tappa 2): conversione del bulk "Oracle Cards" di Scryfall in un file
//! compatto, caricamento in memoria, ricerca con filtri e aggiornamento settimanale.

mod card;
mod convert;
mod search;
mod update;

pub use card::{Catalog, CatalogCard, CatalogError, FILE_VERSION, SCRYFALL_FORMATS};
pub use convert::convert_bulk;
pub use search::{Filters, MAX_RESULTS, SearchResult, scryfall_format};
pub use update::{BULK_URL, CHECK_EVERY_SECS, CatalogDir, USER_AGENT, UpdateOutcome, UpdateState, update};
