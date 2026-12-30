//! Estensione gdext del client Endstep: espone a Godot il core Rust (`endstep-core`).

use godot::prelude::*;

pub mod convert;
pub mod core;
pub mod protocol;
pub mod runtime;

struct EndstepExtension;

#[gdextension]
unsafe impl ExtensionLibrary for EndstepExtension {}
