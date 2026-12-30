//! Modelli dei dati del server, letti con le stesse tolleranze dei `from_dict` GDScript.

mod deck;
mod deck_card;
mod seat_info;
mod table_info;

pub use deck::Deck;
pub use deck_card::DeckCard;
pub use seat_info::SeatInfo;
pub use table_info::TableInfo;
