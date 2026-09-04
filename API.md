# Qdrant Dataspace API Cookbook

This cookbook documents the API calls used by the example repository. Start the
stack first:

```text
docker compose up -d
```

Bootstrap starts automatically with the Compose application. The primary
walkthrough uses the consumer portal for discovery, negotiation, and transfer,
then passes the resulting transfer process to the local Python consumer:

```text
python app/query_qdrant.py <transfer-process-id>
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

Both local portals are intentionally unauthenticated development surfaces bound
to the host loopback interface.

The `provider-did` and `consumer-did` names are Docker-only names. They are
correct in EDC request bodies because the connectors share the local public
network. The participant data proxy can reach those internal endpoints, so
host-side clients do not need to translate them.

The operator BDRS is supporting infrastructure, not a manual step in this
cookbook. It maps business partner numbers (BPNs) to DIDs so connectors can
resolve counterparty identities. Bootstrap registers the issuer mapping and
onboards the provider and consumer; the operator services then provision the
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
Missing or invalid bearer tokens return `401`; valid tokens without the required
scope return `403`. Direct `/management` and `/catalog` bypass paths return
`404` through the local gateways.

## API Client Tokens

API clients are managed through the human administrator surface. They cannot be
created, rotated, or revoked with another machine token.

### Available scopes

The example consumer client needs:

```text
federated-catalog:read
catalog:read
contract-negotiations:read
contract-negotiations:write
contract-agreements:read
transfers:read
transfers:write
data:proxy
```

The provider publisher client needs:

```text
assets:read
assets:write
policies:read
policies:write
contract-definitions:read
contract-definitions:write
```

### Create a client

Create a provider publisher client:

```sh
PROVIDER_CLIENT=$(curl -fsS \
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
export PROVIDER_TOKEN=$(printf '%s' "$PROVIDER_CLIENT" | jq -r '.token')
export PROVIDER_CLIENT_ID=$(printf '%s' "$PROVIDER_CLIENT" | jq -r '.client.id')
```

Create a consumer lifecycle client:

```sh
CONSUMER_CLIENT=$(curl -fsS \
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
export CONSUMER_TOKEN=$(printf '%s' "$CONSUMER_CLIENT" | jq -r '.token')
export CONSUMER_CLIENT_ID=$(printf '%s' "$CONSUMER_CLIENT" | jq -r '.client.id')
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
      "@type": "odrl:Set",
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
      "@type": "odrl:Set",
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

Federated catalog data is cached metadata. Request the authoritative provider
catalog through the consumer EDC before negotiating:

```sh
curl -fsS \
  -X POST http://localhost:19282/api/management/v3/catalog/request \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    "counterPartyAddress": "http://provider-did/api/v1/dsp",
    "counterPartyId": "did:web:provider-did:BPNL00000003AYRE",
    "protocol": "dataspace-protocol-http"
  }' | jq .
```

## Negotiate A Contract

Take the Qdrant dataset's `odrl:hasPolicy` offer from the catalog. This EDC
version expects the target and assigner fields on the submitted offer:

```sh
CATALOG=$(curl -fsS \
  -X POST http://localhost:19282/api/management/v3/catalog/request \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    "counterPartyAddress": "http://provider-did/api/v1/dsp",
    "counterPartyId": "did:web:provider-did:BPNL00000003AYRE",
    "protocol": "dataspace-protocol-http"
  }')
DATASET=$(printf '%s' "$CATALOG" | jq -c --arg id qdrant-demo-asset '
  if type == "array" then .[0] else . end
  | .["dcat:dataset"]
  | if type == "array" then map(select((.["@id"] // "") == $id)) | .[0] else . end
')
OFFER=$(printf '%s' "$DATASET" | jq -c --arg target qdrant-demo-asset --arg assigner BPNL00000003AYRE '
  .["odrl:hasPolicy"] | if type == "array" then .[0] else . end
  | . + {"odrl:target":{"@id":$target},"odrl:assigner":{"@id":$assigner}}
')
curl -fsS \
  -X POST http://localhost:19282/api/management/v3/contractnegotiations \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d "$(jq -n --arg address http://provider-did/api/v1/dsp \
    --arg provider did:web:provider-did:BPNL00000003AYRE \
    --argjson policy "$OFFER" '{
      "@context": [
        "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
        "https://w3id.org/catenax/2025/9/policy/context.jsonld",
        {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
      ],
      "@type": "ContractRequest",
      "counterPartyAddress": $address,
      "counterPartyId": $provider,
      "protocol": "dataspace-protocol-http",
      "policy": $policy
    }')" | tee negotiation.json | jq .
```

Poll the returned negotiation ID until `FINALIZED`:

```sh
NEGOTIATION_ID=$(jq -r '.["@id"] // .id' negotiation.json)
curl -fsS \
  "http://localhost:19282/api/management/v3/contractnegotiations/$NEGOTIATION_ID" \
  -H "Authorization: Bearer $CONSUMER_TOKEN" | jq .
```

The finalized response contains `contractAgreementId`.

## Start A Transfer

Start an HTTP pull transfer using the agreement:

```sh
curl -fsS \
  -X POST http://localhost:19282/api/management/v3/transferprocesses \
  -H "Authorization: Bearer $CONSUMER_TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{
    "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
    "@type": "TransferRequest",
    "counterPartyAddress": "http://provider-did/api/v1/dsp",
    "counterPartyId": "did:web:provider-did:BPNL00000003AYRE",
    "protocol": "dataspace-protocol-http",
    "contractId": "agreement-id-from-finalized-negotiation",
    "transferType": "HttpData-PULL"
  }' | tee transfer.json | jq .
```

Poll the transfer until `STARTED` or `COMPLETED`:

```sh
TRANSFER_ID=$(jq -r '.["@id"] // .id' transfer.json)
curl -fsS \
  "http://localhost:19282/api/management/v3/transferprocesses/$TRANSFER_ID" \
  -H "Authorization: Bearer $CONSUMER_TOKEN" | jq .
```

## Query Data Through The Participant Proxy

Send the Qdrant request to the v0.1.6 participant data proxy using the transfer
process ID:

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
curl -fsS \
  -X POST "http://localhost:19283/api/portal/api-clients/$CONSUMER_CLIENT_ID/rotate" \
  | tee rotated-client.json | jq .
```

Use the returned `.token` as the replacement token. Revoke the client with:

```sh
curl -fsS \
  -X DELETE "http://localhost:19283/api/portal/api-clients/$CONSUMER_CLIENT_ID" \
  -o /dev/null -w '%{http_code}\n'
```

The expected status is `204`. Listing clients never returns full tokens:

```sh
curl -fsS \
  http://localhost:19283/api/portal/api-clients | jq .
```

The separate onboarding route `/api/onboarding/refresh` refreshes onboarding
state; it does not refresh participant API tokens. EDR authorization refresh is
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
