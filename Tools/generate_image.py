#!/usr/bin/env python3
"""Generiert ein Bild über den Grok-Bildgenerator (OpenAI-kompatibler Endpunkt des CLIProxy).

Aufruf:
    python3 Tools/generate_image.py "Prompt ..." out.jpg [--model grok-imagine-image-quality]

Liest Basis-URL und Schlüssel aus der Umgebung (ANTHROPIC_BASE_URL, ANTHROPIC_API_KEY) –
der Schlüssel wird nie ausgegeben oder gespeichert. Ergebnis: 1024×1024-JPEG.
Nachbearbeitung (Zuschnitt, Größe, Kachelbarkeit) erfolgt separat, z. B. mit `sips`.
"""
import argparse
import base64
import json
import os
import sys
import urllib.request


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("prompt")
    parser.add_argument("output")
    parser.add_argument("--model", default="grok-imagine-image-quality")
    parser.add_argument("--timeout", type=int, default=300)
    args = parser.parse_args()

    base = os.environ.get("ANTHROPIC_BASE_URL", "https://cliproxy.crat.ch").rstrip("/")
    key = os.environ.get("ANTHROPIC_API_KEY")
    if not key:
        print("ANTHROPIC_API_KEY fehlt in der Umgebung", file=sys.stderr)
        return 2

    body = json.dumps({
        "model": args.model,
        "prompt": args.prompt,
        "n": 1,
        "response_format": "b64_json",
    }).encode()
    request = urllib.request.Request(
        f"{base}/v1/images/generations",
        data=body,
        headers={"Authorization": f"Bearer {key}", "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=args.timeout) as response:
            payload = json.load(response)
    except Exception as error:  # noqa: BLE001 – Fehlertext ohne Schlüssel ausgeben
        print(f"Anfrage fehlgeschlagen: {error}", file=sys.stderr)
        return 1

    items = payload.get("data") or []
    if not items or not items[0].get("b64_json"):
        print(f"Keine Bilddaten erhalten: {str(payload)[:300]}", file=sys.stderr)
        return 1
    with open(args.output, "wb") as handle:
        handle.write(base64.b64decode(items[0]["b64_json"]))
    print(args.output)
    return 0


if __name__ == "__main__":
    sys.exit(main())
