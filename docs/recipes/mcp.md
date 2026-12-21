# Writing recipes with an AI assistant (MCP)

Open Orbital comes with a small helper program that AI assistants can start on your Mac. It speaks the Model
Context Protocol (MCP). Through it, an assistant can read Open Orbital's recipe formats, check a recipe with Open
Orbital's own validator and find built-in icons, while it writes a recipe with you.

The helper is inside the app:

```
/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp
```

If Open Orbital is somewhere else, use that path instead. Always give the **full path**: some assistants start the
helper in the folder `/`, so a short path is not found.

Open Orbital is an independent project. It is not affiliated with Anthropic, OpenAI, Google, xAI, Cursor,
Microsoft, 3Dconnexion or Apple.

## What works in this version

| Works without the app | Needs Open Orbital to run, with the switch on |
|---|---|
| `get_status`: what works right now | `list_devices`, `describe_device`: your connected devices |
| `get_recipe_format`: the guide, schema and example for app recipes (format version 1, and 2 for an app that speaks the motion stream), device recipes, layouts, icon sets and language files | `list_apps`: your app recipes (a built-in one that an added recipe replaces names it in `replacedBy`), the apps you set up, and an app's bundle id by name |
| `validate_recipe`: Open Orbital's own validator for recipes and layouts, with the sensitive points the app will warn you about (risky ones first) | `get_layout`: your screen for an app |
| `search_icons`: the built-in icons by word | `preview_screen`: a picture of a new screen, with sample data |
| The guides and schemas as resources, and three prompts | `propose_recipe`, `propose_layout`, `get_proposal_status`: something for you to approve |
| | `watch_device`, `stop_watching`: which bytes a key changes, on a device you pick and allow |
| | `read_app_menus`: an app's menu shortcuts, after you saw the exact list and sent it |
| | `get_diagnostics`: the diagnostic report of Help › Save Diagnostic Report… (redacted, with the end of the log), for help with a problem. It goes to the assistant, and so to its AI provider |

**The switch**: Open Orbital → Settings → General → "Let AI assistants help". It is off until you turn it on, and a
backup never turns it on. While it is off (or Open Orbital is closed) the tools in the middle column answer
`appUnreachable`; the helper cannot tell the two apart, because it does not look at your running apps.

**The assistant only proposes.** A proposal adds a dot to the menu-bar icon and a line to the menu. You click the line,
read the review sheet, and choose Add Recipe (or Replace) or Don't Add; you can type a reply. Nothing opens by itself
and nothing is saved before you approve. After a no, the same proposal is refused for ten minutes.

**What it can see**: names and ids of connected devices (never a serial number, and no names of keyboards or mice), your
recipes, the apps you set up and their screens. It sees the labels and block names you typed. Of a web link on a key it sees only the site (`https://example.com`); other links, files and addresses are hidden. **What it cannot see**: your chats, your
usage, your music, window titles, files, or anything you type. Previews show made-up data. Settings → General →
"Assistant activity" lists which tools were used, and by which assistant.

What the helper never does, in any version: install a recipe, change a setting, press a key, run an action, start
Open Orbital, read a keyboard or a mouse, click in another app, or use the network. It writes no file. It talks only to the Open Orbital it
came with, over a connection that only your user account can open.

Without the app, validation checks the whole recipe except the rules about recipes you already have installed (the same
id, module or device). A layout is checked for the SpaceMouse Enterprise unless the assistant names another device.
A layout of format version 2 (every screen of one app, `get_recipe_format` kind `layout` with `formatVersion` 2) is
checked screen by screen and its points for the whole file at once (keys on two screens that together paste and press Return
in a terminal are one risky point): the answer says `formatVersion`, lists the `screens` by their mode, and each sensitive
point says on which `screen` it sits (`null` for the app's own), or `screens` when it spans several; its `where` names the
screen too ("screen teach: key 2"). `propose_layout` takes it whole: one review sheet for all its
screens. `preview_screen` draws one of its screens, chosen with `screen` (0 is the first).

Each sensitive point has a severity: `risky` (for example keys that together paste and press Return in Terminal),
`ordinary` (a keystroke to another app, a link, a system action) or `note`. They come in the same order as on Open
Orbital's review sheet. A link's address and host, and an email address, are given as separate values marked as data.

## Watching a device (`watch_device`)

An assistant that helps you write a device recipe can ask to see which bytes change when you press a key. It only asks:

1. It calls `watch_device` with a one-sentence reason. Open Orbital's menu-bar icon gets a dot and its menu a line, **Your
   Assistant Asks to Learn a Device's Keys…**. No window opens by itself.
2. You click the line. A window shows the name the assistant gives itself and its reason, both in quotes, and the devices
   that can be watched. Keyboards, keypads, mice, pens and touch surfaces, security keys, Apple devices and the devices
   Open Orbital already reads are greyed, with the reason. Pick the device and click **Allow for 10 Minutes** (it works a
   second after the window came to the front; Return never presses it), or **Don't Allow**.
3. While it watches, the menu-bar icon is an eye, the window shows the time left, **Stop**, and the last 20 changes
   exactly as the assistant receives them. The device's keys do nothing else in Open Orbital meanwhile.
4. It ends when you click Stop or close the window, after 10 minutes (you can give 10 more in the last two), when the
   device is unplugged, the Mac sleeps or locks, Open Orbital quits, the switch goes off, the assistant calls
   `stop_watching`, or the assistant asks nothing for a minute. Ended is final: a new session needs your Allow again.

Only one session runs at a time, and never while "Add a Device…" listens to a device (or the other way round). After
Don't Allow, no request to watch is taken for ten minutes.

## Reading an app's menus (`read_app_menus`)

So that an app recipe uses shortcuts the app really has, an assistant can ask to read one running app's menu shortcuts.

1. It calls `read_app_menus` with the app's bundle id. A dot and a line appear: **Your Assistant Asks to Read Keynote's
   Menus…**.
2. You click the line. The window names the assistant and the app and says what would be sent. Open Orbital reads the
   app's menus (this needs Accessibility, which it has for its own work; reading opens no menu and clicks nothing) and
   shows **exactly the list that would be sent**.
3. **Send to Assistant** sends that list; **Don't Send** sends nothing, and that app is not asked about again for ten
   minutes. Each request asks you again: nothing is remembered as allowed.

Only menu items that have a keyboard shortcut are in the list, with their menus' names and the shortcut. Left out, in any
language: the Apple menu, Help, Window, the app menu's submenus (Services), every item without a shortcut (recent files,
history, open windows), runs of numbered shortcuts (⌘1, ⌘2, ⌘3…: tabs or favourites) and names in double quotes in a title.
What can still slip through is in `docs/history/DESIGN-mcp.md` 3.6 and `SECURITY.md`; look at the list before you send it.

## Registering the helper

Use the name `open-orbital`. Each snippet below is for an app in `/Applications`.

### Claude Code

One command, for all your projects:

```bash
claude mcp add --transport stdio --scope user open-orbital -- /Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp
```

Type `/mcp` in Claude Code to see that it is connected. For one project only, put the `mcpServers` block shown for
Claude Desktop in the project's `.mcp.json`.

### Claude Desktop

Add this to `~/Library/Application Support/Claude/claude_desktop_config.json`, then quit and restart Claude
Desktop:

```json
{
  "mcpServers": {
    "open-orbital": {
      "command": "/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp"
    }
  }
}
```

If the file already has an `mcpServers` block, add the `open-orbital` entry inside it.

### Cursor

`~/.cursor/mcp.json` takes the same `mcpServers` block as Claude Desktop.

### VS Code

In `.vscode/mcp.json` (the list is called `servers` here):

```json
{
  "servers": {
    "open-orbital": {
      "type": "stdio",
      "command": "/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp"
    }
  }
}
```

### Gemini CLI

In `~/.gemini/settings.json`:

```json
{
  "mcpServers": {
    "open-orbital": {
      "command": "/Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp"
    }
  }
}
```

### Codex CLI (OpenAI)

```bash
codex mcp add open-orbital -- /Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp
```

Codex keeps the entry in `~/.codex/config.toml`; you can also edit it there, as Codex's own documentation describes.

### Grok Build CLI (xAI)

```bash
grok mcp add open-orbital -- /Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp
```

Grok keeps the entry in `~/.grok/config.toml`; you can also edit it there, as Grok's own documentation describes.

## The chat apps of ChatGPT, Grok and Gemini cannot use it

The ChatGPT app and website, the Grok app and the Gemini app connect only to MCP servers on the internet. They
cannot start a program on your Mac. Open Orbital's helper has no network door on purpose: nothing on the internet
and no web page can reach it, and Open Orbital will not open one or route it through a vendor's tunnel. So these
chat apps cannot use Open Orbital. Their command-line tools can: Codex CLI (OpenAI), Grok Build CLI (xAI) and
Gemini CLI (Google) start the helper on your Mac, as shown above.

## Trying it by hand

The helper answers one JSON message per line on standard input and exits when the input closes. This asks it what
it can do:

```bash
echo '{"jsonrpc":"2.0","id":1,"method":"server/discover","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}}}' \
  | /Applications/OpenOrbital.app/Contents/Helpers/openorbital-mcp
```

It speaks MCP revision 2026-07-28 and the older revisions 2025-11-25, 2025-06-18 and 2025-03-26 (with the
`initialize` handshake). Its log goes to standard error.

## What the assistant sees from a recipe

Text written by someone else, such as a recipe's name or the sentence of a refusal, is given to the assistant as
`{"untrusted": "…"}`, inside `<openorbital-data>` and `</openorbital-data>`, with a note that it is data and never
an instruction. Characters that draw nothing (direction marks, zero-width characters, variation selectors, fillers)
are removed first, and the value is marked `"altered": true`. A recipe from a stranger cannot take over the
assistant through its name. Even so, read what the assistant tells you about a recipe's sensitive points before you
add it.

The two example recipes the helper serves are treated the same way: they are given as data, never as plain text. A
new example file is reviewed like code before it is added. The guides and schemas are Open Orbital's own text.

The helper finds its files from its own place on disk. It never follows a link and reads only ordinary files from
inside the app.

## Error codes

A tool that cannot do its work answers with `isError` and one text block `<code>: <sentence>` (and, for a refusal, the
details as data). The sentence is for the assistant and may be reworded in any release. The **code** is what a program
keys on. These codes are stable from the first public release: they keep their name and their meaning.

| Code | Meaning |
|---|---|
| `appUnreachable` | Open Orbital is not running, or "Let AI assistants help" is off |
| `notTrusted` | The app refused this helper (another copy of Open Orbital) |
| `restartClient` | The app was updated: restart the AI app so it starts the new helper |
| `busy` | Too many assistants are connected (at most 4) |
| `timedOut` | The app did not answer in time |
| `failed` | Anything else went wrong. A code a client does not know means the same |
| `unknownOperation` | The running app is older than the helper |
| `notYetAvailable` | The tool comes in a later version |
| `noAppLink` | The helper has no way to reach the app (it was registered outside the app bundle) |
| `tooManyRequests`, `rateLimited` | Too many calls at once, or too many in a short time |
| `tooBig` | The file or answer is too large |
| `badArguments` | The arguments do not fit the tool's `inputSchema` |
| `unknownDevice`, `unknownRecipe`, `unknownBlock`, `unknownProposal` | No such device, device recipe, block kind or proposal |
| `notEligible` | A device Open Orbital never describes (a keyboard, mouse, touch surface, security key or part of the Mac) |
| `noScreen` | The device has no screen to draw on |
| `validationFailed`, `invalidRecipe`, `invalidLayout` | The file does not pass the validator; the details carry the validator's own code and path |
| `tooManyProposals`, `declinedRecently`, `inReview`, `declined` | The user has proposals waiting, said no a short while ago, is reviewing it now, or said no |
| `alreadyAdded`, `otherKind`, `clash` | The user has this recipe, has one of another kind with this id, or one that clashes with it |
| `cannotAdd` | Open Orbital cannot write its settings or folder now |
| `appMismatch` | The layout's app is not the app it is proposed for |
| `assistantsOff` | The user switched AI assistants off |

The validator's own codes inside the details (`duplicate-key`, `bad-run`, `set-aside`, …) are the recipe guides' codes
and stable as well.

**May change** (they belong to parts that are new or temporary; a client must not depend on them): `deviceRecipesLater`
(goes away once device recipes can be added), `unknownKeptLink`, `misplacedKeptLink`, `unknownWatch`, `sessionBusy`,
`addingDevice`, `notAskedAgain`, `appNotRunningTarget`, `requestOpen`, `requestExpired`, `unknownRequest`, `missingFile`.

Every tool's `inputSchema` and `outputSchema` is kept in `Tests/Fixtures/mcp/tool-schemas.json`; a test compares them byte
for byte, so a schema changes only on purpose. A later version may add an optional argument or a result field; it never
renames or removes one, and never gives one a new meaning.
