import argparse
import sys
import time
from pathlib import Path

import requests


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Send streaming test events from a JSONL file to the Cloud Run ingestion API."
    )
    parser.add_argument(
        "base_url",
        help="Cloud Run service base URL (e.g., https://orders-ingestion-api-xxxxx.a.run.app)",
    )
    parser.add_argument(
        "--file",
        default="data/stream_events.jsonl",
        help="Path to the JSONL test events file (default: data/stream_events.jsonl)",
    )
    parser.add_argument(
        "--delay",
        type=float,
        default=0.5,
        help="Delay in seconds between requests (default: 0.5)",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()

    if not args.base_url.startswith(("http://", "https://")):
        print("Error: base_url must start with http:// or https://", file=sys.stderr)
        sys.exit(1)

    events_path = Path(args.file)
    if not events_path.is_file():
        print(f"Error: file not found: {events_path}", file=sys.stderr)
        sys.exit(1)

    url = args.base_url.rstrip("/") + "/ingest"
    print(f"Sending streaming test events from {events_path} to: {url}")

    with events_path.open("r", encoding="utf-8") as f:
        for idx, line in enumerate(f, start=1):
            payload = line.strip()
            if not payload:
                continue
            try:
                resp = requests.post(
                    url,
                    data=payload.encode("utf-8"),
                    headers={"Content-Type": "application/json"},
                    timeout=15,
                )
                print(f"[{idx}] Status {resp.status_code}: {resp.text}")
            except requests.RequestException as exc:
                print(f"[{idx}] Request failed: {exc}", file=sys.stderr)
            time.sleep(args.delay)


if __name__ == "__main__":
    main()