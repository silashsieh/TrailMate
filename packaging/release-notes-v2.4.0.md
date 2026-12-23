## TrailMate 2.4.0

- **A lighter, smoother map.** In our tests on an M1 Mac, idle CPU with a route on the map fell from about 9% to under 1% of one core, and route playback from about 15% to 6%.
- **Follow moves more gently.** The dot can drift a little, then the map glides back to it. Follow now stays on when you resize the window or click the map; dragging or zooming the map turns it off.
- **The area beside the joystick works again.** You can drag, right-click and long-press everywhere on the map except on the joystick itself. (#87)
- **New `trailmate` command.** Control TrailMate from Terminal or a script. Install it in Settings > AI Control.
- **Works with AI apps over MCP.** `trailmate mcp` lets Claude Desktop, Claude Code and other MCP apps control TrailMate. Setup is in the [command-line guide](https://github.com/silashsieh/TrailMate/blob/main/docs/command-line.md). (#54)
- **Fixes.** A very short route no longer leaves the controls stuck on "playing", and an empty route no longer crashes the app.
- **Traditional Chinese.** Menu bar, Settings and device texts that were still in English are now translated.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
