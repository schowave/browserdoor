//! A direct open (SPEC 4.1): links the domain rules send to one target, held for [`WINDOW`] so
//! links that follow join them before they open. The app feeds it links that arrive while no
//! picker is open, starts a timer for each hold and opens what [`DirectOpen::expire`] hands back.

use std::time::Duration;

use crate::catalog::CatalogState;
use crate::target::Target;

/// How long a direct open waits for links that follow.
pub const WINDOW: Duration = Duration::from_millis(300);

/// Links waiting to open in `target`. `number` tells this hold from a later one.
#[derive(Debug, Clone)]
pub struct Held {
    pub number: u64,
    pub links: Vec<String>,
    pub target: Target,
    /// The catalog the links were matched against, so links that follow don't discover again.
    catalog: CatalogState,
}

/// What to do with links that arrived.
#[derive(Debug)]
pub enum Decision {
    /// Start a timer for [`WINDOW`], then call [`DirectOpen::expire`] with `number`.
    Hold { number: u64 },
    /// Show the picker with these links (held ones first) and this catalog.
    Picker { links: Vec<String>, catalog: Box<CatalogState> },
}

#[derive(Debug, Default)]
pub struct DirectOpen {
    held: Option<Held>,
    holds: u64,
}

impl DirectOpen {
    pub fn held(&self) -> Option<&Held> {
        self.held.as_ref()
    }

    /// Links arrived while no picker is open. Held links join them, ahead of them, and the rules
    /// decide again for all; `discover` runs only when nothing is held.
    pub fn arrive(&mut self, links: Vec<String>, discover: impl FnOnce() -> CatalogState) -> Decision {
        let (links, catalog) = match self.held.take() {
            Some(mut held) => {
                held.links.extend(links);
                (held.links, held.catalog)
            }
            None => (links, discover()),
        };
        let Some(target) = catalog.direct_target(&links).cloned() else {
            return Decision::Picker { links, catalog: Box::new(catalog) };
        };
        self.holds += 1;
        let number = self.holds;
        self.held = Some(Held { number, links, target, catalog });
        Decision::Hold { number }
    }

    /// The timer of hold `number` ran out: the links to open now, or None if links joined since.
    pub fn expire(&mut self, number: u64) -> Option<Held> {
        self.held.take_if(|held| held.number == number)
    }

    /// Browserdoor quits: the held links, to open now instead of losing them.
    pub fn flush(&mut self) -> Option<Held> {
        self.held.take()
    }
}
