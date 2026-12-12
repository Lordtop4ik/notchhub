# NotchHub diagnostics

## Read a local event

Run `python3 Scripts/read_report.py` for the latest export or append the path to one JSON file. The filename is the event ID. Reports live in `~/Library/Application Support/NotchHub/Reports` or `$XDG_DATA_HOME/notchhub/reports` (default `~/.local/share/notchhub/reports`). Supply a specific export to Codex for another installation. There is no automatic access to hosted issues. Apple must have written a readable IPS file before the next launch. External frames may appear as UUID and offset. Preserve `dist/symbols/<UUID>` for each distributed binary.

## Connect a build

Create a macOS and a Python project in Sentry and a Product Analytics project in PostHog. In the repository root create ignored `telemetry.local.json` with the following fields. Fill in only public ingestion values. Leave unused keys empty. Select the actual PostHog region, eu or us.

```json
{"macDSN":"","linuxDSN":"","PostHogKey":"","PostHogRegion":"eu"}
```

Rebuild with `./build_app.sh` and `python3 linux/build_deb.py`. With empty values no telemetry leaves the app. Before releasing a connected Mac build, use `UPLOAD_SYMBOLS=1 ./build_app.sh` with sentry-cli authenticated through CI secrets and SENTRY_ORG and SENTRY_PROJECT set to the macOS project. Keep the matching dSYM. Check a test event in each project before distributing. Disable IP storage in Sentry. Never put private tokens into the JSON, bundle or repository.

## Telegram

If Sentry allows custom integration alert actions, deploy worker/alerts.mjs as a Cloudflare module Worker. Bind a KV namespace as ALERTS. Set SENTRY_ORG to the organization slug. Create a bot via @BotFather and start a private chat with it. Set BOT_TOKEN and CHAT_ID as Worker secrets. Create an internal integration with the Worker URL as webhook, enable alert actions and store the integration client secret as SENTRY_SECRET in the Worker. Set up issue rules named exactly `NotchHub new`, `NotchHub regression` and `NotchHub spike` for new issues, resolved issues returning and an occurrence threshold respectively. Select the integration as the action. Test with a synthetic issue. Only the category and issue link are sent. KV suppresses repeats for 15 minutes on a best-effort basis. Run `node --test worker/alerts.test.mjs` for the offline signature and duplicate checks.
