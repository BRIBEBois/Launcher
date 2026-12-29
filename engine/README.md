# The engine under Launcher 2

This folder is what lets Launcher 2 keep games inside itself and run them. It's a trimmed copy of
[Strata 4.0](https://github.com/huzaifahshahid71-ops/Strata) (commit `3221d76`), which builds on
[LiveContainer](https://github.com/LiveContainer/LiveContainer). `native/` stays the single place for the launcher's own
screens, playtime and achievements: the project here compiles them in.

- `LiveContainerSwiftUI/Launcher2/`: the parts that join the two (how the app starts, adding and opening games).
- `LiveContainer/StrataPlayJournal.*`: times a game while it's in front, with no change to the game.
- `build.sh`: builds `Launcher2-one.ipa`. Test builds use their own app ID, `io.github.bribebois.launcher2.one`.

Left out of the copy: SideStore, the 32-bit runtime, frame generation, StosSign, and Strata's own icon and artwork.
Strata's JIT code is still in this folder, but Launcher 2 doesn't use it: every game opens without JIT, there's no setup page,
and `build.sh` leaves the JIT helper out of the app.

## Licence

Strata and LiveContainer are under the GNU AGPL 3.0 (`LICENSE`), so the app built from this folder and `native/` together is
too: anyone who gets the app can ask for this source. Everything else that's included is listed in `THIRD_PARTY_NOTICES.md`.
