# The Jade Imperium — Architecture

How the game is put together: rules, data, maps, systems and code. Balance numbers live in `data/*.json`, which
the game reads at start; this document explains the rules and points at the data rather than copying it.

## 1. The Game

A real-time strategy game in the spirit of *Age of Empires*: build an economy, advance through five Ages and defeat
a rival. Three settlements (cultures) play by the same rules with their own buildings, troops, palette and voices:
**Chinese**, **European** and **Steppe** (`settlements` blocks in `data/buildings.json` and `data/units.json`).

- **Ages:** Discovery (I), Colonial (II), Fortress (III), Industrial (IV), Imperial (V). Upgrading the Town Center to
  level n advances to Age n.
- **Units** (`data/units.json`): Villager, Scout and Monk (one look each), and four military classes with five
  tiers, one per Age: Infantry, Cavalry, Ranged and Siege (`<troop>_T1..T5.glb`). Names are plain class names.
- **Modes:** Skirmish against the AI, three 5-chapter campaigns, and 1v1 multiplayer (LAN and direct IP in the public
  source; official releases can include room-code play through the private addon).

---

## 2. Economy

Five resources: four gathered (Food, Wood, Stone, Gold) and one special, **Jade**.

| Resource | Source |
| :--- | :--- |
| Food | Farms (`FM`, renewable fields worked by villagers), fish (`FI`) |
| Wood | Trees (`TR`) |
| Stone | Stone deposits (`ST`) |
| Gold | Gold mines (`AU`) |
| Jade | Collected, never gathered: jade chests found on the map, objective rewards, Market trades, research such as Jade Caravans. It has no income rate; the HUD shows the amount only |

Map yields per deposit are `RESOURCE_SPECS` in `scripts/rts/rts_game.gd`. **Population** is a cap (used / capacity)
raised by the Town Center and Houses.

**Gathering trips.** Villagers carry up to `carry_capacity` (`data/buildings.json`), gathering at `gather_rate` per
second times research and camp-level multipliers. They walk the load along a path to the nearest finished
drop-off for it (Town Center: everything; Mill: Food; Lumber Camp: Wood; Mining Camp: Stone and Gold), then walk
back. When a node runs out they bank a partial load and move to the nearest node of the same resource. A tree falls
on its first chop and leaves a stump when empty. Farms cycle RIPE → FALLOW → SEEDING → GROWING (`rts_farm.gd`);
auto-replant pays the replant cost when it can.

**Market** (`rts_market.gd`): buy and sell Food, Wood, Stone and Gold for Jade in lots of 100; prices move with each
trade and drift back. See the README.

**Research** (`data/research.json`): researched at its building, gated by Age, building level and prerequisites.
The Imperial Tech Tree (T) shows it in the AoE layout of `docs/research_tree.svg`.

---

## 3. Buildings and Levels

Every building, its footprint, cost, armour, commands and what it provides is in `data/buildings.json`:
Town Center, House, Farm, Mill, Lumber Camp, Mining Camp, Barracks, Stable, Archery Range, Siege Workshop, Watch
Tower, Wall, Gate, Market, Academy and Temple. Each culture has its own model per Age (`assets/models/buildings/<culture>/`).

- **Levels:** five, one per Age (`levels` in `data/buildings.json`, with the cost rule). Other buildings cannot
  exceed the current Age. Military buildings train their class up to tier T(level); the Siege Workshop's engine
  follows its level.
- **Chimney smoke:** baked into the GLB's `spin` clip. Barracks, Stable, Archery Range, Siege Workshop, Town
  Center and Temple smoke only while training a unit (`RTSBuilding.WORK_SMOKE`); the Town Center also while
  villagers shelter in it at the bell. Houses smoke while lived in: one per 5 villagers out working (`HOUSEHOLD`),
  nearest the Town Center first, none when no villagers are out. Other buildings smoke always.
- **Pennants:** `LevelBanners` raises the settlement's sigil flags on buildings, and a small pennant beside a
  deposit being mined.
- **Placement:** R / Shift+R turn the building 90° while placing. A site needs the footprint inside the map, on
  walkable terrain, clear of buildings and clear in the path grid (trees, mines and stone block it).
- **Moving buildings:** every building but walls and gates has Move (Q). An unworked foundation is refunded and
  re-placed; a standing building is taken down and rebuilds itself at the new spot in `MOVE_TIME` (10 s), keeping
  its level and share of HP (`RTSGame.move_site`).
- **Defences** (`rts_defenses.gd`): Watch Towers shoot the nearest enemy and take a garrison (each garrisoned unit
  adds an arrow and sight). Walls join their neighbours and gates (`WallPieces`). A Gate is a passage only for its
  own side; enemies cut off by walls attack the best section to breach and go through.
- **Destroyed buildings** collapse with no refund and give up their population room.

---

## 4. Combat

- **Counters:** infantry +50% vs cavalry, cavalry +50% vs ranged, ranged +50% vs infantry (`bonus` in each unit's
  `combat` block). Siege damage is multiplied against buildings.
- **Stats:** each unit's `combat` block sets attack, attack time, range, melee and pierce armour, bonus,
  vs_building, sight and fleeing; buildings have `building_armor`. Damage is
  `max(1, round(attack × bonus − armour))`, times vs_building against buildings.
- **Monks** heal themselves and nearby wounded allies. **Villagers** flee when hit, then return to work.
- **Stances** (`RTSUnit._combat_tick`, V cycles): Aggressive (chase anything in sight), Defensive (return to the
  guard spot), Hold (only hit what is in reach). Idle soldiers auto-engage; attack-move also takes on buildings.
- **Orders:** right-click to move, gather, build or attack; Ctrl+right-click is attack-move; X stops. Each order
  leaves a ground marker (`order_marker.gd`) and a flag; with a building selected, right-click sets its rally point.
- **Teams:** the local player's units are drawn as authored; enemies get a red outline and light red tint
  (`TeamColors`), red rings, bars and minimap marks.
- **Visibility behind buildings:** a unit hidden by a building, wall or crop shows a yellow silhouette for the
  hidden part only (`shaders/unit_xray*.gdshader`, a two-pass stencil overlay set in `RTSUnit`).
- **Scripted raids** (`rts_raids.gd`, `data/raids.json`): on maps with raids, a Raider Camp appears before the first
  wave; waves grow per wave and per Age and attack-move on the Town Center. Destroying the camp ends them.
  Campaign chapters can instead schedule off-map waves.
- **AI opponent** (`scripts/rts/ai/`, `data/enemy_ai.json`): plays by the player's rules (fog, costs, no free
  units). See the README's AI section.

---

## 5. Maps, Terrain, Fog and Pathfinding

### `.rtsmap` format

Maps are stored in `maps/*.rtsmap` as fixed-size grids with independent 2-character token layers:

- **`tile_size`:** `2.0` meters (matches a troop's ~0.8m width and a cavalry horse's ~2.4m length).
- **Layers:** `terrain`, `elevation`, `resources`, `buildings`, `decorations`, `units`.
- **Building Placement Rule:** Anchor-only token at top-left cell `(x, y)`; the parser marks `[x .. x+w-1, y .. y+h-1]` as occupied based on the building's `BuildingData` footprint.
- **Coordinate Conversion:**
  ```gdscript
  func grid_to_world(cell: Vector2i, height: int) -> Vector3:
      return Vector3(cell.x * tile_size, height * elevation_step, cell.y * tile_size)
  ```
- **Validation:** `RTSMapParser` (`scripts/rts/rts_map_parser.gd`) validates identical layer dimensions, recognized tokens, building footprints/overlaps, walkable terrain under buildings/units, and presence of `TC`, reporting exact `(layer, row, col)` errors.
- **Facing (optional `[facing]` layer):** a building's front (door side) at its anchor cell, as a numpad digit seen from above with north up, as in jadefrost: `8` north, `9` north-east, `6` east, `3` south-east, `2` south, `1` south-west, `4` west, `7` north-west. Cells marked `..` and maps without the layer face south (`2`), the way the default camera looks. Player-placed buildings start facing south too, and R turns them.
- **Header keys (optional):** `start_age`, `upgrade_mode`, `upgrade_troop`, `player_age_cap`, `enemy_ai`, `raids: off`, `start_resources: <n>` (every resource starts at n), `start_pop_cap: <n>`, `start_unit_tier: <n>`, and `skirmish: hidden` (kept out of the Skirmish and Multiplayer lists). Unknown keys are ignored.
- **Elevation (jadefrost convention):** `00` is ground, `01`..`09` raise a tile by n × `elevation_step`, `-1`..`-9` sink it below the waterline. A water tile (`WA`) left at `00` is sunk 2 steps so rivers always have a bed.

### Map authoring

Maps are authored as grids with one cell per 2 m tile. The checked-in `.rtsmap` files are the playable maps. At load, `RTSMapParser` validates their structure and `RTSMapValidator` ([scripts/rts/rts_map_validator.gd](../scripts/rts/rts_map_validator.gd)) checks playability using thresholds in `data/map_rules.json`.

**Validating maps.** `RTSMapValidator` ([scripts/rts/rts_map_validator.gd](../scripts/rts/rts_map_validator.gd)) checks that a map is playable. Thresholds live in `data/map_rules.json`; the game runs the parser at load and the Skirmish map list reports the resource reach for each map.
- **Rules:**
  - MAP-001: the map parses.
  - MAP-010: a Town Center exists. MAP-011: there is only one.
  - MAP-012: enough starting villagers.
  - MAP-020: wood, gold and stone each exist.
  - MAP-021: a minimum of each within 12 tiles of the TC.
  - MAP-022: every resource can be reached on foot (forests count as open, because they are cut as you go).
  - MAP-030: starting units can reach the TC.
  - MAP-031: enough free 2×2 building sites near home.
  - MAP-040: the economy gauge (below).
- **Economy gauge:** for each Age, the TC upgrades plus a typical build plan (`age_plan`), compared with the starting stock plus the reachable resources. It reports the first Age the map runs short, and that Age IV and V also need Jade from events.
- **Where it runs:** the Skirmish map list shows "Resources reach Age n" in each map's tooltip.
- **Camera:** a skirmish opens centred on the player's Town Center, and the camera is clamped to the map's extent.

Skirmish lists every `maps/*.rtsmap` without `skirmish: hidden` (name and size from the header). The choice is passed to the game in `RTSGame.map_path`.

### Terrain build (Terrain3D)

`RTSTerrain` ([scripts/rts/rts_terrain.gd](../scripts/rts/rts_terrain.gd)) turns the map into a [Terrain3D](https://github.com/TokisanGames/Terrain3D) ground at load (add-on in `addons/terrain_3d`, v1.1.0, desktop binaries only). Nothing is saved: the `.rtsmap` stays the only source.
- **Heights:** one vertex per 0.5 m. Each tile is flat across its middle (buildings and units stand level) and blends to its neighbours over the tile edge, so elevation steps become slopes.
- **Textures:** each terrain token maps to a texture id (`GR` grass, `FO` forest floor, `RD` dirt, `SA` sand, `SN` snow, `RO`/`CL` rock, `WA` riverbed mud). Neighbouring types fade into each other near tile edges. The terrain textures live in `assets/textures/terrain/` (albedo + height in alpha, normal + roughness in alpha; imported with mipmaps).
- **Border:** 24 m of procedural hills past the playable edge (grass, forest floor, rocky tops) with birch and oak scenery trees, so the map never ends in a hard line. Pines are reserved for gatherable trees.
- **Variety:**
  - Open grass, forest and sand roll gently (up to 0.32 m), kept level around buildings, resources and water.
  - Drier meadow grass blends into the green in noise patches, and Terrain3D's macro variation breaks up large fields.
  - Seeded ground cover is scattered by terrain: tufts and flowers on grass, ferns in forests, reeds on banks, rocks on rock tiles. It is decorative only, with no collision.
  - Roads are exempt from the edge warp so fords stay dry.
- **Water:** one animated sheet at −0.25 m (`scripts/fx/water.gdshader`), visible wherever the ground dips below it.
- **Collision:** Terrain3D collision on layer 1 (the ground layer the move and placement rays hit); units follow `RTSGame.ground_height()` while walking.
- **Fallback:** without the add-on the game draws the old flat coloured tile boxes.
- **Batched scenery:** pines, border trees and ground cover are drawn as MultiMesh batches (`RTSModelBatch`), one per model per 16 m chunk so off-screen chunks are culled. Each pine keeps its own gameplay node (collision, wood, work spots). When a pine is first chopped, its batch copy is hidden and a real instance takes over to fall. On the 96×72 Imperial Frontier (about 8,800 pines), this cut the load from 39 s to 3.4 s.
- **Ground snapping:** units, trees and player-placed buildings stand on the actual ground height, not the flat tile height, because open ground rolls. A placed building sits on the lowest point of its footprint so it never floats.

### Imperial Tech Tree (T)

`HUDTechTree` (`scripts/ui/components/hud_tech_tree.gd`) draws `data/research.json` in the AoE layout of `docs/research_tree.svg`: Age bands, building tiles at the top, research tiles and prerequisite lines, in category tabs. Tiles are green when available, dim when locked and gold when researched; hover for details. Research is started from the building panels.

### Objectives, victory and defeat

Objectives are data, in `data/objectives.json`, checked by `RTSObjectives` (`scripts/rts/rts_objectives.gd`) twice a second.
- **Types:** `gathered`, `buildings`, `units`, `living_units`, `age`, `raid_camp_destroyed`, `jade_collected`, `rival_jade_limit`, `survive_time`, `destroy_tagged`, `protect_building_lost`, `opponent_tc_destroyed`, `enemy_defeated` (see `_value()` in `rts_objectives.gd`). Campaign chapters set their own objectives in `data/campaigns.json`.
- **Rewards:** meeting an objective pays Jade (20 required, 35 optional, unless the entry sets `"jade"`).
- **Required:** the objectives marked `required` must all be met for **Victory**. The Victory dialog offers *Keep playing* or *Main menu* (campaigns: the next chapter). Each objective also raises a toast when it's completed.
- **Defeat:** losing your last Town Center opens the Defeat dialog, pauses the game, and offers *Restart* or *Main menu*.
- **Adding one:** add an entry to the data file. A new kind of goal needs a new case in `_value()`.

### Fog of war

`RTSFog` ([scripts/rts/rts_fog.gd](../scripts/rts/rts_fog.gd)) keeps a 1 m grid of *explored* (ever seen) and *visible* (seen now) cells, updated 5 times a second.
- **Sight:** each unit and finished building reveals a circle of its sight radius. Defaults: villager 8 m, infantry 9 m, cavalry 11 m, buildings 12 m plus their size, sites under construction 5 m. Data can override them with a `"sight"` key in `data/units.json` or `data/buildings.json`.
- **Drawing:** `scripts/fx/fog_of_war.gdshader` is a full-screen pass that rebuilds each pixel's world position from depth. Unexplored is black, explored but not in sight is dimmed to 50%, and in sight is clear. Edges are soft. The border scenery outside the map is dimmed.
- **Minimap:** gets the same overlay per tile, and resources you haven't discovered are hidden.
- **Reveal Map:** a pause-menu toggle, for testing.
- **Sound:** world sounds in fog are silent.

- **Unit avoidance:** every living unit, every frame (walking, idle or fighting), is pushed out of any unit closer than 0.75 m. Idle units give way to walkers, and two walkers heading towards each other sidestep, so crowds and crossing traffic flow round one another rather than through. Stacked units split apart by a fixed direction per pair. A stacked crowd of ten spreads to 0.75 m apart, and two crossing units pass within 0.3 m of each other.

### Pathfinding

`RTSPathGrid` ([scripts/rts/rts_path_grid.gd](../scripts/rts/rts_path_grid.gd)) is an AStarGrid2D over the map at 0.5 m cells (8-way, no corner cutting).
- **Blocked:** water, rock and cliff tiles; building footprints (Farms excepted: fields are walked on); tree trunks (0.3 m) and mine outcrops (1 m). Blockers are reference-counted and freed when their node leaves the tree (a building demolished, a tree cut down).
- **Siege engines** path on a clearance grid (blockers grown by `WIDE_R`, 0.75 m) so they never clip walls and fit a gate.
- **Paths:** A* then line-of-sight smoothing, so units walk straight and turn only at corners. A goal inside a blocked cell moves to the nearest free cell; with no route the unit stays put.
- **Crowding:** unit avoidance (above) never pushes a unit into a blocked cell. Gatherers each keep a work spot (a farm quarter, one of 12 places round a tree or mine), skipping spots a neighbouring trunk blocks.

---

## 6. Code Map

| Path | What it holds |
| :--- | :--- |
| `scenes/menu/MainMenu.tscn`, `scripts/ui/main_menu.gd` | Start scene: Campaign, Skirmish, Multiplayer (LAN and direct IP), Settings; a live AI match plays behind it (`maps/short_skirmish.rtsmap`). Official releases can add room-code play through the private addon. |
| `scenes/game/RTSGame.tscn`, `scripts/rts/rts_game.gd` | The match: map load, units, buildings, orders, economy, win/loss, network events |
| `scripts/rts/rts_unit.gd`, `rts_commander.gd` | Units (movement, combat, animation, silhouette) and selection / formation moves |
| `scripts/rts/rts_building.gd`, `rts_farm.gd`, `rts_defenses.gd`, `wall_pieces.gd`, `placement_controller.gd` | Buildings, farms, towers, walls and placement |
| `scripts/rts/game_data.gd`, `building_data.gd`, `resource_manager.gd`, `rts_market.gd` | Data loading, costs and levels, per-team resources and Age, the Market |
| `scripts/rts/rts_map_parser.gd`, `rts_map_validator.gd`, `rts_terrain.gd`, `rts_path_grid.gd`, `rts_fog.gd`, `rts_model_batch.gd` | Maps, terrain, pathfinding, fog and batched scenery |
| `scripts/rts/rts_objectives.gd`, `rts_raids.gd`, `rts_jade_chest.gd`, `rts_campaign_director.gd`, `rts_campaign_save.gd` | Objectives, raids, jade chests and campaign mode |
| `scripts/rts/rts_network.gd` | Public multiplayer: host-authoritative ENet, LAN discovery, direct IP |
| `scripts/rts/ai/` | AI commander, villagers, base planner, quartermaster, squads |
| `scripts/rts/rts_game_hud.gd`, `scripts/ui/components/` | In-game HUD and its themed components |
| `scripts/audio/` | `SfxPlayer` autoload: positional SFX (silent in fog), unit voices, music, volume buses |
| `scripts/fx/`, `shaders/` | Order markers, flags, smoke, fog, water, selection rings, unit silhouettes |
| `scenes/test/`, `scripts/test/` | Preview scenes (buildings, troops, walls, HUD) |
| `data/` | All balance and content data (see the README's Game data table) |

### Sound

`Sfx.at(name, pos)` plays a world sound that fades with distance and is skipped in fog. `Sfx.ui` is flat (menus,
notifications). Unit voices answer the player's own orders. A finished unit chimes at its building when that
building is on screen, and as a quiet flat chime otherwise. Warnings (under attack, jade found) stay global and
ping the minimap. Clips are stored in `assets/audio/`.

### Camera and hotkeys

- **Camera** (`rts_camera.gd`): arrow keys and screen edges pan; middle-drag drags the map; the wheel zooms toward
  the cursor; right-drag (or Alt + middle-drag) orbits and tilts within limits; Alt + wheel and Page Up / Down
  rotate; Backspace resets. Options (edge scrolling, pan speed, invert drag, rotate step) are saved to
  `user://camera.cfg`.
- **Selection:** Space centres on the selection; Ctrl+1..9 / 1..9 save and recall control groups (twice centres);
  `.` next idle villager; H the Town Center. F2 lists every hotkey.

## 7. HUD

### HUD art pipeline
- SVG art and icons are stored in `assets/ui/hud/`.
- Godot rasterises SVG at import with ThorVG, which ignores `<filter>` (no blur/drop-shadow): depth comes from gradients and translucent shapes.
- All HUD glyphs are SVG (resources, commands, actions, unit portrait busts `icon_unit_*`); `HUDArt.glyph_svg(kind)` maps a unit or command kind to its SVG. Icons (`icon_*.svg`, 48×48 design grid) import at `svg/scale=2.0` with mipmaps and are drawn smaller for crisp edges. Frame pieces (`bar_*`, `cell_special`) import at 1× because 9-slice margins are in texture pixels.
- Age emblems (`age_emblem_1..5.svg`) follow the five Ages; their material tracks the architectural stages: timber (I Discovery), crimson lacquer (II Colonial), riveted iron (III Fortress), bronze with jade inlay (IV Industrial), jade and imperial gold with a sunburst (V Imperial). Age n is Town Center Lv n (one level per Age). `ResourceManager.set_age()` emits `age_changed`, which the plate animates.
- `minimap_frame.svg` is a square frame with a transparent diamond window (even-odd cut-out); its window half-diagonal `MINIMAP_HOLE_R` must equal `HUDMinimap.HOLE_R`. Reusable pieces: `panel_lacquer.svg` (`HUDArt.panel()`) and `tile_normal/hover/pressed.svg` (`HUDArt.tile_button()`).
- The HUD is designed at **1600×900** (`canvas_items` stretch, `expand` aspect), close to the concepts' 1672×941.

### RTSGame HUD layout
| Region | Contents |
| :--- | :--- |
| Top-left | General portrait and name; Objectives scroll (toggle `O`); event feed (under attack, jade found; Home jumps to it) |
| Top | `HUDResourceBar`: Food, Wood, Stone, Gold (gathered, +N/min) \| Jade (special collectible, jade plate, amount only) \| Population (used / cap, red at cap) |
| Top-right | `HUDAgePlate`: Age emblem (I–V), Age name, progress pips, game clock; tooltip gives TC levels, hall and troop tier cap. Then `HUDActionPlate`: Pause (`P`), ×2, ×3, Menu (`F10`). The resource bar, Age plate and action plate share one 46 px plate height (`HUDArt.PLATE_HEIGHT`) |
| Bottom-left | `HUDMinimap`: diamond minimap, map rotated 45° with the north-west corner at the top (terrain, resources, buildings, units, camera view clipped to the map; click/drag in the diamond to pan) + `HUDCommandColumn`: Town Center (`H`), Objectives (`O`), Idle Villager (`.`) |
| Bottom | Context panel (`HUDArt.panel`) — build mode: category tabs (`HUDArt.tab_button`) head the panel above a gold rule (`HUDArt.rule`) and `HUDBuildCard`s with diorama thumbnails (front-left view on a grass tile) and painted cost icons; a selected building shows its name, subtitle and HP on one row with Train cards; an army shows unit-group cards |
| Bottom-right | Parchment detail card for the hovered card or current selection (cost, build time, HP, …) |


## 8. Campaign Mode

Campaign Mode adds three independent 5-chapter campaigns (**Chinese — The Jade Imperium**, **European — The Eastern Expedition** and **Steppe — The Endless Horde**) sharing 5 mission archetypes (`frontier_consolidation`, `timed_defense`, `jade_race`, `siege_assault`, `imperial_clash`), all unlocked from the start with Easy / Normal / Hard difficulty selection.

- **Catalog (`data/campaigns.json`)**: Declarative definitions for every campaign and chapter — player & enemy settlements/sigils/colors, starting Age and Age caps (`player_age_cap`, `enemy_age_cap`), per-resource starting stockpiles, `difficulty_modifiers`, optional Fortress pre-placed buildings/units (Chapter 4), `jade_setup` (`fixed_chests` + `respawn_cells`), `wave_schedule` (Chapter 2 off-map assaults), `objectives`, `defeat_conditions`, and atmospheric `dispatches`.
- **Campaign Maps (`res://maps/campaign/*.rtsmap`)**: Fifteen purpose-built mission maps (40x30 up to 80x60; the Steppe five are the Chinese chapter 1–4 and European chapter 5 layouts turned to open grassland by `steppify()`), isolated from Skirmish `MainMenu.list_maps()`.
- **Validation:** Campaign map and objective data are checked with `RTSMapValidator`, including wide-footprint siege river-crossing reachability (`MAP-050` for `siege_assault`) and walkable fixed/respawn Jade chest tiles (`MAP-051` for `jade_race`).
- **Runtime Director & Persistence**:
  - `RTSGame.launch_config` isolates campaign state per launch (`RTSGame.reset_launch_config()` clears it when returning to Skirmish or Showcase).
  - `RTSCampaignDirector` (`scripts/rts/rts_campaign_director.gd`) emits `dispatch_requested` story alerts, wires Chapter 2 off-map `wave_schedule` into `RTSRaids`, and drives Chapter 3 periodic Jade cache respawns, rival scout steering, and difficulty-scaled expedition caravans.
  - `RTSCampaignSave` (`scripts/rts/rts_campaign_save.gd`) stores atomic schema-versioned (`schema_version = 1`) chapter completion and per-difficulty best times at `user://campaign_progress.json` (backing up corrupt files to `.bak` and keeping newer schemas read-only).

## 9. Multiplayer

1v1, host-authoritative: the host's game runs the match and sends events; the joiner sends orders
(`scripts/rts/rts_network.gd`, ENet). The public source supports LAN discovery and direct-IP connections. Official
releases may add room-code connection support through a private addon intended for *The Jade Imperium*; that addon
is not included in the public source release.
