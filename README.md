# The Jade Imperium

*The Jade Imperium* is a real-time strategy game made with Godot 4. Build an economy, advance through five Ages, and lead a Chinese, European, or Steppe settlement against a rival. Play skirmishes or one of three five-chapter campaigns.

## Play

The complete game is available as a Web build and as desktop downloads on [itch.io](https://seehiong.itch.io/the-jade-imperium) (Windows, Linux, and macOS). The Web build includes all five Ages, all three campaigns, and skirmish play. Terrain uses the browser-compatible flat ground renderer; online multiplayer is not available in the browser.

To run the project from source, install Godot 4.7 and launch from the project root:

```bash
godot --path .
```

To open it in the editor:

```bash
godot --path . --editor
```

## Game modes

- **Campaign:** three distinct campaigns, each with five chapters.
- **Skirmish:** play against the AI on maps ranging from small settlements to large battlefields.
- **Multiplayer:** the public source supports LAN discovery and direct-IP matches. The browser build is single-player.

## Controls and systems

The in-game help (`F2`) lists controls. Right-click to move, gather, build, or attack; `Ctrl` + right-click issues an attack-move order. Use the minimap to navigate, and select buildings or units to access their commands.

Balance and content data are stored in `data/`:

| File | Contents |
|---|---|
| `buildings.json` | Buildings, costs, commands, upgrades, and Market prices |
| `units.json` | Unit types, stats, and culture-specific content |
| `research.json` | Research and prerequisites |
| `enemy_ai.json` | AI personalities, doctrines, and difficulty settings |
| `objectives.json` | Skirmish objectives and rewards |
| `campaigns.json` | Campaign chapters and mission setup |

## Development

Run commands from the project root. To import assets and check scripts after editing:

```bash
godot --headless --path . --editor --quit
godot --headless --path . --check-only --script res://scripts/rts/ai/rts_enemy_commander.gd
```

See [the architecture guide](docs/architecture.md) for an overview of maps, terrain, AI, campaign mode, multiplayer, and the HUD. The research progression is shown in [the research tree](docs/research_tree.svg).

## Multiplayer in public source

The public source includes LAN discovery and direct-IP networking. Official releases may offer room-code play through a separate addon made for *The Jade Imperium*. The addon is not included in this repository.
