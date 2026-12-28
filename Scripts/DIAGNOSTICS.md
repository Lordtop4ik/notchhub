# NotchHub diagnostics

## Read a local event

Run `python3 Scripts/read_report.py` for the latest export or append the path to one JSON file. The filename is the event ID. Reports live in `~/Library/Application Support/NotchHub/Reports` or `$XDG_DATA_HOME/notchhub/reports` (default `~/.local/share/notchhub/reports`). Supply a specific export to Codex for another installation. There is no automatic access to hosted issues. Apple must have written a readable IPS file before the next launch. External frames may appear as UUID and offset. Preserve `dist/symbols/<UUID>` for each distributed binary.

## Connect a build

Create a macOS and a Python project in Sentry and a Product Analytics project in PostHog. In the repository root create ignored `telemetry.local.json` with the following fields. Fill in only public ingestion values. Leave unused keys empty. Select the actual PostHog region, eu or us.

```json
{"macDSN":"","linuxDSN":"","PostHogKey":"","PostHogRegion":"eu"}
```

Rebuild with `./build_app.sh` and `python3 linux/build_deb.py`. With empty values no telemetry leaves the app. Before releasing a connected Mac build, use `UPLOAD_SYMBOLS=1 ./build_app.sh` with sentry-cli authenticated through CI secrets and SENTRY_ORG and SENTRY_PROJECT set to the macOS project. Keep the matching dSYM. Check a test event in each project before distributing. Disable IP storage in Sentry. Never put private tokens into the JSON, bundle or repository.

## Windows and Linux Desktop (Qt)

Configure CMake from the repository with the local configuration file in place. The build runs `telemetry_config.py --desktop` and embeds only the public PostHog project key and region. Without configuration the app still records local reports. No Sentry DSN is used. To verify the integration offline, run `ctest --test-dir .build/desktop -R DiagnosticsTest --output-on-failure`. The test uses an isolated profile, a child process and a fake event transport.

## Telegram

If Sentry allows custom integration alert actions, deploy worker/alerts.mjs as a Cloudflare module Worker. Bind a KV namespace as ALERTS. Set SENTRY_ORG to the organization slug. Create a bot via @BotFather and start a private chat with it. Set BOT_TOKEN and CHAT_ID as Worker secrets. Create an internal integration with the Worker URL as webhook, enable alert actions and store the integration client secret as SENTRY_SECRET in the Worker. Set up issue rules named exactly `NotchHub new`, `NotchHub regression` and `NotchHub spike` for new issues, resolved issues returning and an occurrence threshold respectively. Select the integration as the action. Test with a synthetic issue. Only the category and issue link are sent. KV suppresses repeats for 15 minutes on a best-effort basis. Run `node --test worker/alerts.test.mjs` for the offline signature and duplicate checks.

## Release checks and dashboard

Use [PostHog EU](https://eu.posthog.com/) with a dedicated NotchHub project. Copy its public project token into `PostHogKey`. In [Sentry](https://sentry.io/) create two projects, macOS and Python, and copy their public DSNs into `macDSN` and `linuxDSN`. Keep paid usage disabled. Use `REQUIRE_TELEMETRY=1 ./build_app.sh` and `REQUIRE_TELEMETRY=1 python3 linux/build_deb.py` to reject missing intake settings. This checks format only. Verify a launch and synthetic crash in private test builds before distribution, then verify both opt-outs.

For a 30-day PostHog dashboard, chart daily launch totals by platform, onboarding completions and updates by version, and Tray additions by day. Track vinyl enablement separately on macOS. Compare crash issues by release in Sentry. Each installation has a random distinct ID until analytics is disabled. A reset or separate OS profile can produce another ID. A Tray addition counts a batch, and enabling a feature does not imply continued use.

For distinct installation counts, group by platform and distinct ID where `properties.id_scope = 'installation'`. Exclude IDs with any event marked `is_owner = true`. Older versions generated a new ID at launch, so their events cannot be included.

For a shared analysis, export only the aggregate results of this SQL query as CSV. Keep raw events, API credentials and individual installation IDs private.

```sql
SELECT toDate(timestamp) AS day, properties.platform AS platform,
       properties.version AS version, properties.build AS build,
       event, count() AS total
FROM events
WHERE timestamp >= now() - INTERVAL 30 DAY
  AND properties.platform IN ('macOS', 'Linux')
  AND event IN ('launch', 'onboarding_completed', 'updated', 'tray_add',
                'vinyl_enabled', 'settings_opened', 'update_check')
GROUP BY day, platform, version, build, event
ORDER BY day, platform, version, build, event
```
