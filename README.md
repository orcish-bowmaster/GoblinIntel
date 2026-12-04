# GoblinIntel

**Part of the GoblinWorks suite for WoW Forever (1.60.1).**

Open-World Bestiary and TTK / Opener Log for **WoW Forever (`1.60.1` / Interface `16001`)**.

## Features

- **NPC-ID Keyed Bestiary**: Automatically logs open-world mobs keyed by NPC ID parsed from `UnitGUID` (strictly guarded with `issecretvalue`), recording level, max HP, zone, and kill counts.
- **Opener & Spell-Set TTK Grouping**: Measures time-to-kill from your first player cast (`UNIT_SPELLCAST_SUCCEEDED`) to GUID-matched `UnitIsDead("target")` (with `PLAYER_REGEN_ENABLED` fallback) and groups clean solo 1v1 kills by **opener + canonical sorted unique spell set** so samples aggregate meaningfully.
- **Capped Running Aggregates**: Stores compact running statistics (`count`, `avgTTK`, `minTTK`, `maxTTK`, `avgMana`, `avgHpLost`) per opener/spell-set bucket with hard caps on mobs (500) and buckets per mob (20) so SavedVariables stay small.
- **Gear & Level Epoch Filtering**: Tags aggregates with your current level and equipped weapon IDs so you can toggle between Current Gear/Level and All History.
- **Target Mini-Card & Bestiary Window**: Draggable Target Mini-Card appears when targeting a recorded mob, alongside a searchable `/gintel` Bestiary window.

## Slash Commands

- `/gintel` - Open or close the Bestiary window
- `/gintel card` - Toggle the Target Mini-Card
- `/gintel epoch` - Toggle Current Gear/Level vs. All History filter
- `/gintel clear` - Clear all saved bestiary data

## License

MIT License. Copyright (c) 2026 orcish-bowmaster.
