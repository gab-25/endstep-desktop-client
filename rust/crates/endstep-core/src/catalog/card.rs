//! Carta del catalogo locale e file compatto (`cards.json.gz`: gzip di `{version, cards}`).

use serde::{Deserialize, Serialize};
use std::fs::File;
use std::io::{BufReader, BufWriter, Write};
use std::path::{Path, PathBuf};

/// Versione del file compatto: un file di un'altra versione si tratta come assente.
pub const FILE_VERSION: u32 = 1;

/// Chiavi di Scryfall dei formati che il client sa filtrare.
pub const SCRYFALL_FORMATS: [&str; 8] = ["standard", "pioneer", "modern", "legacy", "vintage", "pauper", "commander", "duel"];

/// Una carta (una voce Oracle, non una stampa). I campi di ricerca sono già in minuscolo.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct CatalogCard {
    /// Nome della prima faccia: quello che finisce nel mazzo.
    pub name: String,
    /// Nome completo e nomi delle facce, in minuscolo.
    pub names: Vec<String>,
    /// Righe del tipo di ogni faccia, in minuscolo.
    pub types: Vec<String>,
    /// Testo delle regole di tutte le facce, in minuscolo, unito con "\n".
    pub text: String,
    pub cmc: f64,
    /// Lettere WUBRG presenti, in quest'ordine ("" = incolore).
    pub colors: String,
    /// Formati (tra `SCRYFALL_FORMATS`) in cui la carta è `legal` o `restricted`.
    pub legal: Vec<String>,
}

#[derive(Debug)]
pub enum CatalogError {
    Io,
    Format,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct Catalog {
    pub cards: Vec<CatalogCard>,
}

#[derive(Serialize)]
struct FileOut<'a> {
    version: u32,
    cards: &'a [CatalogCard],
}

#[derive(Deserialize)]
struct FileIn {
    version: u32,
    #[serde(default)]
    cards: Vec<CatalogCard>,
}

/// `path` con ".tmp" in coda (scrittura atomica: si scrive lì e poi si rinomina).
pub(crate) fn tmp_path(path: &Path) -> PathBuf {
    let mut s = path.as_os_str().to_owned();
    s.push(".tmp");
    PathBuf::from(s)
}

impl Catalog {
    pub fn load(path: &Path) -> Result<Catalog, CatalogError> {
        let f = File::open(path).map_err(|_| CatalogError::Io)?;
        let dec = flate2::read::GzDecoder::new(BufReader::new(f));
        let parsed: FileIn = serde_json::from_reader(BufReader::new(dec)).map_err(|_| CatalogError::Format)?;
        if parsed.version != FILE_VERSION {
            return Err(CatalogError::Format);
        }
        Ok(Catalog { cards: parsed.cards })
    }

    /// Scrive il file in modo atomico (file temporaneo e rinomina).
    pub fn save(&self, path: &Path) -> Result<(), CatalogError> {
        let tmp = tmp_path(path);
        let r = (|| -> std::io::Result<()> {
            let f = File::create(&tmp)?;
            let mut enc = flate2::write::GzEncoder::new(BufWriter::new(f), flate2::Compression::default());
            serde_json::to_writer(&mut enc, &FileOut { version: FILE_VERSION, cards: &self.cards })
                .map_err(std::io::Error::other)?;
            enc.finish()?.flush()?;
            std::fs::rename(&tmp, path)
        })();
        if r.is_err() {
            let _ = std::fs::remove_file(&tmp);
            return Err(CatalogError::Io);
        }
        Ok(())
    }
}
