import sys
import time
import requests


def main():
    if len(sys.argv) < 2:
        print("Usage: python src/send_test_events.py <CLOUD_RUN_BASE_URL>")
        sys.exit(1)

    url = sys.argv[1].rstrip("/") + "/ingest"
    print(f"Sending streaming test events to: {url}")

    with open("data/stream_events.jsonl", "r", encoding="utf-8") as f:
        for idx, line in enumerate(f, start=1):
            payload = line.strip()
            if not payload:
                continue
            resp = requests.post(
                url,
                data=payload.encode("utf-8"),
                headers={"Content-Type": "application/json"},
                timeout=15,
            )
            print(f"[{idx}] Status {resp.status_code}: {resp.text}")
            time.sleep(0.5)


if __name__ == "__main__":
    main()
