# Database provisioning helpers

These scripts come from [tx-bootstrap v0.7.0](https://github.com/connected-intelligent-systems/tx-bootstrap/tree/v0.7.0/deploy/database).
The provisioners mount them read-only and create the PostgreSQL roles and
databases for the operator, provider and consumer during `docker compose up`.
