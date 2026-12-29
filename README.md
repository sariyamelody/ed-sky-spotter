# ED Sky Spotter

Point your iPhone at the night sky, put a star in the reticle, and get its **Elite: Dangerous** system — Inara link,
permit status, primary star/scoopability, allegiance/economy/population, stations — in about a second.

## Build
Needs Xcode (the full app, not just Command Line Tools — select it with
`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`)  and a physical iPhone (the simulator has no camera or gyro).

    brew install xcodegen
    xcodegen                    # creates EDSkySpotter.xcodeproj from project.yml
    open EDSkySpotter.xcodeproj # set your Team + bundle id under Signing, run on device

Core logic is a plain Swift package (`SkyCore`); run `swift test` on any Mac (19 tests).

## How it works
1. CoreMotion (`xTrueNorthZVertical`) gives the camera direction; CoreLocation + clock give sidereal time → RA/Dec,
   precessed back to J2000.
2. Nearest bright star within 3° from a bundled HYG catalog (8,920 stars, mag ≤ 6.5; `scripts/build_catalog.py`).
3. EDSM lookup: one batched request for candidate names (proper, Bayer, Flamsteed, Gliese, HIP/HD/HR). A name
   hit is only accepted if EDSM's coordinates match the real star's position (ED axes: x=−Y_gal, y=Z_gal, z=X_gal).
4. Inara link: `https://inara.cz/elite/starsystem/?search=<name>` (goes straight to the system page).

Tap the sky to **freeze** the target so you can lower the phone and read/tap through. Chips list other stars in the
reticle. The scope button shows alt/az/RA/Dec — Polaris should read altitude ≈ your latitude, azimuth ≈ 0°.

A phone preview shows only the brightest few stars, so two things are on by default: the AR overlay (sparkles button),
which rings naked-eye stars (mag ≤ 4) where the app thinks they are, and night camera mode (moon button: up to 1/10 s exposure,
max ISO, focus at infinity; switch it off in daylight). A real star sitting off-centre in its ring shows the pointing error.
The Sun, Moon and planets (Mercury to Saturn) are drawn as filled discs in their traditional colours. When a locked star
leaves the screen, orange carets on the edge point back to it.

**Calibrate from snapshot** (sparkles menu, the recommended way): aim the camera at a few bright stars and tap Capture;
after a 2 s countdown the app freezes a brightened camera frame together with its own sensor reading. Lower the phone,
then drag, twist and pinch the predicted rings onto the stars in the picture and tap Save. The offset becomes the compass
correction. It uses the app's own sensors, because Camera-app photos showed a compass about 5° different from the app's.

**Calibrate compass** (sparkles menu): point the phone's top edge at a bright star, planet or the Moon, sighting along
the edge by eye, and hold still. After 1.5 s steady it buzzes and corrects the compass heading (the weak sensor; tilt
comes from gravity). The camera never has to see the star and nothing is tapped while aiming. The target is the
brightest-class object (Moon, planets, stars mag ≤ 1.5) nearest where the edge points, within 8°. The correction is
saved and logged with a tilt check; "Reset calibration" clears it. While aiming, a heading-up sky map shows the bright objects
above the horizon and where the edge points, with a "raise / turn" hint toward the nearest one. Only objects up to 45° high are used (higher ones turn a
small sideways miss into a large compass error), and a hold whose tilt misses the object by more than 1.5° is not saved.

Each run writes a log to the app's `Documents/logs` (events plus a status line every 5 s: pointing, compass calibration,
real camera exposure, CPU, temperature). Pull it with
`xcrun devicectl device copy from --device <UDID> --domain-type appDataContainer --domain-identifier com.example.edskyspotter --source Documents/logs/<file> --destination .`.
Lock onto a star with the real star centred and the LOCK line gives the pointing error.

## Known limits
- Not every real star exists in ED (many HIP-numbered ones don't); those show "no Elite system" with names tried.
- EDSM's `sphere-systems` (position search) was returning 503 when built, so there is no coordinate-only fallback.
- Satellites aren't shown, and planets can't be selected; proper motion is ignored.

Data: HYG database (CC BY-SA 4.0), EDSM; see [NOTICE.md](NOTICE.md). Not affiliated with Frontier Developments or Inara.

## How stars are matched to ED systems

`ed_systems.json` is built from a full EDSM dump (`scripts/match_dump.py`, then `build-ed-map --merge`).

- **Names first**: proper / Bayer / Flamsteed(+Bayer) / Gliese / HIP / HD / HR spellings, accepted only if the system sits where the star does.
- **Then position**: ED's galaxy is real J2000 positions run through the *B1950* galactic matrix (≈0.70° off; `EDCoordinates`), with real distances and no proper motion. Stars ED names differently (Achernar → "Achenar", ζ Persei → "Atik") are paired by direction and distance:
  - `via: "position"`: within 0.15 ly of the expected spot (as reliable as a name match).
  - `via: "direction"`: same bearing but ED's distance differs (≤150 ly); the card warns in orange.
- **Validation** (Dec 2026): 8,656 of 8,920 stars matched (97.0%). Hold-out on name-matched stars: position rule agrees 99.7%. Null-sky test (directions shifted 0.8°): 2 false positives of 1,474 (0.1%), both with gaps over 240 ly, which led to the 150 ly cap. Design reviewed by the Fable oracle (tiers, name-contradiction check, null test were its suggestions).
- **Known gaps**: ~200 stars have no catalog distance; merged binaries may show "not in game"; Mizar/Alcor-style moved systems can't be recovered by position.
