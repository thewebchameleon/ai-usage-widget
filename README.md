# AI Usage Widget

A floating Windows widget for Claude and Codex subscription usage. Each provider has a row showing the percentage used during its five-hour and weekly windows. Reported reset times appear below the bars. The animated Clawd mascot, skins and theme picker share one window and one tray icon.

## Launch

On Windows 10 or 11, double-click **start-widget.vbs**. It starts Windows PowerShell 5.1 without a console window. To open the widget from a terminal, use `powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\widget.ps1`.

Drag the title to move the widget. Click the gear for themes, skins, size, opacity, always-on-top and refresh interval. Click the minus to hide it. Double-click the tray icon to bring it back. The tray menu can refresh both providers or exit the widget.

## How to read it

- **5 hours used / Week used** shows the share already consumed. A dash means the provider did not report that window. An explicit zero appears as **0%**.
- The reset line shows the local clock and a countdown when a timestamp can be interpreted. Claude reset strings with an unrecognized time zone retain their original clock and zone.
- Both providers refresh independently, once per minute by default. **Updated** identifies a successful CLI read. **Snapshot** identifies a Claude Desktop sample. **Stale** identifies a failed refresh with a previous value, or a sample older than five minutes or twice the configured interval, whichever is longer. Hover over the row status for the source and sample time.
- The tray badge shows the highest percentage across fresh windows. Its tooltip lists both providers in five-hour / weekly order. An asterisk marks stale data. Clawd’s hearts follow the same highest usage.

## Data sources

Codex uses the local signed-in CLI and its App Server `account/rateLimits/read` method. The widget matches window durations, so accounts with a weekly limit alone show it in the weekly column.

Claude uses `claude -p /usage --output-format text --no-session-persistence`. When the CLI returns only session costs, cannot sign in, or is unavailable, the widget reads the newest sample in `%APPDATA%\Claude\plan-usage-history.json` if present. That file contains percentages and a sample time. Claude Desktop controls its update schedule and omits reset times. Opening the Claude Desktop tray usage view can refresh its sample. To check CLI access to reset times, open a signed-in Claude Code terminal and run `/usage`.

Widget preferences and error logs live in `%LOCALAPPDATA%\AI Usage Widget`. The widget reads quotas without starting a Codex model turn or changing CLI settings.

## Checks

Run from this project in Windows PowerShell.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\test-providers.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\widget.ps1 -Check
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\widget.ps1 -SmokeTest
```

The live check reports each provider, actual sample time, percentage and available reset. The UI smoke test uses sample data, exercises themes and independent stale states, and closes itself. Add `-Theme space -Screenshot "$env:TEMP\ai-usage-preview.png"` to render a preview.

## Credits

This widget builds on two MIT-licensed projects by Venger Sergey (GitHub user **Enhed**).

- **Clawd Usage WinWidget** is the original Claude Code widget. It introduced the animated Clawd mascot, pixel skins, themes and tray interface. Its Claude usage reader informed how this project reads the five-hour and weekly limits from the CLI. [Enhed/clawd-usage-winwidget](https://github.com/Enhed/clawd-usage-winwidget) · [Source revision](https://github.com/Enhed/clawd-usage-winwidget/tree/eb85298a021bc1c6ce90fc3b66269b649d5b3695)
- **Codex Usage Widget** ported that widget to Codex. Its PowerShell/WPF implementation supplied the visual components, settings and Codex App Server client adapted here. [Enhed/codex-usage-widget](https://github.com/Enhed/codex-usage-widget) · [Source revision](https://github.com/Enhed/codex-usage-widget/tree/13697bba3572b0f35928513181976285739a65ef)

This project combines the two providers into one window with independent refreshes and a shared tray icon. The original copyright notice and MIT license are included in [LICENSE](LICENSE).
