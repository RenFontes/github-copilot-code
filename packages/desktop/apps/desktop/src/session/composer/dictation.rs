//! Dictation was removed from GitHub Copilot Code: the app no longer integrates with Hex,
//! downloads its installer, or exposes microphone controls. These no-op hooks keep the composer
//! call sites simple while guaranteeing dictation can never start, submit, or hold a recording.

use opencode_kernel::Slot;

use crate::App;

pub(crate) static DICTATION: Slot<()> = Slot::new();

pub(crate) fn is_active(_: &App) -> bool {
    false
}

pub(crate) fn has_error(_: &App) -> bool {
    false
}

pub(crate) fn needs_poll(_: &App) -> bool {
    false
}

pub fn toolbar(_: &App, _: &crate::palette::Pal) -> Option<rune::El> {
    None
}

pub fn preview(_: &App, _: &crate::palette::Pal) -> Option<rune::El> {
    None
}

pub fn overlay(_: &App, _: &crate::palette::Pal) -> Vec<rune::El> {
    Vec::new()
}

pub fn key(_: &mut App, _: &rune::KeyEvent, _: &mut rune::Tx) -> bool {
    false
}

pub fn key_up(_: &mut App, _: &rune::KeyEvent, _: &mut rune::Tx) -> bool {
    false
}

pub fn window_left(_: &mut App, _: bool, _: &mut rune::Tx) {}

pub fn dismiss_error(_: &mut App) -> bool {
    false
}

pub(crate) fn submit_mode(_: &mut App, _: crate::send::SubmitMode, _: &mut rune::Tx) -> bool {
    false
}
