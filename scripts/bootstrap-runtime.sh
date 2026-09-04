#!/usr/bin/env bash
set -euo pipefail

BPN_ISSUER="${BPN_ISSUER:-BPNL00000003CRHK}"
BPN_PROVIDER="${BPN_PROVIDER:-BPNL00000003AYRE}"
BPN_CONSUMER="${BPN_CONSUMER:-BPNL00000003AZQP}"
ISSUER_DID_HOST="${ISSUER_DID_HOST:-issuer-did}"
PROVIDER_DID_HOST="${PROVIDER_DID_HOST:-provider-did}"
CONSUMER_DID_HOST="${CONSUMER_DID_HOST:-consumer-did}"
BDRS_API_KEY="${BDRS_API_KEY:-password}"
EDC_API_KEY="${EDC_API_KEY:-password}"
QDRANT_URL="${QDRANT_URL:-http://provider-qdrant:6333}"
QDRANT_API_KEY="${QDRANT_API_KEY:-local-qdrant-key}"
QDRANT_COLLECTION="${QDRANT_COLLECTION:-tx-bootstrap-demo}"
QDRANT_VECTOR_SIZE="${QDRANT_VECTOR_SIZE:-3}"
PROVIDER_DEMO_ASSET_URL="${PROVIDER_DEMO_ASSET_URL:-$QDRANT_URL/collections/$QDRANT_COLLECTION/points/query}"
PROVIDER_DEMO_ASSET_ID="${PROVIDER_DEMO_ASSET_ID:-qdrant-demo-asset}"
PROVIDER_DEMO_ASSET_NAME="${PROVIDER_DEMO_ASSET_NAME:-Qdrant Demo Vector Search}"
PROVIDER_DEMO_ASSET_NAME="${PROVIDER_DEMO_ASSET_NAME#\'}"
PROVIDER_DEMO_ASSET_NAME="${PROVIDER_DEMO_ASSET_NAME%\'}"
PROVIDER_DEMO_ASSET_AUTH_KEY="${PROVIDER_DEMO_ASSET_AUTH_KEY:-api-key}"
PROVIDER_DEMO_ASSET_AUTH_CODE="${PROVIDER_DEMO_ASSET_AUTH_CODE:-$QDRANT_API_KEY}"

DID_ISSUER="did:web:${ISSUER_DID_HOST}:${BPN_ISSUER}"
DID_PROVIDER="did:web:${PROVIDER_DID_HOST}:${BPN_PROVIDER}"
DID_CONSUMER="did:web:${CONSUMER_DID_HOST}:${BPN_CONSUMER}"
BDRS_MGMT_URL="http://operator-bdrs-server:8081"
PROVIDER_MGMT_URL="http://provider-controlplane:8081"
PROVIDER_DSP_URL="http://${PROVIDER_DID_HOST}/api/v1/dsp"
CONSUMER_DSP_URL="http://${CONSUMER_DID_HOST}/api/v1/dsp"
PROVIDER_CREDENTIALS_URL="http://${PROVIDER_DID_HOST}/api/credentials"
CONSUMER_CREDENTIALS_URL="http://${CONSUMER_DID_HOST}/api/credentials"
OPERATOR_CONSOLE_API_URL="http://operator-console:3000/api"
PROVIDER_ONBOARDING_URL="http://provider-participant-portal-backend:3000"
CONSUMER_ONBOARDING_URL="http://consumer-participant-portal-backend:3000"
OPERATOR_DIRECTORY_URL="http://operator-onboarding-service:3000/api/network/participants"

step() { printf '\n=== %s ===\n' "$1"; }
ok() { printf '  OK %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1" >&2; exit 1; }

PGPASSWORD="${POSTGRES_PASSWORD:-password}" psql \
    -h postgres \
    -U "${POSTGRES_USER:-user}" \
    -d dataspace_admin \
    -v ON_ERROR_STOP=1 \
    -c "DELETE FROM onboarding_cases WHERE bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER') OR requested_bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER') OR business_partner_id IN (SELECT id FROM business_partners WHERE assigned_bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER') OR requested_bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER')); DELETE FROM business_partners WHERE assigned_bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER') OR requested_bpn IN ('$BPN_PROVIDER', '$BPN_CONSUMER');" \
    >/dev/null 2>&1 || true

wait_for_health() {
    local name="$1" url="$2" attempt=0
    printf '  Waiting for %s' "$name"
    while [ "$attempt" -lt 90 ]; do
        if curl -sf "$url" >/dev/null 2>&1; then
            printf ' OK\n'
            return 0
        fi
        attempt=$((attempt + 1))
        sleep 2
        printf '.'
    done
    printf ' TIMEOUT\n'
    return 1
}

wait_for_qdrant() {
    local attempt=0
    printf '  Waiting for Qdrant'
    while [ "$attempt" -lt 90 ]; do
        if curl -sf -H "api-key: $QDRANT_API_KEY" "$QDRANT_URL/readyz" >/dev/null 2>&1; then
            printf ' OK\n'
            return 0
        fi
        attempt=$((attempt + 1))
        sleep 2
        printf '.'
    done
    printf ' TIMEOUT\n'
    return 1
}

wait_for_health 'issuer IdentityHub' 'http://operator-issuer-identityhub:8081/api/check/readiness'
wait_for_health 'provider IdentityHub' 'http://provider-identityhub:8081/api/check/readiness'
wait_for_health 'consumer IdentityHub' 'http://consumer-identityhub:8081/api/check/readiness'
wait_for_health 'BDRS' 'http://operator-bdrs-server:8080/api/check/startup'
wait_for_health 'provider control plane' 'http://provider-controlplane:8080/api/check/health'
wait_for_health 'consumer control plane' 'http://consumer-controlplane:8080/api/check/health'
wait_for_health 'provider data plane' 'http://provider-dataplane:8080/api/check/startup'
wait_for_health 'consumer data plane' 'http://consumer-dataplane:8080/api/check/startup'
wait_for_health 'operator console' 'http://operator-console:3000'
wait_for_health 'provider portal' "$PROVIDER_ONBOARDING_URL/health"
wait_for_health 'consumer portal' "$CONSUMER_ONBOARDING_URL/health"
wait_for_qdrant

step 'Seeding Qdrant'
collection_url="$QDRANT_URL/collections/$QDRANT_COLLECTION"
collection_status="$(curl -s -o /dev/null -w '%{http_code}' \
    -H "api-key: $QDRANT_API_KEY" "$collection_url")"
if [ "$collection_status" = 404 ]; then
    collection_status="$(curl -s -o /dev/null -w '%{http_code}' \
        -X PUT "$collection_url" \
        -H "api-key: $QDRANT_API_KEY" \
        -H 'Content-Type: application/json' \
        -d "$(jq -n --argjson size "$QDRANT_VECTOR_SIZE" \
            '{vectors:{size:$size,distance:"Cosine"}}')")"
fi
case "$collection_status" in 200|201) ok "collection $QDRANT_COLLECTION" ;; *) fail "Qdrant collection returned HTTP $collection_status" ;; esac

points='{
  "points": [
    {
      "id": 1,
      "vector": [0.20, 0.10, 0.30],
      "payload": {
        "recordId": "vehicle-001",
        "name": "Electric vehicle battery",
        "category": "battery",
        "description": "High-voltage battery pack for an electric vehicle"
      }
    },
    {
      "id": 2,
      "vector": [0.18, 0.12, 0.28],
      "payload": {
        "recordId": "vehicle-002",
        "name": "Battery thermal profile",
        "category": "battery",
        "description": "Thermal behavior observed during a controlled charge cycle"
      }
    },
    {
      "id": 3,
      "vector": [0.85, 0.10, 0.05],
      "payload": {
        "recordId": "vehicle-003",
        "name": "Electric motor efficiency",
        "category": "motor",
        "description": "Efficiency measurements for a traction motor"
      }
    }
  ]
}'
curl -fsS -X PUT "$collection_url/points?wait=true" \
    -H "api-key: $QDRANT_API_KEY" \
    -H 'Content-Type: application/json' \
    -d "$points" >/dev/null
ok 'three demo points'

step 'Registering issuer BPN-to-DID mapping'
status="$(curl -s -o /dev/null -w '%{http_code}' \
    -X PUT "$BDRS_MGMT_URL/api/management/bpn-directory" \
    -H 'Content-Type: application/json' \
    -H "x-api-key: $BDRS_API_KEY" \
    -d "$(jq -n --arg bpn "$BPN_ISSUER" --arg did "$DID_ISSUER" '{bpn:$bpn,did:$did}')")"
case "$status" in 200|204|409) ok "$BPN_ISSUER -> $DID_ISSUER" ;; *) fail "issuer BDRS registration returned HTTP $status" ;; esac

step 'Publishing Qdrant asset'
asset_body="$(jq -n \
    --arg id "$PROVIDER_DEMO_ASSET_ID" \
    --arg name "$PROVIDER_DEMO_ASSET_NAME" \
    --arg url "$PROVIDER_DEMO_ASSET_URL" \
    --arg authKey "$PROVIDER_DEMO_ASSET_AUTH_KEY" \
    --arg authCode "$PROVIDER_DEMO_ASSET_AUTH_CODE" '{
      "@context": {
        "@vocab": "https://w3id.org/edc/v0.0.1/ns/",
        "dct": "http://purl.org/dc/terms/",
        "dcat": "http://www.w3.org/ns/dcat#"
      },
      "@id": $id,
      properties: {
        "dct:title": $name,
        "dct:description": "Qdrant vector-search results exposed through a negotiated EDC asset",
        "dcat:mediaType": "application/json",
        "dcat:keyword": ["qdrant", "vector search", "dataspace"]
      },
      dataAddress: {
        type: "ProxyHttpData",
        baseUrl: $url,
        "header:Accept": "application/json",
        "header:Content-Type": "application/json",
        proxyPath: "true",
        proxyQueryParams: "true",
        proxyMethod: "true",
        proxyBody: "true",
        authKey: $authKey,
        authCode: $authCode
      }
    }')"
status="$(curl -s -o /dev/null -w '%{http_code}' \
    -X POST "$PROVIDER_MGMT_URL/management/v3/assets" \
    -H 'Content-Type: application/json' \
    -H "X-Api-Key: $EDC_API_KEY" \
    -d "$asset_body")"
if [ "$status" = 409 ]; then
    status="$(curl -s -o /dev/null -w '%{http_code}' \
        -X PUT "$PROVIDER_MGMT_URL/management/v3/assets" \
        -H 'Content-Type: application/json' \
        -H "X-Api-Key: $EDC_API_KEY" \
        -d "$asset_body")"
fi
case "$status" in 200|201|204) ok "$PROVIDER_DEMO_ASSET_ID" ;; *) fail "asset publication returned HTTP $status" ;; esac

membership_policy='{
  "@context": [
    "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
    "https://w3id.org/catenax/2025/9/policy/context.jsonld",
    {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
  ],
  "@type": "PolicyDefinition",
  "@id": "qdrant-membership-policy",
  "policy": {"@type": "Set", "permission": [{
    "action": "access",
    "constraint": {"leftOperand": "Membership", "operator": "eq", "rightOperand": "active"}
  }]}
}'
status="$(curl -s -o /dev/null -w '%{http_code}' -X POST \
    "$PROVIDER_MGMT_URL/management/v3/policydefinitions" \
    -H 'Content-Type: application/json' -H "X-Api-Key: $EDC_API_KEY" -d "$membership_policy")"
case "$status" in 200|204|409) ok 'membership policy' ;; *) fail "membership policy returned HTTP $status" ;; esac

contract_policy='{
  "@context": [
    "https://w3id.org/dspace/2025/1/odrl-profile.jsonld",
    "https://w3id.org/catenax/2025/9/policy/context.jsonld",
    {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"}
  ],
  "@type": "PolicyDefinition",
  "@id": "qdrant-dataexchange-policy",
  "policy": {"@type": "Set", "permission": [{
    "action": "use",
    "constraint": {"and": [
      {"leftOperand": "Membership", "operator": "eq", "rightOperand": "active"},
      {"leftOperand": "FrameworkAgreement", "operator": "eq", "rightOperand": "DataExchangeGovernance:1.0"},
      {"leftOperand": "UsagePurpose", "operator": "isAnyOf", "rightOperand": "cx.core.industrycore:1"}
    ]}
  }]}
}'
status="$(curl -s -o /dev/null -w '%{http_code}' -X POST \
    "$PROVIDER_MGMT_URL/management/v3/policydefinitions" \
    -H 'Content-Type: application/json' -H "X-Api-Key: $EDC_API_KEY" -d "$contract_policy")"
case "$status" in 200|204|409) ok 'data-exchange policy' ;; *) fail "data-exchange policy returned HTTP $status" ;; esac

contract_definition="$(jq -n --arg asset "$PROVIDER_DEMO_ASSET_ID" '{
  "@context": {"@vocab": "https://w3id.org/edc/v0.0.1/ns/"},
  "@id": "qdrant-contract-definition",
  "accessPolicyId": "qdrant-membership-policy",
  "contractPolicyId": "qdrant-dataexchange-policy",
  "assetsSelector": [{
    "operandLeft": "https://w3id.org/edc/v0.0.1/ns/id",
    "operator": "=",
    "operandRight": $asset
  }]
}')"
status="$(curl -s -o /dev/null -w '%{http_code}' -X POST \
    "$PROVIDER_MGMT_URL/management/v3/contractdefinitions" \
    -H 'Content-Type: application/json' -H "X-Api-Key: $EDC_API_KEY" -d "$contract_definition")"
case "$status" in 200|204|409) ok 'Qdrant contract definition' ;; *) fail "contract definition returned HTTP $status" ;; esac

onboard() {
    local label="$1" name="$2" bpn="$3" did="$4" dsp="$5" credentials="$6" gateway="$7"
    local body response registration_token status onboarded attempt
    body="$(jq -n --arg name "$name" --arg bpn "$bpn" --arg did "$did" --arg dsp "$dsp" --arg credentials "$credentials" '{
      legalName: $name, legalForm: "GmbH", registeredAddress: "Local Bootstrap Address", country: "DE",
      taxId: "", commercialRegisterNumber: "", website: "", contactEmail: ($bpn + "@local.test"),
      bpn: $bpn, did: $did, dspEndpoint: $dsp,
      identityHubCredentialServiceEndpoint: $credentials, requestedRole: "participant"
    }')"
    response="$(curl -sfS -X POST "$OPERATOR_CONSOLE_API_URL/admin/participants" \
        -H 'Content-Type: application/json' -d "$body")"
    registration_token="$(printf '%s' "$response" | jq -r '.registrationToken // empty')"
    [ -n "$registration_token" ] || fail "$label registration token missing"
    status="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$gateway/api/onboarding/attach" \
        -H 'Content-Type: application/json' -d "$(jq -n --arg token "$registration_token" '{registrationToken:$token}')")"
    [ "$status" = 200 ] || fail "$label invite attachment returned HTTP $status"
    attempt=0
    while [ "$attempt" -lt 30 ]; do
        onboarded="$(curl -sfS "$gateway/api/onboarding/state" | jq -r '.onboarded // false')"
        if [ "$onboarded" = true ]; then
            ok "$label onboarding"
            return
        fi
        attempt=$((attempt + 1))
        sleep 3
    done
    fail "$label onboarding timed out"
}

step 'Onboarding provider and consumer'
onboard provider 'Qdrant Provider' "$BPN_PROVIDER" "$DID_PROVIDER" "$PROVIDER_DSP_URL" "$PROVIDER_CREDENTIALS_URL" "$PROVIDER_ONBOARDING_URL"
onboard consumer 'Qdrant Consumer' "$BPN_CONSUMER" "$DID_CONSUMER" "$CONSUMER_DSP_URL" "$CONSUMER_CREDENTIALS_URL" "$CONSUMER_ONBOARDING_URL"

directory="$(curl -sfS "$OPERATOR_DIRECTORY_URL")"
printf '%s' "$directory" | jq -e --arg provider "$BPN_PROVIDER" --arg consumer "$BPN_CONSUMER" \
    '([.participants[].bpn] | sort) == ([$provider, $consumer] | sort)' >/dev/null \
    || fail 'operator directory does not contain both participants'
ok 'operator directory contains provider and consumer'

printf '\nBootstrap complete.\n'
