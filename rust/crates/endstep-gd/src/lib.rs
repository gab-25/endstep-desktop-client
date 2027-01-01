//! Estensione gdext del client Endstep: espone a Godot il core Rust (`endstep-core`).

use godot::init::InitStage;
use godot::prelude::*;

pub mod convert;
pub mod core;
pub mod decks;
pub mod game;
pub mod limited;
pub mod net;
pub mod protocol;
pub mod ranked;
pub mod runtime;
pub mod services;
pub mod settings;

struct EndstepExtension;

#[gdextension]
unsafe impl ExtensionLibrary for EndstepExtension {
    /// Prima che il motore si spenga si liberano gli oggetti Godot tenuti in strutture
    /// `thread_local` (operazioni in attesa, cache dei verdetti): distrutti dopo, a fine thread,
    /// chiamerebbero un motore che non c'è più e l'app andrebbe in crash all'uscita.
    fn on_stage_deinit(stage: InitStage) {
        if matches!(stage, InitStage::MainLoop | InitStage::Scene) {
            runtime::release_godot_objects();
            decks::deck_legality::release_godot_objects();
        }
    }
}
