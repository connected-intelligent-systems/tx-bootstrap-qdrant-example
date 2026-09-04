# Database provisioning helpers

These scripts are the only small part of the tx-bootstrap deployment copied
into this example. The PostgreSQL containers mount them read-only to create the
operator, provider, and consumer databases and roles.

Developers do not need to run them directly. `make up` invokes the corresponding
one-shot Compose services automatically.
