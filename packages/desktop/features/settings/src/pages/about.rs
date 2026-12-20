//! Settings › About: the fork's site, description, trademark line, typeface credit and the
//! Third-party notices dialog link, centred in a 560 pt column.

pub mod notices;

use rune::{El, Link, LinkPaint, TextStyle, Tx, col, text};
use opencode_ui::palette::Pal;

pub use self::notices::{NoticesState, close as close_notices, dialog as notices_dialog};
use crate::host::SettingsHost;

/// `.settings-about-content`: 13 on 20 at 440, -0.04 tracking.
const BODY: TextStyle = TextStyle::new(13.0, 440.0).lh(20.0).tracking(-0.04);

/// Legacy `AboutInfo` fallback; GitHub Copilot Code never queries contributor APIs.
pub const FALLBACK_OTHERS: u32 = 935;

const WEBSITE: &str = "github.com/RenFontes/github-copilot-code";
const DESCRIPTION: &str = "GitHub Copilot Code, a fork of OpenCode focused on GitHub Copilot";
const TRADEMARK: &str = "GitHub Copilot Code is a fork of OpenCode. OpenCode is a registered trademark of Anomaly Innovations, Inc.";
const TYPESET: &str = "Typeset in Inter and OpenMono";
const NOTICES: &str = "Third-party notices";

fn open_notices(host: &mut dyn SettingsHost, tx: &mut Tx) {
    notices::open(host, tx);
}

pub fn view<H: SettingsHost + 'static>(_s: &H, p: &Pal) -> El {
    let link_hover = LinkPaint::new().color(p.text).underline(p.text);
    let site = text(WEBSITE)
        .key("settings-about-site")
        .dir(rune::Direction::Ltr)
        .font(BODY)
        .color(p.faint)
        .link(
            Link::new(0..WEBSITE.len(), "https://github.com/RenFontes/github-copilot-code")
                .role("link")
                .label(WEBSITE)
                .hover(link_hover),
        )
        .on_link(|s: &mut H, url: &str, tx: &mut Tx| crate::open_external(s, url, tx));
    let notices = text(NOTICES)
        .key("settings-about-notices")
        .font(BODY)
        .color(p.muted)
        .link(Link::new(0..NOTICES.len(), "notices").role("button").label(NOTICES).hover(link_hover))
        .on_link(|s: &mut H, _: &str, tx: &mut Tx| open_notices(s, tx));
    let line = |key: &str, words: &str| {
        text(words.to_owned())
            .key(key.to_owned())
            .font(BODY)
            .color(p.muted)
            .wrap()
            .align(rune::Align::Center)
    };
    let content = col()
        .key("settings-about-content")
        .w_full()
        .max_w(560.0)
        .min_h(462.0)
        .pt(80.0)
        .pb(80.0)
        .gap(24.0)
        .items_center()
        .child(site)
        .child(
            col()
                .key("settings-about-details")
                .w_full()
                .items_center()
                .gap(16.0)
                .child(line("description", DESCRIPTION))
                .child(line("trademark", TRADEMARK))
                .child(line("typeset", TYPESET))
                .child(notices),
        );
    col().key("settings-about").w_full().px(24.0).items_center().child(content)
}

/// Polls the web notices asset loader; native notices are embedded in the binary.
pub fn poll(s: &mut dyn SettingsHost, _now: f64, tx: &mut Tx) -> bool {
    #[cfg(target_arch = "wasm32")]
    let changed = notices::poll(s);
    #[cfg(not(target_arch = "wasm32"))]
    let changed = {
        let _ = s;
        false
    };
    if changed {
        tx.instant();
    }
    changed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn about_copy_matches_requested_lines() {
        assert_eq!(WEBSITE, "github.com/RenFontes/github-copilot-code");
        assert_eq!(DESCRIPTION, "GitHub Copilot Code, a fork of OpenCode focused on GitHub Copilot");
        assert_eq!(TRADEMARK, "GitHub Copilot Code is a fork of OpenCode. OpenCode is a registered trademark of Anomaly Innovations, Inc.");
        assert_eq!(TYPESET, "Typeset in Inter and OpenMono");
        assert_eq!(NOTICES, "Third-party notices");
    }
}
