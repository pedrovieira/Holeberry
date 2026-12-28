# Supported Browsers

Holeberry can read the domain from your current browser tab and unblock it. This page lists every browser Holeberry supports, grouped by the engine they're built on. The list mirrors the `Browser` enum in `Packages/HoleberryCore/Sources/HoleberryCore/Services/BrowserDetector/Browser.swift`.

## WebKit

| Browser | Bundle ID |
| --- | --- |
| Safari | `com.apple.Safari` |
| Safari Technology Preview | `com.apple.SafariTechnologyPreview` |
| Orion | `com.kagi.kagimacOS` |
| Orion RC | `com.kagi.kagimacOS.RC` |
| Zigzag[^8] | `wang.zigao.zigzag` |

## Chromium (Blink)

| Browser | Bundle ID |
| --- | --- |
| Chromium / Ungoogled Chromium[^1] | `org.chromium.Chromium` |
| Google Chrome | `com.google.Chrome` |
| Google Chrome Beta | `com.google.Chrome.beta` |
| Google Chrome Dev | `com.google.Chrome.dev` |
| Google Chrome Canary | `com.google.Chrome.canary` |
| Microsoft Edge | `com.microsoft.edgemac` |
| Microsoft Edge Beta | `com.microsoft.edgemac.beta` |
| Microsoft Edge Dev | `com.microsoft.edgemac.dev` |
| Microsoft Edge Canary | `com.microsoft.edgemac.canary` |
| Brave Browser | `com.brave.Browser` |
| Brave Browser Beta | `com.brave.Browser.beta` |
| Brave Browser Nightly | `com.brave.Browser.nightly` |
| Arc | `company.thebrowser.Browser` |
| Dia | `company.thebrowser.dia` |
| Ardia | `com.ardia.browser` |
| Yab (regular tabs only)[^2] | `dev.serafim.fast` |
| Yab Dev (regular tabs only)[^2] | `dev.serafim.fast.dev` |
| Opera | `com.operasoftware.Opera` |
| Opera Next | `com.operasoftware.OperaNext` |
| Opera Developer | `com.operasoftware.OperaDeveloper` |
| Opera GX | `com.operasoftware.OperaGX` |
| Opera Neon | `com.operasoftware.OperaNeon` |
| Opera Air | `com.operasoftware.OperaAir` |
| Perplexity Comet | `ai.perplexity.comet` |
| Yandex Browser | `ru.yandex.desktop.yandex-browser` |
| Ecosia Browser | `org.ecosia.browser` |
| Vivaldi | `com.vivaldi.Vivaldi` |
| Vivaldi Snapshot | `com.vivaldi.Vivaldi.snapshot` |
| Helium | `net.imput.helium` |
| Dew[^3] | `com.dewbrowser.macos` |
| Cra[^4] | `dk.kildahl.cra` |
| Melon[^5] | `surf.melon.browser` |
| Bay / Bay Nightly[^6] | `in.krishkalaria.bay` |
| Aside | `at.studio.AsideBrowser` |
| Phi[^7] | `com.phibrowser.Mac` |
| Phi Canary[^7] | `com.phibrowser.canary.Mac` |

## Gecko (Firefox family)

| Browser | Bundle ID |
| --- | --- |
| Firefox | `org.mozilla.firefox` |
| Firefox Developer Edition | `org.mozilla.firefoxdeveloperedition` |
| Firefox Nightly | `org.mozilla.nightly` |
| Zen Browser | `app.zen-browser.zen` |
| Waterfox | `net.waterfox.waterfox` |
| Floorp | `app.floorp.Floorp` |
| LibreWolf | `net.librewolf.librewolf` |
| Pale Moon | `org.mozilla.pale moon` |
| SeaMonkey | `org.mozilla.seamonkey` |

## How tab detection works

- **WebKit (Safari, Orion, Zigzag) and Chromium-based browsers** — Holeberry uses AppleScript to ask the browser for its active tab URL. macOS asks for Automation permission on first use (System Settings → Privacy & Security → Automation); without it, tab detection is unavailable for that browser.
- **Firefox, Zen Browser, Waterfox, Floorp, LibreWolf, Pale Moon, and SeaMonkey** — Holeberry reads the browser's last saved session file from its profile folder directly (`sessionstore-backups/recovery.jsonlz4`, then `sessionstore-backups/recovery.baklz4` for the Firefox family; `sessionstore.js` for Pale Moon and `sessionstore.json` for SeaMonkey, both at the profile root), so no Automation permission is needed. Holeberry reads the profile of the browser process that was last activated, found from the profile lock file that process holds open, so separate profiles and Firefox's profile manager work. If Holeberry cannot read that process's open files, or finds no profile lock in them, it falls back to the default profile in `profiles.ini`. In that case, with more than one profile open, Holeberry can report the URL from the default profile instead of the activated one. This method is **experimental and not fully tested** and may break with future browser versions.

  > **Note:** On macOS 27 and later, access to those files needs a one-time toggle under System Settings → Privacy & Security → Files & Folders (Holeberry → your browser); Holeberry links to that setting when access is blocked.

  > **Note:** The URL is the one in the browser's last session save. Firefox saves at most every 15 seconds (Zen 60 seconds) and only when tab content changes, so a plain tab switch or window focus can stay unreported for minutes. Just after launch, before the first save, there is no URL. There is no URL when the top window was a private window at the last session save. Until the next save, the previous URL can still show. Firefox's "Never remember history" setting gives no URL.

## History check before unblocking

Before it unblocks the current tab, Holeberry checks the last 15 minutes of Pi-hole queries from this Mac. If Pi-hole allowed the site, Holeberry warns you first, and you can still choose **Unblock Anyway**. Holeberry skips this check when it cannot find the local IP address of this Mac. To turn this off, go to Settings → General → Browser Tab → "Warn when Pi-hole isn't blocking the site".

## Missing a browser?

Holeberry is an independent, open-source project. If your browser is not listed, open an issue on GitHub — new browsers are easy to add.

[^1]: Chromium and Ungoogled Chromium both use the application name `Chromium` and the same bundle ID. Holeberry detects both through one browser entry and uses the same AppleScript strategy.

[^2]: Yab and Yab Dev hide private tabs from AppleScript, so Holeberry cannot read their URLs. Use a regular window for browser-tab unblocking.

[^3]: In Dew split view, Holeberry reads only the main page, not the side page. Use "Unblock Current Tab" only when the page you want is the main page.

[^4]: Cra does not show Little Windows and Peeks to AppleScript, so Holeberry reads the page in the main window behind them. Use "Unblock Current Tab" only when the page you want is in a main Cra window.

[^5]: Melon does not show private windows, Little Melon windows, and peeks to AppleScript, so Holeberry reads the page in the regular window behind them. Use "Unblock Current Tab" only when the page you want is in a regular Melon window. AppleScript support needs Melon 1.0.23 or later.

[^6]: Bay and Bay Nightly do not show peeks and pop-up windows to AppleScript, so Holeberry reads the page in the main window behind them. Use "Unblock Current Tab" only when the page you want is in a main Bay or Bay Nightly window. The two apps use the same bundle ID, so Holeberry tells them apart by the app's file name. Keep the name `Bay Nightly.app`.

[^7]: Phi and Phi Canary do not show Incognito Spaces, Kiosk windows, and Peeks to AppleScript. In an Incognito Space, Holeberry gets no URL. With a Kiosk window or a Peek in front, Holeberry reads the page in the regular window behind it. Use "Unblock Current Tab" only when the page you want is in a regular Phi tab.

[^8]: Zigzag does not show private windows and Zigzag Mini to AppleScript, so Holeberry reads the page in the regular window behind them. Use "Unblock Current Tab" only when the page you want is in a regular Zigzag window.
