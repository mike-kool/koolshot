# AI control: let Claude or another AI tool drive koolShot

koolShot can be driven by an AI tool running on the same Mac. The tool can take screenshots and screen recordings, mark them up, and save them, without you touching the mouse. It speaks [MCP](https://modelcontextprotocol.io), so it works with Claude Code, Claude Desktop, and other tools that can connect to an MCP server over HTTP.

Nothing about it is online. koolShot listens on this Mac only (`127.0.0.1`), there is no account and no server anywhere else, and every request needs a token that only you can copy out of Settings.

## Turn it on

1. Open koolShot's **Settings** and choose the **AI Control** tab.
2. Turn on **Let AI tools on this Mac control koolShot**. It should say it's listening at `http://127.0.0.1:9890/mcp`.
3. Connect your tool:
   - **Claude Code:** click **Copy Command for Claude Code**, paste it into Terminal, and start a new Claude Code session.
   - **Other tools:** click **Copy Settings for Other Tools** and paste it into the tool's MCP settings file. If the tool asks for the pieces instead, use **Copy Address** and **Copy Token**; the token goes in an `Authorization: Bearer …` header.

macOS must already allow koolShot to record the screen. If you've taken a screenshot with koolShot before, it does.

## What to ask for

Ask in plain words. For example:

- "Take a screenshot of the Safari window, put a red box around the error message and an arrow pointing at it, and save it as login-error."
- "Screenshot the top half of the screen, number the three steps in the sidebar, blur the email address, and copy it to the clipboard."
- "Record the screen for ten seconds while the tests run, trim it to the last five, and save it as a GIF."

## What the tool can do

| Tool | What it does |
| --- | --- |
| `status` | Whether koolShot may record the screen, whether a recording is running, where files are saved, and what's open |
| `list_screens`, `list_windows` | The screens and the windows on them, with sizes and positions |
| `screenshot` | A whole screen, part of one, or one window. koolShot's own windows are left out |
| `record_start`, `record_stop` | Record a screen or part of one as video |
| `list_captures`, `view` | What's open, and what a capture looks like now |
| `find_text` | Where each line of text is in a capture, so marks can point exactly at it |
| `add_mark`, `remove_mark` | Arrows, lines, boxes, ovals, highlighter, pen, text, numbered steps, blur, spotlight, magnifier and ruler. On a recording a mark can show for only part of the time |
| `crop`, `trim`, `undo` | Crop a capture, keep part of a recording, take back the last change |
| `save`, `copy`, `close` | Save into your koolShot folder (PNG or JPEG; MP4, MOV or GIF), copy to the clipboard, close |

Screen positions are in points from the top left of a screen. Positions in a capture are in pixels of the full-size picture.

## What it can't do

- It can't reach koolShot from another computer, or from a web page.
- It can't save anywhere but your koolShot save folder, and it never writes over a file that's already there.
- It can't use AI narration, change your settings, or read your keys.
- It can't throw away unsaved changes unless it says so explicitly.

A connected tool can see what's on your screen through koolShot, so connect only tools you trust. To cut every tool off at once, click **New Token…** or turn AI control off.

## For developers

It is MCP's Streamable HTTP transport, answered with plain JSON: `POST http://127.0.0.1:9890/mcp` with `Authorization: Bearer <token>`. Requests whose `Host` isn't this Mac, or that carry a web page's `Origin`, are refused. The port can be changed in Settings.
