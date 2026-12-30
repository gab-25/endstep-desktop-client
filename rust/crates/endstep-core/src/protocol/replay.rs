//! Lettore di replay `.esreplay` (gzip di JSON Lines), come `replay.gd`. Prima riga: header;
//! poi frame `{t, k, ...}`.

use super::models::GameState;
use super::patch;
use crate::json;
use flate2::read::GzDecoder;
use serde_json::Value;
use std::io::Read;

#[derive(Debug, Clone, Default)]
pub struct ReplayFile {
    pub header: Value,
    pub frames: Vec<Value>,
}

impl ReplayFile {
    /// `None` se non è un gzip, non è JSON Lines o la prima riga non è un header di replay.
    pub fn from_bytes(bytes: &[u8]) -> Option<ReplayFile> {
        if bytes.len() < 2 || bytes[0] != 0x1f || bytes[1] != 0x8b {
            return None;
        }
        let mut text = String::new();
        GzDecoder::new(bytes).read_to_string(&mut text).ok()?;
        let mut lines = text.split('\n').filter(|l| !l.is_empty());
        let header = json::parse(lines.next()?)?;
        if !header.is_object() || header.get("format").and_then(Value::as_str) != Some("endstep-replay") {
            return None;
        }
        let mut frames = Vec::new();
        for line in lines {
            let v = json::parse(line)?;
            if !v.is_object() {
                return None;
            }
            frames.push(v);
        }
        Some(ReplayFile { header, frames })
    }

    pub fn states(&self) -> Vec<GameState> {
        state_values(&self.frames).iter().filter_map(GameState::from_value).collect()
    }
}

/// Uno stato (dizionario) per ogni frame `key` o `diff`, in ordine; i frame che non producono
/// uno stato valido si saltano.
pub fn state_values(frames: &[Value]) -> Vec<Value> {
    let mut out = Vec::new();
    let mut current: Option<Value> = None;
    for f in frames {
        match f.get("k").and_then(Value::as_str) {
            Some("key") => match f.get("state") {
                Some(s) if s.is_object() => current = Some(s.clone()),
                _ => continue,
            },
            Some("diff") => {
                let (Some(cur), Some(p)) = (current.as_ref(), f.get("patch").filter(|p| p.is_object())) else {
                    continue;
                };
                current = Some(patch::apply(cur, p));
            }
            _ => continue,
        }
        if let Some(cur) = &current
            && cur.is_object()
            && GameState::from_value(cur).is_some()
        {
            out.push(cur.clone());
        }
    }
    out
}
