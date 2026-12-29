# Third-party data

The app bundles two data files built from other people's data. Their terms cover only those files, not the app's source code.

## Stars: `Sources/SkyCore/Resources/stars.json`

Adapted from the [HYG database](https://codeberg.org/astronexus/hyg) v4.1 by David Nash (astronexus), which is licensed
under [Creative Commons Attribution-ShareAlike 4.0 International](https://creativecommons.org/licenses/by-sa/4.0/).

Changes: `scripts/build_catalog.py` keeps only stars of apparent magnitude 6.5 or brighter, converts right ascension
from hours to degrees, rounds values and keeps a subset of the columns.

As an adaptation, `stars.json` is licensed under the same CC BY-SA 4.0 license.

## Elite: Dangerous systems: `Sources/SkyCore/Resources/ed_systems.json`

System names, IDs and coordinates from an [EDSM](https://www.edsm.net) nightly dump (`systemsWithCoordinates`), matched to
the HYG stars by `scripts/match_dump.py` and `build-ed-map`. EDSM publishes its dumps without a stated license. Elite:
Dangerous and its galaxy are © Frontier Developments plc.

## Live lookups

System details are fetched from EDSM and Powerplay status from [Spansh](https://spansh.co.uk) while the app runs; none of
that data is stored in this repository. Inara is only linked to.

ED Sky Spotter is not affiliated with or endorsed by Frontier Developments, EDSM, Spansh or Inara.
