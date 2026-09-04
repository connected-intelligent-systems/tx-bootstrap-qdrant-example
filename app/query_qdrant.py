#!/usr/bin/env python3
"""Query the negotiated Qdrant asset using a transfer process ID."""

from __future__ import annotations

import argparse
import getpass
import json
import os
import sys
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


DEFAULT_CONSUMER_API_URL = "http://localhost:19282"
DEFAULT_VECTOR = "0.2,0.1,0.3"
DEFAULT_LIMIT = 3


class RequestError(RuntimeError):
    """A remote request failed."""


def parse_vector(value: str) -> list[float]:
    try:
        vector = [float(component.strip()) for component in value.split(",")]
    except ValueError as error:
        raise argparse.ArgumentTypeError(
            "the vector must contain comma-separated numbers"
        ) from error
    if not vector:
        raise argparse.ArgumentTypeError("the vector must not be empty")
    return vector


def positive_integer(value: str) -> int:
    try:
        number = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("the limit must be an integer") from error
    if number < 1:
        raise argparse.ArgumentTypeError("the limit must be at least 1")
    return number


def arguments() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Send a vector query to Qdrant through the participant data proxy "
            "for a completed HttpData-PULL transfer."
        )
    )
    parser.add_argument(
        "transfer_process_id",
        help="transfer process ID copied from the consumer portal",
    )
    parser.add_argument(
        "--vector",
        type=parse_vector,
        default=parse_vector(DEFAULT_VECTOR),
        metavar="N,N,N",
        help=f"query vector (default: {DEFAULT_VECTOR})",
    )
    parser.add_argument(
        "--limit",
        type=positive_integer,
        default=DEFAULT_LIMIT,
        help=f"number of nearest points to return (default: {DEFAULT_LIMIT})",
    )
    parser.add_argument(
        "--consumer-api-url",
        default=DEFAULT_CONSUMER_API_URL,
        help=f"consumer scoped API URL (default: {DEFAULT_CONSUMER_API_URL})",
    )
    return parser.parse_args()


def request_json(
    url: str,
    *,
    method: str = "GET",
    headers: dict[str, str] | None = None,
    payload: dict[str, Any] | None = None,
) -> Any:
    request_headers = {"Accept": "application/json", **(headers or {})}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        request_headers["Content-Type"] = "application/json"

    request = Request(url, data=data, headers=request_headers, method=method)
    try:
        with urlopen(request, timeout=30) as response:
            body = response.read().decode("utf-8")
    except HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace").strip()
        suffix = f": {detail}" if detail else ""
        raise RequestError(f"{method} {url} returned HTTP {error.code}{suffix}") from error
    except URLError as error:
        raise RequestError(f"cannot reach {url}: {error.reason}") from error

    try:
        result = json.loads(body)
    except json.JSONDecodeError as error:
        raise RequestError(f"{method} {url} returned invalid JSON") from error
    return result


def main() -> int:
    options = arguments()
    api_key = os.environ.get("TXB_API_KEY") or getpass.getpass(
        "Consumer API key (txb_...): "
    ).strip()
    if not api_key:
        print("A consumer API key is required.", file=sys.stderr)
        return 2

    try:
        transfer_id = quote(options.transfer_process_id, safe="")
        query_url = f"{options.consumer_api_url.rstrip('/')}/api/data/{transfer_id}"
        print("Querying Qdrant through the participant data proxy...")
        result = request_json(
            query_url,
            method="POST",
            headers={"Authorization": f"Bearer {api_key}"},
            payload={
                "query": options.vector,
                "limit": options.limit,
                "with_payload": True,
                "with_vector": False,
            },
        )
        if not isinstance(result, dict):
            raise RequestError("Qdrant returned an unexpected JSON value")
    except RequestError as error:
        print(f"Error: {error}", file=sys.stderr)
        return 1

    points = (
        result.get("result", {}).get("points")
        if isinstance(result.get("result"), dict)
        else None
    )
    if result.get("status") != "ok" or not isinstance(points, list):
        print("Error: Qdrant returned an unexpected response.", file=sys.stderr)
        return 1

    print(
        json.dumps(
            {
                "status": result["status"],
                "time": result.get("time"),
                "count": len(points),
                "points": points,
            },
            indent=2,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
