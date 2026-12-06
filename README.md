# Warbound Gear Router

Warbound Gear Router (WBGR) helps manage Warbound and Bind-on-Equip (BoE) gear across your World of Warcraft characters by recommending where each item is most useful.

Designed for players with large alt rosters, WBGR helps decide what to equip, what to send to another character, what to retain for later use, and what can be cleaned up.

## Download

The latest packaged release is available on CurseForge:

https://www.curseforge.com/wow/addons/warbound-gear-router

## Features

- Routes Warbound and Bind-on-Equip (BoE) gear across your roster
- Configurable character priorities and item-level upgrade thresholds
- Supports Current Spec, All Specs, and Custom Spec routing
- Handles armor, jewelry, trinkets, weapons, shields, and off-hands
- Supports 1H + Off-hand, 1H + Shield, Dual 1H, and Fury Dual 2H
- Gear Finder shows best upgrades, retained gear, and outgoing gear
- Gather Gear finds compatible gear the current character may be able to use
- Gear Search locates tracked gear across Bags, Personal Banks, the Warband Bank, and Mail
- To Do highlights transfers and other items needing attention
- Mail Router helps transfer gear between characters
- Storage Cleanup (Beta) helps classify excess tracked gear as KEEP, CLEAN UP, or NEEDS ATTENTION
- Persistent manual KEEP / DISPOSE overrides for specific physical copies
- Configurable tooltip styles with optional detailed Shift + Hover routing information
- Optional Bagnon overlays and item-location highlighting
- Built-in Getting Started, routing documentation, FAQ, Gear Reference, and command help

## Requirements

WBGR uses DataStore for saved cross-character information.

Because DataStore depends on AddonFactory, and AddonFactory is distributed with Altoholic, users should install the Altoholic package even if they do not use the Altoholic UI itself. Altoholic can be disabled while AddonFactory and the required DataStore modules remain enabled.

Required runtime modules:

- AddonFactory (distributed with Altoholic)
- DataStore
- DataStore_Characters
- DataStore_Inventory

Optional:

- DataStore_Containers
- DataStore_Talents

## Getting Started

Log into the characters you want WBGR to track. For the most accurate spec and weapon routing, switch to each spec you want tracked and equip its intended weapon setup at least once.

Open WBGR using the minimap button or:

`/wbgr`

Start with the Roster tab to configure character priority, participation, specs, weapon eligibility, and upgrade thresholds. Then use:

- Gear Finder → Recommendations for upgrades and routing actions
- Gather Gear to find other potentially usable gear
- Gear Search to locate tracked gear across your warband
- To Do to work through transfers and other remaining actions
- Storage Cleanup (Beta) to review excess retained gear when enabled

## How Routing Works

WBGR first looks for characters who meet your configured item-level upgrade threshold. If none qualify, it considers smaller positive upgrades. After that, it can retain useful gear for characters who may use it later. Within each group, your configured roster priority determines who receives the item first.

Soulbound gear is never routed to another character. WBGR may use compatible Soulbound weapons or trinkets a character already owns as part of its comparison baseline, but only transferable Warbound/BoE gear is considered for cross-character routing.

## Important

WBGR is primarily an inventory and alt-gearing management tool. It evaluates upgrades primarily by item level while respecting primary-stat compatibility and spec-aware trinket eligibility. It does not calculate stat weights, simulate characters, or determine whether a lower-item-level item may be better because of secondary stats, special effects, or encounter-specific considerations.

Storage Cleanup is **Beta, optional, and OFF by default**. WBGR does not automatically sell, destroy, disenchant, or mail items just because Cleanup classifies them as surplus.

## Current Version

**v0.73g** — Retail WoW 12.1.7

## License

Warbound Gear Router is released under the GNU General Public License v3.0 (GPL-3.0).
