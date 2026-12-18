# Token Dot

A native macOS widget for checking how much of a plan is left. The small white dot sits halfway down the right edge of the main display. Its shape and motion are based on [Benjamin Zehrfeldt’s widget concept](https://www.instagram.com/reel/DhADb9LOhX3/).

## Install

Download **TokenDot-macOS.zip** from [Releases](https://github.com/dmsh099/token-dot-open-source/releases/latest). Unzip it, move **Token Dot.app** into Applications, and open it. The widget appears at the right edge of the screen. Requires macOS 14 or newer.

This release is ad hoc signed and has no Apple notarization. macOS may ask you to approve it on first launch. See [Apple’s guidance on opening apps](https://support.apple.com/en-us/102445).

## Using the widget

- Hover over the dot to see Codex, Claude and Antigravity. Hover over a ring to see its remaining limits. Click to pin it, then click again to release it.
- Each ring shows the lowest remaining percentage reported for that provider. The time below a percentage counts down to its reset. A dash means a reading is unavailable.
- For an account with no reading, click the ring or open **Settings → Plan limits** and choose the provider.
- Right-click the dot to switch between subscription limits and token usage, open Settings, or quit. The widget has no Dock icon.
- In Settings, **Save changes** applies the selected view. Escape, the close button and clicking outside discard draft edits. Connecting or disconnecting a website is a separate action.

## Subscription data

| Ring | Where the reading comes from |
| --- | --- |
| Codex | The [Codex client](https://learn.chatgpt.com/docs/app-server) reports the Codex allowance on the signed-in plan. Other ChatGPT features may have different limits. |
| Claude | Choose **Connect Claude**, sign in and open [Usage](https://claude.ai/settings/usage). With the current session and weekly percentages visible, click **Connect** in the window toolbar. |
| Antigravity | The signed-in [Antigravity CLI](https://antigravity.google/docs/cli/commands/usage/) reports its Gemini model quota. The [Gemini app](https://support.google.com/gemini/answer/16275805) can have separate limits under Settings → Usage Limits. |

Token Dot checks the Codex and Antigravity clients every two minutes while showing plan limits. It uses their existing sign-ins and sends no model prompts. **Refresh** requests new readings. The app checks the connected Claude dashboard every five minutes. It only imports recognizable English usage percentages from each provider’s usage page. Website readings do not include reset times. A provider may restrict embedded login or change its page. In that case, select **Open usage ↗**, enter the remaining percentage and reset time under **Manual reading**, choose **Use reading until reset** and save. Manual values are static and expire at the chosen time.

Each web dashboard uses a dedicated WebKit data store on this Mac. **Disconnect** removes that store’s local website data. A web sign-in cannot be shared with your ordinary browser. The widget does not ask for API keys or passwords. Sign in only on the provider’s own site.

## Token usage and costs

**Tokens** displays daily input and output counts. For live data it reads local usage records from Codex and Claude Code and completed T3 Code turns. Native session counts take precedence over T3 counts for the same provider to avoid counting wrapped sessions twice. This can omit separate T3 activity. Web chats and other devices are outside the scope of these local totals.

In the token view, ring arcs show estimated spending against editable budgets. **Token costs** lets you inspect input, cache and output counts and change example prices per million tokens. Cache writes use the ordinary input rate. Estimates are separate from provider billing and subscription limits. Demo mode uses sample data. Manual mode keeps your own entries.

## Build and check

Requires macOS 14 or newer and Apple’s Swift command-line tools. The build creates a locally signed app for this Mac’s architecture. No package dependencies are required.

```sh
./build.sh
open "dist/Token Dot.app"
./test.sh
```

Tests generate sample renders in `.build` and use fixtures for account limits and token activity. Run `./test.sh --local` to also query the locally signed-in clients and check which token sources are available.

## License

The source is available under the [MIT License](LICENSE).
