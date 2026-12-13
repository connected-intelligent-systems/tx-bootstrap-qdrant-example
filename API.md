# Qdrant Dataspace API Cookbook

This cookbook documents the API calls used by the example repository. Start the
stack as described in the [README](README.md) and wait for `Bootstrap complete.`

```text
docker compose up -d --build
docker compose logs -f bootstrap
```

Bootstrap starts automatically with the Compose application. The primary
walkthrough uses the consumer portal for discovery, negotiation, and transfer,
then passes the resulting transfer process to the local Python consumer:

```text
python3 app/query_qdrant.py "<transfer-process-id>"
```

See [README.md](README.md) for the UI walkthrough. The remaining command snippets
are an optional POSIX-shell cookbook for running the same operations directly.

## Base URLs

| Role                     | URL                      | Purpose                         |
| ------------------------ | ------------------------ | ------------------------------- |
| Swagger UI               | `http://localhost:18080` | Interactive participant API     |
| Operator console         | `http://localhost:39080` | Operator UI and admin API       |
| Operator BDRS management | `http://localhost:39081` | Internal BPN-to-DID registry    |
| Operator public gateway  | `http://localhost:39084` | Public issuer and BDRS gateway  |
| Provider portal          | `http://localhost:29283` | Human administrator API         |
| Provider scoped API      | `http://localhost:29282` | Provider machine API            |
| Provider public gateway  | `http://localhost:29284` | Provider DSP and data plane     |
| Consumer portal          | `http://localhost:19283` | Human administrator API         |
| Consumer scoped API      | `http://localhost:19282` | Consumer machine API            |
| Consumer public gateway  | `http://localhost:19284` | Consumer public participant API |

Both portals use HTTP Basic authentication with `admin` and
`local-admin-password`. The client examples use the default loopback ports.

The `provider-did` and `consumer-did` names are Docker-only names. They are
correct in EDC request bodies because the connectors share the local public
network. The participant data proxy can reach those internal endpoints, so
host-side clients do not need to translate them.

Bootstrap configures the operator BDRS. It maps business partner numbers (BPNs) to DIDs so connectors can
resolve counterparty identities. Bootstrap registers the issuer mapping and
onboards the provider and consumer. The operator services then provision the
remaining BDRS and issuer state automatically. The onboarding service also
publishes the participant directory used by the federated catalogs.

## Authentication

The client uses one scoped `txb_` bearer token at the participant gateway. The
participant resolves the EDR and applies its short-lived data-plane
authorization internally.

The Qdrant API key is a provider-private credential. It is never returned to
the consumer.

The participant-facing OpenAPI contract is public:

```sh
curl -fsS http://localhost:19282/api/openapi.json | jq .
```

The same contract is committed under `openapi/` and loaded by Swagger UI with
consumer and provider server choices. In Swagger UI, paste a participant API
key into **Authorize** without adding the `Bearer` prefix yourself.

Each protected operation declares its required scope in `x-required-scope`.
Missing or invalid bearer tokens return `401`. Valid tokens without the required
scope return `403`. Direct `/management` and `/catalog` bypass paths return
`404` through the local gateways.

## API Client Tokens

API clients are managed through the human administrator surface. They cannot be
created, rotated, or revoked with another machine token.

### Available scopes

The following scopes cover all consumer commands in this guide.

```text
federated-catalog:read
federated-catalog:sparql
catalog:read
contract-negotiations:read
contract-negotiations:write
contract-agreements:read
transfers:read
transfers:write
data:proxy
```

The optional provider client uses these scopes.

```text
assets:read
assets:write
policies:read
policies:write
contract-definitions:read
contract-definitions:write
```

### Create a client

For the seeded demo, skip the provider client and publication sections.
Create the consumer client below and continue with the [federated catalog](#federated-catalog).
Use the same shell for all snippets. They require curl and jq.

The optional provider client can publish assets when you are testing a
different dataset. Bootstrap has already created the IDs shown below, so
creating them a second time can return HTTP 409.

```sh
PROVIDER_CLIENT=$(curl -fsS -u admin:local-admin-password \
  -X POST http://localhost:29283/api/portal/api-clients \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "qdrant publisher",
    "scopes": [
      "assets:read",
      "assets:write",
      "policies:read",
      "policies:write",
      "contract-definitions:read",
      "contract-definitions:write"
    ],
    "expiresInDays": 1
  }')
PROVIDER_TOKEN=$(printf '%s' "$PROVIDER_CLIENT" | jq -er '.token')
PROVIDER_CLIENT_ID=$(printf '%s' "$PROVIDER_CLIENT" | jq -er '.client.id')
```

Create a consumer client for discovery, negotiation, transfer and data access.

```sh
CONSUMER_CLIENT=$(curl -fsS -u admin:local-admin-password \
  -X POST http://localhost:19283/api/portal/api-clients \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "qdrant consumer",
    "scopes": [
      "federated-catalog:read",
      "federated-catalog:sparql",
      "catalog:read",
      "contract-negotiations:read",
      "contract-negotiations:write",
      "contract-agreements:read",
      "transfers:read",
      "transfers:write",
      "data:proxy"
    ],
    "expiresInDays": 1
  }')
CONSUMER_TOKEN=$(printf '%s' "$CONSUMER_CLIENT" | jq -er '.token')
CONSUMER_CLIENT_ID=$(printf '%s' "$CONSUMER_CLIENT" | jq -er '.client.id')
```

The complete token is returned only by create and rotate responses. Only a hash
and a short hint are persisted in the participant database.

## Create An Asset

The asset data address points directly to Qdrant's private Query API:

```text
provider data plane -> Qdrant
```

Create an asset through the provider scoped API:

```sh
curl -fsS \
  -X POST http://localhost:29282/api/management/v3/assets \
  -H "Authorization: Bearer $PROVIDER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": {
      "@vocab": "https://w3id.org/edc/v0.0.1/ns/",
      "dct": "http://purl.org/dc/terms/",
      "dcat": "http://www.w3.org/ns/dcat#"
    },
    "@id": "qdrant-demo-asset",
    "properties": {
      "dct:title": "Qdrant Demo Vector Search",
      "dct:description": "Vector similarity results from the provider Qdrant collection",
      "dcat:mediaType": "application/json",
      "dcat:keyword": ["qdrant", "vector search", "dataspace"]
    },
    "dataAddress": {
      "type": "ProxyHttpData",
      "baseUrl": "http://provider-qdrant:6333/collections/tx-bootstrap-demo/points/query",
      "header:Accept": "application/json",
      "header:Content-Type": "application/json",
      "proxyPath": "true",
      "proxyQueryParams": "true",
      "proxyMethod": "true",
      "proxyBody": "true",
      "authKey": "api-key",
      "authCode": "local-qdrant-key"
    }
  }'
```

`authKey` and `authCode` let the provider data plane authenticate to its private
Qdrant instance. The four proxy flags allow the negotiated endpoint to carry
the participant proxy's path, query, method, and body. The consumer application
receives neither the Qdrant URL nor its API key.

## Create Policies

Create an access policy requiring an active membership credential:

```sh
curl -fsS \
  -X POST http://localhost:29282/api/management/v3/policydefinitions \
  -H "Authorization: Bearer $PROVIDER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": [
      "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
      "https://w3id.org/catenax/2025/9/policy/context.jsonld",
      {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
    ],
    "@id": "qdrant-membership-policy",
    "policy": {
      "@type": "Set",
      "permission": [{
        "action": "access",
        "constraint": {
          "leftOperand": "Membership",
          "operator": "eq",
          "rightOperand": "active"
        }
      }]
    }
  }'
```

Create a data-exchange policy:

```sh
curl -fsS \
  -X POST http://localhost:29282/api/management/v3/policydefinitions \
  -H "Authorization: Bearer $PROVIDER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": [
      "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
      "https://w3id.org/catenax/2025/9/policy/context.jsonld",
      {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
    ],
    "@id": "qdrant-dataexchange-policy",
    "policy": {
      "@type": "Set",
      "permission": [{
        "action": "use",
        "constraint": {
          "and": [
            {"leftOperand": "Membership", "operator": "eq", "rightOperand": "active"},
            {"leftOperand": "FrameworkAgreement", "operator": "eq", "rightOperand": "DataExchangeGovernance:1.0"},
            {"leftOperand": "UsagePurpose", "operator": "isAnyOf", "rightOperand": "cx.core.industrycore:1"}
          ]
        }
      }]
    }
  }'
```

List policies with a query:

```sh
curl -fsS \
  -X POST http://localhost:29282/api/management/v3/policydefinitions/request \
  -H "Authorization: Bearer $PROVIDER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"@context":{"@vocab":"https://w3id.org/edc/v0.0.1/ns/"},"offset":0,"limit":100}' \
  | jq .
```

## Create A Contract Definition

Bind the asset to its access and usage policies:

```sh
curl -fsS \
  -X POST http://localhost:29282/api/management/v3/contractdefinitions \
  -H "Authorization: Bearer $PROVIDER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    "@id": "qdrant-contract-definition",
    "accessPolicyId": "qdrant-membership-policy",
    "contractPolicyId": "qdrant-dataexchange-policy",
    "assetsSelector": [{
      "@type": "Criterion",
      "operandLeft": "https://w3id.org/edc/v0.0.1/ns/id",
      "operator": "=",
      "operandRight": "qdrant-demo-asset"
    }]
  }'
```

The contract definition publishes an offer. It does not grant access until the
consumer negotiates an agreement.

## Federated Catalog

The consumer-local federated catalog asynchronously crawls participant records
from the operator and catalogs through the consumer EDC.

Search cached datasets:

```sh
curl -fsS \
  'http://localhost:19282/api/federated-catalog/v1/datasets?q=Qdrant%20Demo&limit=20' \
  -H "Authorization: Bearer $CONSUMER_TOKEN" | jq .
```

Inspect crawl status:

```sh
curl -fsS http://localhost:19282/api/federated-catalog/v1/participants \
  -H "Authorization: Bearer $CONSUMER_TOKEN" | jq .
```

Run bounded read-only SPARQL:

```sh
curl -fsS -G \
  http://localhost:19282/api/federated-catalog/v1/sparql \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  --data-urlencode 'query=SELECT ?dataset ?title WHERE { ?dataset <http://purl.org/dc/terms/title> ?title } LIMIT 100' \
  -H 'Accept: application/sparql-results+json' | jq .
```

The catalog cache helps locate a dataset. Request the current offer from the
provider before negotiating. For tx-bootstrap 0.7.0 the two local connectors
use DSP 2025-1. Keep the following variables in the same shell.

```sh
MGMT=http://localhost:19282/api/management/v3
PROVIDER_DID=did:web:provider-did:BPNL00000003AYRE
ASSET_ID=${QDRANT_ASSET_ID:-qdrant-demo-asset}
consumer_api() {
  curl -fsS -H "Authorization: Bearer $CONSUMER_TOKEN" "$@"
}
CONNECTION=$(consumer_api "$MGMT/connectordiscovery/dspversionparams" \
  -H 'Content-Type: application/json' \
  -d "$(jq -n --arg did "$PROVIDER_DID" '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    counterPartyAddress: "http://provider-did/api/v1/dsp",
    counterPartyId: $did
  }')")
DSP=$(printf '%s' "$CONNECTION" | jq -er '.counterPartyAddress')
PROTOCOL=$(printf '%s' "$CONNECTION" | jq -er '.protocol')
CATALOG=$(consumer_api "$MGMT/catalog/request" \
  -H 'Content-Type: application/json' \
  -d "$(jq -n --arg address "$DSP" --arg did "$PROVIDER_DID" --arg protocol "$PROTOCOL" '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    counterPartyAddress: $address, counterPartyId: $did, protocol: $protocol
  }')")
```

## Negotiate a contract

Select the offer for this asset, then add its target and the provider DID.
If there is no offer yet, wait for bootstrap to finish and fetch the catalog
again.

```sh
OFFER=$(printf '%s' "$CATALOG" | jq -ec --arg id "$ASSET_ID" --arg did "$PROVIDER_DID" '
  [.dataset // .["dcat:dataset"]] | flatten | map(select(.["@id"] == $id)) | .[0]
  | [.hasPolicy // .["odrl:hasPolicy"]] | flatten | .[0]
  | select(.["@id"]) | . + {target: $id, assigner: $did}
')
NEGOTIATION_ID=$(consumer_api "$MGMT/contractnegotiations" \
  -H 'Content-Type: application/json' \
  -d "$(jq -n --arg address "$DSP" --arg did "$PROVIDER_DID" \
    --arg protocol "$PROTOCOL" --argjson policy "$OFFER" '{
      "@context": [
        "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
        "https://w3id.org/catenax/2025/9/policy/context.jsonld",
        {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
      ],
      "@type": "ContractRequest",
      counterPartyAddress: $address, counterPartyId: $did,
      protocol: $protocol, policy: $policy
    }')" | jq -er '.["@id"] // .id')
```

Repeat this status check until the state is `FINALIZED` and the response
contains an agreement ID.

```sh
NEGOTIATION=$(consumer_api "$MGMT/contractnegotiations/$NEGOTIATION_ID")
printf '%s' "$NEGOTIATION" | jq '{state, contractAgreementId}'
```

## Start a transfer

Use the finalized agreement for an HTTP pull transfer.

```sh
AGREEMENT_ID=$(printf '%s' "$NEGOTIATION" | jq -er '.contractAgreementId')
TRANSFER_ID=$(consumer_api "$MGMT/transferprocesses" \
  -H 'Content-Type: application/json' \
  -d "$(jq -n --arg address "$DSP" --arg did "$PROVIDER_DID" \
    --arg protocol "$PROTOCOL" --arg contract "$AGREEMENT_ID" '{
      "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
      "@type": "TransferRequest",
      counterPartyAddress: $address, counterPartyId: $did,
      protocol: $protocol, contractId: $contract, transferType: "HttpData-PULL"
    }')" | jq -er '.["@id"] // .id')
printf '%s\n' "$TRANSFER_ID"
```

Repeat this check until the transfer is `STARTED` or `COMPLETED`.

```sh
consumer_api "$MGMT/transferprocesses/$TRANSFER_ID" | jq '{state}'
```

## Query Data Through The Participant Proxy

Send the Qdrant request through the participant data proxy using the transfer
process ID. You can also use `TXB_API_KEY="$CONSUMER_TOKEN" python3 app/query_qdrant.py "$TRANSFER_ID"`.

```sh
curl -fsS -X POST "http://localhost:19282/api/data/$TRANSFER_ID" \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "query": [0.2, 0.1, 0.3],
    "limit": 3,
    "with_payload": true,
    "with_vector": false
  }' | jq .
```

The participant resolves and refreshes the EDR as needed, replaces the local
bearer token with the data-plane authorization, and streams the response. The
consumer application receives neither the EDR credentials nor the provider's
Qdrant credential.

Expected result:

```json
{
  "result": {
    "points": [
      {
        "id": 1,
        "score": 1.0,
        "payload": {
          "recordId": "vehicle-001",
          "name": "Electric vehicle battery"
        }
      }
    ]
  },
  "status": "ok",
  "time": 0.001
}
```

Scores and timing vary slightly by Qdrant version. The point IDs and payload
shape are deterministic for this example.

## Rotate And Revoke Tokens

There is no OAuth-style refresh-token endpoint for participant API clients.
Rotation is an administrator operation that replaces the token and invalidates
the old one immediately:

```sh
CONSUMER_TOKEN=$(curl -fsS -u admin:local-admin-password \
  -X POST "http://localhost:19283/api/portal/api-clients/$CONSUMER_CLIENT_ID/rotate" \
  | jq -er .token)
```

The new token is now in `CONSUMER_TOKEN`. Revoke the client when finished.

```sh
curl -fsS -u admin:local-admin-password \
  -X DELETE "http://localhost:19283/api/portal/api-clients/$CONSUMER_CLIENT_ID" \
  -o /dev/null -w '%{http_code}\n'
```

The expected status is `204`. Listing clients never returns full tokens:

```sh
curl -fsS -u admin:local-admin-password \
  http://localhost:19283/api/portal/api-clients | jq .
```

The separate onboarding route `/api/onboarding/refresh` refreshes onboarding
state. EDR authorization refresh is
handled on demand by the participant data proxy.

## Cleanup

Revoke locally created API clients in the consumer portal when they are no
longer needed, or use the same `DELETE /api/portal/api-clients/{id}` call.

Preserve local state:

```sh
docker compose down
```

Remove PostgreSQL, Vault, and Qdrant volumes:

```sh
docker compose down --volumes
```
