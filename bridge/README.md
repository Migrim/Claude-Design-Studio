# design-studio-bridge

Runs Claude Code on your own machine for requests typed in the Design Studio web editor at one-auth.net. It works without the Mac app, so a Linux box or a headless Mac can serve the web editor too.

```
cd bridge
export ONEAUTH_API_KEY=…            # the same key the Mac app uses
node src/cli.js login               # shows a code; approve it in the browser
node src/cli.js                     # waits for requests
```

Needs Node 18+ and the `claude` command (Claude Code), signed in with your own plan.

## How it works

1. Polls `POST /api/v1/remote/poll` (outbound only, nothing listens on your machine).
2. Takes a job, downloads the design (`GET /api/v1/remote/jobs/:id/design`) into a temporary folder.
3. Runs `claude -p` there with file tools only (no shell, no web, no MCP), streaming short progress lines to the website.
4. Uploads the changed text files (`POST /api/v1/remote/jobs/:id/result`); the server saves them as a new version and the Mac app picks it up through sync.
5. Deletes the folder. Stop in the web editor ends the run and keeps what was done.

Only unencrypted designs can be served (the server has to read them). If the Mac app is also online with remote prompts on, whichever polls first takes the job.

Config is stored in `~/.config/design-studio-bridge/config.json` (mode 600). `CLAUDE_BIN` overrides the command, `--model` picks a model.

Tests: `npm test`.
