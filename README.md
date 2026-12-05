<p align="center">
  <img src="docs/readme/brand/goblinintel-banner.png" width="100%" alt="GoblinIntel, live spell icon sequence, idle vs move gaps, and XP grind timer for World of Warcraft Forever">
</p>

<p align="center">
  <b>See every spell you cast, where you paused, how much mana you spent, and how many mobs until your next level.</b><br>
  A compact, Details-inspired open-world combat bar with real WoW spell icons, Idle vs. Move gap detection, and a clickable Last 5 Kills log.<br>
  100% secret-safe on WoW Forever 1.60.1 with zero forbidden combat log calls and zero dependencies.
</p>

<p align="center">
  <img src="docs/readme/brand/badge-client.svg" alt="client: WoW Forever 1.60.1 (16001)">
  <img src="docs/readme/brand/badge-version.svg" alt="version: v0.1.0">
  <img src="docs/readme/brand/badge-deps.svg" alt="dependencies: zero (pure Lua)">
  <br>
  <img src="docs/readme/brand/badge-feature1.svg" alt="combat: icons + idle/move gaps">
  <img src="docs/readme/brand/badge-feature2.svg" alt="leveling: rested-aware XP timer">
  <img src="docs/readme/brand/badge-license.svg" alt="license: MIT">
</p>

<p align="center">
  <a href="https://github.com/orcish-bowmaster/GoblinIntel/releases/latest"><img src="docs/readme/brand/download.svg" alt="Download GoblinIntel v0.1.0"></a>
</p>

<p align="center">
  <a href="#what-it-does-in-plain-english">What it does</a> ·
  <a href="#idle-gaps-vs-move-gaps">Idle vs Move gaps</a> ·
  <a href="#rested-aware-level-timer">XP grind timer</a> ·
  <a href="#open-world-bestiary">Bestiary</a> ·
  <a href="#the-goblinworks-family">GoblinWorks family</a> ·
  <a href="#get-goblinintel">Get it</a>
</p>

<br>

Think of **GoblinIntel** like a tiny instant-replay camera sitting in the corner of your screen while you level or farm. Every time you fight a monster, it shows your damage, your pet's damage, how much Mana/Rage/Energy you spent, the exact row of **spell icons** you pressed, where you hesitated, and how many more of those monsters it will take to level up.

| | | |
|---|---|---|
| **Visual Spell Sequence** displays real `24x24` WoW spell icons in exact cast order, with red borders on casts after a gap and cyan borders for pet casts | **Live Damage & Resource Spent** tracks your damage + pet damage via native `C_DamageMeter` and exact Mana/Rage/Energy spent via `C_Spell.GetSpellPowerCost` | **Idle vs. Move Gap Monitor** separates standing still doing nothing (`IDLE GAP!`) from moving without hitting instants (`Move Gap`) |
| **Smart Activity Detection** never falsely flags casting, channeling (*Drain Life*), wanding, or melee auto-attacking as a gap, and ignores pet skills | **Rested-Aware XP & Alt Tracker** estimates mobs/time to next level AND tracks Rested XP across all your alts with live offline estimation (`/gintel alts`) | **Clickable Last 5 Kills + Bestiary** lets you click any of your last 5 kills to inspect its full icon sequence, plus `/gintel bestiary` for long-term logs |

## What it does in plain English

When you install GoblinIntel, a sleek translucent bar appears in the bottom-right corner (drag it anywhere, or type **`/gintel`** to show/hide it):

1. **Header:** Shows the creature you are fighting and a live **Time-to-Kill (TTK)** stopwatch.
2. **Damage + Mana Bar:** Class-colored bar showing your damage, DPS, and exact Mana/Rage/Energy/Focus spent. (A cyan **Pet Bar** appears automatically if your pet deals damage.)
3. **Spell Icon Strip:** Shows every spell you cast during the fight from left to right. Hover any icon to see the spell name, exact timestamp (`+2.4s`), mana cost, and whether you paused before casting it.
4. **Action Pace Bar:** Stays green while you are actively fighting, turns purple for **Move Gaps**, and flashes red for **Idle Gaps**.
5. **Next-Level & Account Rested Bar:** Shows roughly how many more of that mob you need and how long it will take to level up. Hover it to see every alt's live Rested XP %, or click it to open `/gintel alts`.
6. **Last 5 Kills:** Click any of your last 5 kills to load that fight's full spell icon strip, TTK, damage, mana spent, and gaps into the top view.

## Idle gaps vs. Move gaps

GoblinIntel only counts a gap when **you** (not your pet) are in combat and NOT casting, NOT channeling, NOT wanding/auto-shooting, and NOT melee auto-attacking for more than `1.6s`:

- **Green (`Active` / `Casting` / `Channeling` / `Wanding` / `Attacking`):** You are keeping your rotation rolling.
- **Purple (`Move Gap`):** You have been moving for `>1.6s` without firing an instant or auto-attacking.
- **Crimson (`IDLE GAP!`):** You have been standing still for `>2.4s` without doing anything.

Hover any kill in your Last 5 list to see both numbers side by side (`Idle Gap: 0.4s | Move Gap: 1.8s`).

## Rested-aware level timer

If you have **Rested XP**, GoblinIntel checks `GetXPExhaustion()` so it does not fool you with an overly optimistic 2x estimate:
- It applies the 2x rested XP rate **only** up to your remaining rested XP, then switches to **1x base XP** for the rest of the level (tagging `+145R XP` while rested).
- **Account-Wide Alt Rested Tracker (`/gintel alts`):** Automatically saves each character's level, XP %, rested XP, and whether they logged out in an inn. While you play another character, GoblinIntel estimates offline rested gain live (`+5%` per 8 hours in an inn, `+1.25%` per 8 hours outside, capped at `150%`) and highlights alts that hit **`150% CAPPED`** right at the top. Hover the XP bar for a quick tooltip or click it to open the full alt list.

## Open-world bestiary

Type **`/gintel bestiary`** anytime to open the full searchable Bestiary window:
- Groups solo open-world kills by NPC ID and Zone.
- Compares different openers and spell sets by average TTK, fastest/slowest kill, and Mana spent.
- Includes an optional **Target Mini-Card** (`/gintel card`) that pops up when targeting a mob you have fought before.

## The GoblinWorks family

GoblinIntel is part of **GoblinWorks**, a suite of lightweight, zero-dependency addons built specifically for **WoW Forever (`1.60.1`)**:

<p align="center">
  <img src="docs/readme/brand/goblinworks-family.png" width="100%" alt="The GoblinWorks addon family for World of Warcraft Forever">
</p>

- [**GoblinFrame**](https://github.com/orcish-bowmaster/GoblinFrame) (`/gf`) - Graphics & FPS tuner with 5 tiers, 1-click FPS benchmarks, and safe rollback.
- [**GoblinStacks**](https://github.com/orcish-bowmaster/GoblinStacks) (`/gstacks`) - Consumable checklists, bags/bank tooltips, 1-click vendor restock, and native AH sync.
- [**GoblinExpress**](https://github.com/orcish-bowmaster/GoblinExpress) (`/gexpress`) - Smart mailbox Open All, Gold Only looting, alt routing, and COD protection.
- [**GoblinIntel**](https://github.com/orcish-bowmaster/GoblinIntel) (`/gintel`) - Live open-world combat bar, spell icon sequence, idle vs move gaps, and XP grind timer.
- [**GoblinProbe**](https://github.com/orcish-bowmaster/GoblinProbe) (`/gprobe`) - Per-addon CPU/hitch profiler, memory leak tracker, and anonymized Lua error reports.

## Get GoblinIntel

Built and tested for **World of Warcraft Forever `1.60.1` (`## Interface: 16001`)**.

1. Download **`GoblinIntel-v0.1.0.zip`** from the [Latest Release](https://github.com/orcish-bowmaster/GoblinIntel/releases/latest).
2. Extract the **`GoblinIntel`** folder into:
   ```text
   World of Warcraft\_forever_\Interface\AddOns\
   ```
3. Launch or restart WoW Forever and fight any open-world mob (or type **`/gintel`**).

<details>
<summary><strong>Slash command reference</strong></summary>

| Command | Action |
|---|---|
| `/gintel` or `/goblinintel` | Show or hide the World Combat Bar |
| `/gintel bestiary` | Open the full Bestiary & Opener Log window |
| `/gintel alts` or `/gintel rested` | Open the Account-Wide Rested XP tracker window |
| `/gintel lock` / `/gintel unlock` | Lock or unlock dragging on the World Combat Bar |
| `/gintel reset` | Clear the Last 5 Kills list |
| `/gintel card` | Toggle the Target Mini-Card |
| `/gintel epoch` | Toggle Current Gear/Level filter vs. All History |
| `/gintel clear` | Clear all saved Bestiary and combat bar data |

</details>

## License

MIT. See [LICENSE](LICENSE).
