# OpenSeek connectors

Desktop and Cloud use this native MoonBit service to discover MCP connectors and manage user-initiated OAuth login. Construct one `Service` per credential owner, pass its bundled skills directory and attach it to a host task group before connecting. The host can supply a skills override directory and a browser authorization callback. Device-code login runs in the service.

Use `list` for connector status and `action` for `connect`, `poll`, `cancel` and `disconnect`. Send the returned attempt ID when polling or cancelling a login. The service stores grants through OpenSeek's OAuth API using the host process's credential directory. The `types` package owns the shared JSON request and reply types.
