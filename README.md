# Qdrant Dataspace Example

Run a local operator, provider, consumer and private Qdrant database with
[tx-bootstrap v0.7.0](https://github.com/connected-intelligent-systems/tx-bootstrap/tree/v0.7.0).
The provider offers Qdrant vector search through EDC. The consumer negotiates
access, starts an HTTP pull transfer and queries the collection through its
own authenticated data proxy.

## Start the demo

Use Docker with BuildKit and a recent Docker Compose plugin. ARM hosts need
x86-64 emulation for the AMD64 services. The federated catalog builds natively
so the SPARQL sandbox can run on both ARM64 and AMD64. The Python
client needs Python 3.9 or newer and only uses the standard library.

From this directory, run

```sh
docker compose up -d --build
docker compose logs -f bootstrap
```

Compose fetches the pinned tx-bootstrap source commit from GitHub and builds
seven images locally, including the EDC control plane and base data plane.
No separate checkout or registry login is needed. The provider and consumer
share the same builds. Docker pulls third-party images from their upstream
registries. Allow several minutes for the initial build and startup.

Wait for **Bootstrap complete.** The bootstrap job creates the demo collection
with three vectors, publishes the asset and policies, and onboards both
participants. It exits after setup. Run `docker compose ps -a` to see its
exit status and `docker compose logs bootstrap` to check its progress.

**Upgrading the original demo.** Stop the previous example with
`docker compose down` from its old checkout to free the ports. This version
uses the project name `tx-bootstrap-qdrant-v07` and creates fresh volumes.
Leave the old volumes separate and create new agreements, transfers and API
keys. Remove any old `COMPOSE_PROJECT_NAME` override from your environment.

## 1. Request access in the consumer portal

Open the [consumer portal](http://localhost:19283) and sign in with **admin**
and **local-admin-password**. The provider portal uses the same credentials.

1. Open **Discover data** and search for `Qdrant`. If the offer has not
   appeared yet, allow a little time for the catalog to refresh.
2. Open **Qdrant Demo Vector Search**, select the offered policy and confirm
   the negotiation.
3. In **Data access**, wait for the agreement to become active.
4. Start a transfer using **Use through HTTP endpoint (recommended)**.
5. In **Transfers**, wait for `STARTED` or `COMPLETED` and copy the transfer
   process ID. The agreement ID and the asset ID serve different purposes.

## 2. Create a consumer API key

In **Settings → API clients**, create a client named `qdrant-local-client`
with just the `data:proxy` scope. Copy its `txb_...` key when it appears.
The portal displays it only once.

## 3. Query Qdrant

Replace `<transfer-process-id>` with the ID from step 1. Paste the consumer
API key at the prompt.

```sh
python3 app/query_qdrant.py "<transfer-process-id>"
```

The default vector returns three points with `vehicle-001` first. Try a
different vector to get `vehicle-002` first and limit the result to two points.

```sh
python3 app/query_qdrant.py "<transfer-process-id>" --vector 0.18,0.12,0.28 --limit 2
```

On Windows you can use `py` in place of `python3`. For automation, the
client reads `TXB_API_KEY` from the environment.

The client sends a POST request to the consumer's `/api/data/{transferProcessId}`
endpoint. The participant resolves and refreshes the endpoint data reference
(EDR) internally. The provider data plane adds the Qdrant API key before
calling the Query API. Qdrant has no host port and is attached only to the
provider backend network.

## Explore the API

[Swagger UI](http://localhost:18080) lists both participant APIs. Select
the consumer or provider server, choose **Authorize** and paste a scoped API
key for that participant without the `Bearer` prefix. See [API.md](API.md)
for a complete exchange using curl and jq.

The bundled [OpenAPI document](openapi/participant-api.openapi.json) adapts
the [tx-bootstrap v0.7.0 participant API](https://github.com/connected-intelligent-systems/tx-bootstrap/blob/v0.7.0/apps/participant-portal/server/src/openapi/participant-api.openapi.json).
The example replaces the server list with `/consumer` and `/provider` for the
local Swagger proxy. The document retains its [Apache 2.0 license](openapi/Apache-2.0.txt)
and [Eclipse Tractus-X notices](openapi/Tractus-X-NOTICE.txt).

## Configuration and cleanup

The defaults work without an environment file. Copy [.env.example](.env.example)
to `.env` to change `QDRANT_COLLECTION`, `QDRANT_ASSET_ID` or the local demo
key. To build from a matching source checkout, set
`TX_BOOTSTRAP_CONTEXT=../tx-bootstrap` and run the build command again.

Stop the example and preserve its data with `docker compose down`.
Use `docker compose down --volumes` only for a fresh demo. It deletes this
project's PostgreSQL databases, Vault state, catalog caches and Qdrant data.
A fresh demo is recommended after changing the provider resource names.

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

This example binds published ports to loopback. Its committed credentials
and development settings are for isolated local use only.
