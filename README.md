# AI Usage Widget

A floating Windows widget for Claude and Codex subscription usage. Each provider has a row showing the percentage used during its five-hour and weekly windows. Reported reset times appear below the bars. The animated mascot shares the window with both providers. A single tray icon shows their usage.

## Launch

On Windows 10 or 11, double-click **start-widget.vbs**. It starts Windows PowerShell 5.1 without a console window. To open the widget from a terminal, use `powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\widget.ps1`.

Drag the title to move the widget. Click the gear for themes, skins, size, opacity, always-on-top and refresh interval. Click the minus to hide it. Double-click the tray icon to bring it back. The tray menu can refresh enabled providers or exit the widget.

In **Settings → Window**, enable **Start with Windows** to launch the widget when you sign in. This adds a shortcut to your Windows Startup folder. Turning the setting off removes the shortcut. You can also turn off **Mascot** to collapse the mascot row. The size and opacity controls apply to the usage widget.

In **Settings → Data → Providers**, switch Claude or Codex off to hide its row and stop its checks. Each switch is saved independently and leaves the CLI signed in. With both off, the widget displays “Enable a provider in Settings.”

Use **Sign out of Claude CLI** or **Sign out of Codex CLI** to end that CLI’s Windows login. The widget asks for confirmation and clears its displayed usage. **Sign in** opens the provider’s login flow. Once it finishes, an enabled provider refreshes automatically.

## How to read it

- **5 hours used / Week used** shows the share already consumed. A dash means the provider did not report that window. An explicit zero appears as **0%**.
- The reset line shows the local clock and a countdown when a timestamp can be interpreted. Claude reset strings with an unrecognized time zone retain their original clock and zone.
- Both providers refresh independently, once per minute by default. **Updated** identifies a successful CLI read. **Snapshot** identifies a timestamped Claude Desktop reading. **Signed out** means the CLI has no active login. **Stale** identifies a failed refresh with a previous value, or a sample older than five minutes or twice the configured interval, whichever is longer. Hover over the row status for the source and sample time.
- The tray badge shows the highest percentage across fresh windows. Its tooltip lists both providers in five-hour / weekly order. An asterisk marks stale data.

## Data sources

Codex uses the local signed-in CLI and its App Server `account/rateLimits/read` method. The widget matches window durations, so accounts with a weekly limit alone show it in the weekly column.

Claude checks its CLI login with `claude auth status` and reads usage with `claude -p /usage --output-format text --no-session-persistence`. Codex checks the account on the same App Server connection used for its usage request. If the signed-in Claude CLI cannot return usage, the widget can show a Claude Desktop snapshot from the same organization. It excludes snapshots recorded before the last account change in the widget. Signed-out rows always clear their percentages and reset times.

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
