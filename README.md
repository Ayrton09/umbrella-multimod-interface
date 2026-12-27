# Umbrella Multimod Interface (UMI)

![SourceMod](https://img.shields.io/badge/SourceMod-1.12%2B-orange)
![Version](https://img.shields.io/badge/version-1.4.1-blue)
![License](https://img.shields.io/badge/license-GPLv3-green)

A two-phase map voting system for SourceMod servers that run several mods or map
pools at once. Players first vote for a **category**, then for a **map inside
that category** — so a server hosting competitive, aim and retake pools never
mixes them in the same ballot.

Includes nominations, RTV, tie-break runoffs, an admin menu, recent-map history
and Workshop-aware mapcycle entries. All chat and menu text is translated.

---

## How it works

```
                 RTV threshold reached
                 or timelimit nearing
                          |
                          v
   Phase 1  ─────────────────────────────  vote the category
   [ Extend Map ]  [ Competitive ]  [ Aim ]  [ Retake ]  ...
                          |
                          |  winner (ties go to a runoff)
                          v
   Phase 2  ─────────────────────────────  vote the map
   Nominated maps first, then random picks from the winning
   category, skipping anything in the recent-map history.
                          |
                          v
          Map change: instantly, or at round end
```

## Screenshots

| Category vote | Final map vote | Nomination menu |
|:---:|:---:|:---:|
| ![Category vote](assets/images/vote-phase1-category.png) | ![Final map vote](assets/images/vote-phase2-map.png) | ![Nomination menu](assets/images/menu-nominate-category.png) |

## Features

- **Two-phase vote** — category first, map second
- **Nominations** with `!nominate`, shown first in the phase 2 ballot, and
  `!nomlist` to see them
- **Player limits per category**: hide a category from the vote below or above
  a number of players
- **RTV** with configurable ratio and startup delay; once a next map is already
  decided, RTV skips to it when `umi_action_rtv` is `0`, or at round end with `1`
- **Tie-break runoffs** for first-place ties in both phases, with a random
  fallback when the runoff limit is reached
- **Optional countdown before the vote**, with configurable length and sounds
- **Config per category or map**: run a cfg file when the map loads
- **Extend Map** as a phase 1 option, with a per-map extension limit
- **Recent-map history** excluded from nominations and phase 2 options
- **Admin menu**: force vote, set next map, cancel vote, extend, abort a
  scheduled change, reload the mapcycle
- **Workshop-aware entries** with custom display names
- **9 languages**: English, Spanish, Portuguese, Russian, Chinese, German,
  French, Polish, Turkish

## Requirements

SourceMod 1.12 or newer.

## Installation

1. Copy the `addons` and `sound` folders into your game server
2. Edit `addons/sourcemod/configs/umi_mapcycle.txt` with your own map groups
3. Change map, or `sm plugins load umbrella_umi`

On first run UMI generates `cfg/sourcemod/umbrella_multimod_interface.cfg` with
every ConVar below.

The two default vote sounds ship with the plugin under
`sound/admin_plugin/actions/` and are added to the downloads table automatically.

## Commands

| Command | Access | Description |
|---|---|---|
| `!nominate` | everyone | Pick a map for the next phase 2 vote |
| `!nominate <name>` | everyone | Nominate by full or partial name; several matches open a menu with them |
| `!rtv` | everyone | Rock the vote, or change to the decided next map |
| `!unrtv` | everyone | Withdraw your RTV |
| `!nomlist` | everyone | List the nominated maps and who nominated them |

Typing `rtv`, `unrtv`, `nominate` or `nomlist` in chat without a prefix works too.

Admin commands, usable from the server console and RCON:

| Command | Flag | Description |
|---|---|---|
| `sm_umi_force` | `changemap` | Start the map vote now |
| `sm_umi_reload` | `config` | Reload `umi_mapcycle.txt` (clears current nominations) |

## Admin menu

UMI adds a category to the SourceMod admin menu (`!admin`):

| Action | Flag |
|---|---|
| Force vote | `changemap` |
| Set next map (now / round end / map end) | `changemap` |
| Cancel current vote | `changemap` |
| Extend map | `changemap` |
| Abort scheduled map change | `changemap` |
| Reload mapcycle | `config` |

## ConVars

### Voting

| ConVar | Default | Range | Description |
|---|---|---|---|
| `umi_vote_start_time` | `3.0` | 0-60 | Minutes before map end to auto-start a vote. `0` disables it. Needs a `mp_timelimit` to be set |
| `umi_vote_duration` | `20` | 5-60 | Seconds each phase stays open. Runoffs use `umi_tiebreak_time` |
| `umi_vote_warning` | `0` | 0-60 | Seconds of countdown before a vote starts, so nobody votes by accident. `0` disables it |
| `umi_vote_warning_display` | `center` | text | Where the countdown is shown. One or more of `chat` (one message at the start), `center`, `hint` and `hud` (updated every second), separated by spaces. `none` shows no text and only plays the sounds. `hud` falls back to `center` in games without HUD text |
| `umi_max_options` | `6` | 2-10 | Map options in the phase 2 ballot (nominations first, then random) |
| `umi_history_size` | `10` | 0-100 | Recent maps excluded from nominations and phase 2. `0` disables |
| `umi_action_auto` | `1` | 0-1 | After an auto vote: `0` change now, `1` change at round end |
| `umi_action_rtv` | `1` | 0-1 | After an RTV vote: `0` change now, `1` change at round end |
| `umi_strict_map_validation` | `1` | 0-1 | `1` ignores maps that fail `IsMapValid` (missing on the server); `0` allows them. Workshop ID entries are never validated |
| `umi_empty_skip_vote` | `1` | 0-1 | `1` skips the time-based vote while no human players are in game, so an empty server does not rotate to random maps; `0` votes anyway |
| `umi_nominate_enable` | `1` | 0-1 | `0` turns off `!nominate` and `!nomlist` and drops the current nominations |
| `umi_sort_maps` | `1` | 0-1 | Map order in the nomination and admin menus: `0` keeps the mapcycle file order, `1` sorts by displayed name |

### RTV

| ConVar | Default | Range | Description |
|---|---|---|---|
| `umi_rtv_enable` | `1` | 0-1 | `0` turns off `!rtv` and `!unrtv` for players and drops the votes already cast |
| `umi_rtv_ratio` | `0.5` | 0.05-1.0 | Share of human players needed. `0.5` = 50% |
| `umi_rtv_delay` | `2.0` | 0-60 | Minutes after map start before `!rtv` is allowed |
| `umi_rtv_cooldown` | `0` | 0-60 | Minutes before `!rtv` can be used again after a vote ends in Extend Map or an admin cancels it. `0` = no wait |
| `umi_rtv_min_players` | `0` | 0-64 | Human players needed in game before `!rtv` is allowed. `0` = no minimum |

### Extend

| ConVar | Default | Range | Description |
|---|---|---|---|
| `umi_extend_time` | `15` | 1-180 | Minutes added per extension |
| `umi_extend_limit` | `2` | 0-20 | Extensions allowed per map. `0` hides the Extend Map option |

### Tie-break

| ConVar | Default | Range | Description |
|---|---|---|---|
| `umi_tiebreak_enable` | `1` | 0-1 | `0` picks a random winner instead of a runoff |
| `umi_tiebreak_time` | `15` | 5-60 | Runoff duration in seconds |
| `umi_tiebreak_max_rounds` | `1` | 0-5 | Runoffs before falling back to random |
| `umi_tiebreak_announce` | `1` | 0-1 | Announce ties and random fallbacks in chat |

### Sounds

| ConVar | Default | Description |
|---|---|---|
| `umi_sound_set` | *(empty)* | Voice for the countdown before a vote: `tf2`, `metrocop`, `overwatch` or your own. Empty for none |
| `umi_sound_start` | `admin_plugin/actions/startyourvoting.mp3` | Played when a vote starts |
| `umi_sound_win` | `admin_plugin/actions/endofvote.mp3` | Played when a map wins |
| `umi_tiebreak_sound` | *(empty)* | Played when a runoff starts. Empty reuses `umi_sound_start` |

Paths are relative to the `sound` folder. Custom files are added to the
downloads table automatically, but players only download them when they join or
the map changes. If you use FastDL, upload them there too.

### Sound sets

The countdown and its voice are off by default. To turn them on:

```
umi_vote_warning "10"
umi_sound_set "tf2"
```

| Set | Voice | Counts | Download |
|---|---|---|---|
| `tf2` | Team Fortress 2 Administrator | 60, 30, 10, 5 to 1 | Included in `sound/umi/tf2/` |
| `metrocop` | Half-Life 2 Metrocop | 10 to 1 | Already in CS:S |
| `overwatch` | Half-Life 2 Overwatch | 9 to 1 | Already in CS:S |

The recordings belong to Valve.

To add your own, copy a set in `addons/sourcemod/configs/umi_sounds.cfg` and
change the files. Any second from 1 to 60 can have a sound, and the ones left
out stay silent:

```
"myvoice"
{
    "warning"  "myserver/get_ready.mp3"
    "start"    "myserver/vote_now.mp3"
    "win"      "myserver/map_chosen.mp3"
    "countdown"
    {
        "3"  "myserver/three.mp3"
        "2"  "myserver/two.mp3"
        "1"  "myserver/one.mp3"
    }
}
```

`warning` plays once when the countdown starts. `start`, `win` and `tiebreak`
replace the ConVars above for that set. All of them are optional.

### Debug

| ConVar | Default | Range | Description |
|---|---|---|---|
| `umi_debug` | `0` | 0-1 | Verbose logging to the server console and logs |

## Mapcycle

`addons/sourcemod/configs/umi_mapcycle.txt` is a KeyValues file. Every
first-level section is a category, every subkey inside it is a map:

```
"umi_mapcycle"
{
    "Competitive"
    {
        "de_mirage"  {}
        "de_inferno" {}
        "de_nuke"    {}
    }

    "Aim"
    {
        "aim_map"     {}
        "aim_redline" {}
    }
}
```

### Player limits

A category can set `min_players` and `max_players` (human players in game).
Outside that range it is left out of the phase 1 vote and the random fallback,
and shows greyed out in `!nominate` with its limit. `0` or a missing key means
no limit. If no category fits the current player count, all of them are offered.

```
"Big maps"
{
    "min_players" "10"

    "de_nuke"     {}
    "cs_militia"  {}
}

"1v1"
{
    "max_players" "4"

    "aim_map"     {}
}
```

### Config per category or map

Set `exec` to run a cfg file when a map loads. The path is relative to the
`cfg` folder. A category's file runs first and a map's own file after it:

```
"Deathrun"
{
    "exec" "umi/deathrun.cfg"

    "deathrun_arctic" {}
    "deathrun_temple"
    {
        "exec" "umi/deathrun_temple.cfg"
    }
}
```

They run after `server.cfg` and the plugin configs. Settings are not undone
when the map changes, so keep the normal value of everything they change in
`server.cfg`.

If a map is in several categories, the one that won the vote is used, and
otherwise the first one that lists it.

### Workshop entries

A section keyed by a numeric Workshop ID becomes a Workshop entry:

```
"Workshop"
{
    "3234567890"
    {
        "display"  "Mirage Night (Workshop)"
        "map"      "de_mirage_night"
    }
}
```

- `display` is the name shown in votes and chat
- `map` is the real internal map name. Optional, but **recommended**: it is what
  makes recent-map history and the non-Workshop fallback work
- UMI picks the Workshop change command the server actually exposes
  (`host_workshop_map`, `workshop_changelevel`, `ds_workshop_changelevel`), and
  falls back to a plain map change when none is available

Avoid listing the same map in two categories unless you mean it — a map belongs
to one category for nomination purposes.

## Game compatibility

UMI targets any Source engine game SourceMod supports. The vote flow,
nominations, RTV, admin controls and mapcycle handling are game-agnostic.

Two things vary by game:

- **Round-end changes** wait for the round to finish, even when the time limit
  runs out first. They depend on the events the game exposes. UMI hooks
  `teamplay_round_win` on TF2, `round_end` elsewhere, plus `cs_win_panel_match`
  on CS:GO
- **Workshop map changes** depend on the server exposing a Workshop command

## Building

`multicolors` ships with the repository, so no external includes are needed:

```sh
spcomp -i <sourcemod>/addons/sourcemod/scripting/include \
       -i addons/sourcemod/scripting/include \
       -o addons/sourcemod/plugins/umbrella_umi.smx \
       addons/sourcemod/scripting/umbrella_umi.sp
```

## Repository layout

```
addons/sourcemod/
├── configs/umi_mapcycle.txt
├── plugins/umbrella_umi.smx
├── scripting/
│   ├── umbrella_umi.sp
│   └── include/multicolors.inc + multicolors/
└── translations/umi_multimod.phrases.txt
sound/admin_plugin/actions/
├── startyourvoting.mp3
└── endofvote.mp3
```

## License

GPLv3 — see [LICENSE](LICENSE).
