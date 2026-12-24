//! What the player sets that changes what the tuner hears.

use diapason_dsp::chain::Selection;
use diapason_dsp::lock::DEFAULT_TOLERANCE_CENTS;
use diapason_dsp::range::Range;

/// The [`crate::Analyzer`]'s settings. They reach it through [`crate::Engine::set_tuner`],
/// latest-wins; a [`crate::Command`] goes to the callback, which has no use for them.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct TunerSettings {
    /// The range to listen in, or the one to start from.
    pub selection: Selection,
    /// The reference A4, in hertz: which note a frequency is nearest, for [`crate::Reading::locked`].
    pub a4_hz: f64,
    /// How far from the note still counts as in tune, in cents, clamped to what
    /// `diapason_dsp::lock` allows.
    pub tolerance_cents: f64,
}

impl Default for TunerSettings {
    /// A guitar in standard tuning: from the middle range, at A4 = 440 Hz, within 3 cents.
    fn default() -> Self {
        Self {
            selection: Selection::Auto(Range::Mid),
            a4_hz: 440.0,
            tolerance_cents: DEFAULT_TOLERANCE_CENTS,
        }
    }
}
