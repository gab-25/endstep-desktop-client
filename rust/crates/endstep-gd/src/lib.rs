//! Estensione gdext del client Endstep: espone a Godot il core Rust (`endstep-core`).

use godot::prelude::*;

pub mod convert;
pub mod core;
pub mod decks;
pub mod game;
pub mod net;
pub mod protocol;
pub mod runtime;
pub mod services;
pub mod settings;

struct EndstepExtension;

#[gdextension]
unsafe impl ExtensionLibrary for EndstepExtension {}
