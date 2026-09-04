# Qdrant Dataspace Example

A standalone example for testing Qdrant data exchange with
[`tx-bootstrap`](https://github.com/connected-intelligent-systems/tx-bootstrap).
It starts an operator, a provider, a consumer, and a private Qdrant instance.

The provider publishes Qdrant's Query API as an EDC asset. The consumer
discovers it, negotiates a contract, starts a transfer, and queries Qdrant
through the participant's authenticated data proxy.

## Run the example

You need Docker Desktop or Docker Engine with Compose v2 and Python 3.9 or
newer. Start the dataspace:

```text
docker compose up -d
```

Compose pulls all images and automatically creates the databases, participants,
Qdrant demo collection, asset, policies, and contract definition. Follow the
bootstrap log until it reports completion:

```text
docker compose logs -f bootstrap
```

The first run downloads the images and can take a few minutes.

### 1. Request access in the consumer portal

Open the [consumer portal](http://localhost:19283), then:

1. Open **Discover Data** and search for `Qdrant`.
2. Open **Qdrant Demo Vector Search** and select **Start Negotiation**.
3. Select the offered policy and confirm the negotiation.
4. Wait on the **Data access** page until the agreement is active.
5. Select **Use Data**, choose **Use through HTTP endpoint (recommended)**,
   and save the transfer.
6. Open the **Transfers** tab and wait for the transfer to reach `STARTED` or
   `COMPLETED`.

This is the normal dataspace control-plane flow: catalog discovery, contract
negotiation, agreement, and transfer creation happen through the consumer.

### 2. Create a consumer API key

In the consumer portal, open **Settings → API Clients**, create a client named
`qdrant-local-client`, and select these scopes:

```text
data:proxy
```

Copy the generated `txb_...` key when it is shown. The portal displays the full
key only once. This is a consumer API key; the provider's Qdrant API key remains
private and is never shared through the dataspace.

### 3. Query Qdrant through the dataspace

Copy the transfer process ID from the completed portal flow, then run the local
consumer with that specific ID:

```text
python app/query_qdrant.py <transfer-process-id>
```

Paste the consumer API key when prompted. The script sends the vector query to
the consumer participant's v0.1.6 data proxy. The participant resolves and
refreshes the transfer's EDR without exposing its endpoint or authorization to
the script.

For non-interactive use, the client also reads the consumer key from
`TXB_API_KEY`:

```sh
TXB_API_KEY=txb_... python app/query_qdrant.py <transfer-process-id>
```

The prompt is preferable for manual use because it keeps the key out of shell
history.

Change the query without editing the script:

```text
python app/query_qdrant.py <transfer-process-id> --vector 0.18,0.12,0.28 --limit 2
```

The client uses only Python's standard library. It works the same way on
Windows, macOS, and Linux and requires no package installation. Windows users
with the Python Launcher can use `py app/query_qdrant.py` instead.

## Explore the participant API

Swagger UI starts with the stack at [http://localhost:18080](http://localhost:18080).
Use the server selector to switch between the consumer and provider participant
APIs. Select **Authorize** and paste the appropriate participant `txb_...` API
key without a `Bearer` prefix before trying protected operations.

The committed [OpenAPI specification](openapi/participant-api.openapi.json) is
copied from the current
[tx-bootstrap participant API](https://github.com/connected-intelligent-systems/tx-bootstrap/blob/main/apps/participant-portal/server/src/openapi/participant-api.openapi.json).
Its original relative server entry is replaced with `/consumer` and `/provider`
so Swagger UI can proxy both APIs without browser CORS configuration.

## Architecture

```text
consumer EDC
    │  catalog, negotiation, transfer
    ▼
consumer participant data proxy
    │  internal EDR resolution and authorization
    ▼
provider EDC data plane
    │  authenticated POST request
    ▼
Qdrant Query API
    └─ collection: tx-bootstrap-demo
```

Qdrant has no host port and is attached only to the provider backend network.
Its API key stays in the provider's private EDC data address. The consumer
application sees neither that credential nor the short-lived EDR authorization.

All application services use published images. The first-party services come
from `ghcr.io/connected-intelligent-systems/tx-bootstrap-*`; Qdrant,
PostgreSQL, Vault, Nginx, Alpine, and the Tractus-X services use their official
images.

## Configuration

The committed defaults work as-is. Docker Compose automatically reads a file
named `.env` when present. Use [.env.example](.env.example) as the template if
you want to change a default.

Common overrides are:

- `TX_BOOTSTRAP_VERSION` for another published tx-bootstrap image tag;
- `TX_BOOTSTRAP_PLATFORM` if the published images support a different platform;
- `QDRANT_COLLECTION` and `QDRANT_ASSET_ID` for the demo resource names.

Use the Python client's `--vector` and `--limit` options to change a query.

After changing provider-side settings, recreate the local data:

```text
docker compose down --volumes
docker compose up -d
```

## Useful Compose commands

```text
docker compose ps -a
docker compose logs -f
docker compose down
docker compose down --volumes
```

The last command also deletes all PostgreSQL, Vault, and Qdrant demo data.

## Local URLs

| Service                 | URL                      |
| ----------------------- | ------------------------ |
| Swagger UI              | `http://localhost:18080` |
| Operator console        | `http://localhost:39080` |
| Provider portal         | `http://localhost:29283` |
| Provider scoped API     | `http://localhost:29282` |
| Provider public gateway | `http://localhost:29284` |
| Consumer portal         | `http://localhost:19283` |
| Consumer scoped API     | `http://localhost:19282` |
| Consumer public gateway | `http://localhost:19284` |

Both local portals open without a login. This intentionally insecure mode is
limited to the loopback-bound development gateways in this example.

See [API.md](API.md) for the equivalent low-level API calls.

This topology and its committed credentials are for isolated local development
only.
