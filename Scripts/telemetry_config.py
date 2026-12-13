"""Only public ingestion parameters may enter either application bundle."""
import json
import os
import plistlib
import re
import sys
from pathlib import Path


def public_config(platform):
    path = Path(__file__).resolve().parents[1] / "telemetry.local.json"
    values = json.loads(path.read_text()) if path.exists() else {}
    allowed = {
        "SentryDSN": (values.get(platform + "DSN"), r"https://[a-f0-9]+@o[0-9]+\.ingest(?:\.[a-z]+)?\.sentry\.io/[0-9]+"),
        "PostHogKey": (values.get("PostHogKey"), r"phc_[a-zA-Z0-9_-]+"),
        "PostHogRegion": (values.get("PostHogRegion", "eu"), "eu|us"),
    }
    result = {}
    for key, (value, pattern) in allowed.items():
        if value:
            if not re.fullmatch(pattern, value):
                raise ValueError(f"Invalid public {key}")
            result[key] = value
    missing = {"SentryDSN", "PostHogKey", "PostHogRegion"} - result.keys()
    if missing:
        message = f"{platform} telemetry missing: {', '.join(sorted(missing))}"
        if os.environ.get("REQUIRE_TELEMETRY") == "1":
            raise ValueError(message)
        print(f"Warning: {message}", file=sys.stderr)
    return result


if __name__ == "__main__":
    plist = Path(sys.argv[1])
    info = plistlib.loads(plist.read_bytes())
    info.update(public_config("mac"))
    plist.write_bytes(plistlib.dumps(info))
