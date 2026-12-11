# Backend

This is a server application which allows to save loyalty cards in a database.

## Getting started

### Production

This server expects to be served behind a reverse proxy like traefik which handles TLS termination. Authentication is
handled by the server itself, see [Authentication](#authentication).

Create a config file (eg: `cardabase_api_secrets.json`) on the server:

```json
{
  "db": {
    "connectionString": "user=postgres password=PLEASE_REPLACE_THIS_WITH_SOMETHING_SECURE host=db port=5432 dbname=postgres sslmode=require"
  },
  "http": {
    "port": 5054
  },
  "auth": {
    "issuer": "https://my-instance.zitadel.cloud",
    "audiences": [ "123456789@cardabase" ],
    "clientId": "123456789@cardabase",
    "clientSecret": "PLEASE_REPLACE_THIS_WITH_SOMETHING_SECURE"
  }
}
```

> Note: `http.port` is optional and defaults to 5054. The config file itself is optional too — every key can also be
> set through an environment variable, see [Configuration](#configuration).

The image is built `FROM scratch` and contains no config file of its own, so the path to the config has to be passed to
the container. The compose file below does that through `command`.

Create a database-password file (eg: `db_password.txt`) on the server:

```
PLEASE_REPLACE_THIS_WITH_SOMETHING_SECURE
```

Run the following docker compose-file (with the correct paths to the secrets files).

> Warning: the docker container is not yet published so command below will
> not work

```yaml
services:
  cardabase:
    restart: 'always'
    image: cardabase-backend:latest
    depends_on:
      db:
        condition: service_healthy
    command: [ "-config", "/run/secrets/cardabase_api_secrets" ]
    ports:
      - "5054:5054"
    secrets:
      - cardabase_api_secrets
    security_opt:
      - no-new-privileges:true
    cap_drop:
      - ALL
    read_only: true
    deploy:
      resources:
        limits:
          pids: 99

  db:
    restart: 'always'
    image: postgres:latest
    environment:
      PGUSER: postgres
      POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      PGDATA: /data/postgres
    secrets:
      - db_password
    volumes:
      - /docker-volumes/db/data:/data/postgres
    expose:
      - "5432"
    healthcheck:
      test: [ "CMD", "pg_isready", "-d", "postgres", "-U", "postgres" ]
      interval: '10s'
      timeout: '30s'
      retries: 5
      start_period: '20s'

secrets:
  cardabase_api_secrets:
    file: cardabase_api_secrets.json
  db_password:
    file: db_password.txt
```

## Configuration

The configuration is read with [viper](https://github.com/spf13/viper), so the file is only one of the sources. Values
are taken from, in decreasing order of precedence:

1. **`<VARIABLE>_FILE` environment variables** — the value is read from the file the variable points at.
2. **Environment variables** (see the table below).
3. **The configuration file**: the path given with `-config`, or otherwise a `config.<ext>` (`json`, `yaml`, `toml`,
   ...) in the working directory or in `/etc/cardabase`. Without `-config` a missing file is fine — the server can be
   configured through the environment alone. With `-config` the file has to exist.
4. **The defaults** built into the server (`http.port` = 5054, `auth.signingAlgorithms` = `["RS256"]`).

| Environment variable                 | Config key               |
|--------------------------------------|--------------------------|
| `CARDABASE_DB_CONNECTION_STRING`     | `db.connectionString`    |
| `CARDABASE_HTTP_PORT`                | `http.port`              |
| `CARDABASE_AUTH_DISABLED`            | `auth.disabled`          |
| `CARDABASE_AUTH_ISSUER`              | `auth.issuer`            |
| `CARDABASE_AUTH_AUDIENCES`           | `auth.audiences`         |
| `CARDABASE_AUTH_SIGNING_ALGORITHMS`  | `auth.signingAlgorithms` |
| `CARDABASE_AUTH_CLIENT_ID`           | `auth.clientId`          |
| `CARDABASE_AUTH_CLIENT_SECRET`       | `auth.clientSecret`      |

The list-valued ones (`audiences`, `signingAlgorithms`) take a comma-separated value, e.g.
`CARDABASE_AUTH_AUDIENCES=123456789@cardabase,987654321@cardabase`.

Mixing sources is allowed and is the point: keeping the connection-string and the client-secret out of the config file
while the rest of it stays readable means no secret has to be written into a file which gets copied around.

### Secrets from files

Every variable in the table also exists with a `_FILE` suffix, which points at a file holding the value instead of
carrying the value itself — the convention the postgres and traefik images use. That is what a docker or kubernetes
secret looks like from inside the container, and it keeps the secret out of the process environment, where anything
which can read `/proc` or run `docker inspect` would find it:

```yaml
services:
  cardabase:
    image: cardabase-backend:latest
    environment:
      CARDABASE_AUTH_ISSUER: 'https://my-instance.zitadel.cloud'
      CARDABASE_AUTH_AUDIENCES: '123456789@cardabase'
      CARDABASE_AUTH_CLIENT_ID: '123456789@cardabase'
      CARDABASE_AUTH_CLIENT_SECRET_FILE: /run/secrets/client_secret
      CARDABASE_DB_CONNECTION_STRING_FILE: /run/secrets/db_connection_string
    secrets:
      - client_secret
      - db_connection_string

secrets:
  client_secret:
    file: client_secret.txt
  db_connection_string:
    file: db_connection_string.txt
```

Surrounding whitespace is trimmed, so the trailing newline every editor adds does not end up in the secret. A `_FILE`
variable which points at a file that cannot be read, or at an empty one, stops the server instead of letting it start
with a half-configured secret.

## Authentication

Every route except `/healthz` requires an openid-connect access token, passed as a bearer token:

```
Authorization: Bearer <access-token>
```

Both kinds of access token are accepted, and which one arrives is decided by the identity provider rather than by the
client:

- **JWT** tokens are verified locally against the public keys of the provider, which are fetched from its discovery
  document at startup and refreshed automatically. No network call is made per request.
- **Opaque** tokens are introspected at the provider (RFC 7662) on every request. This needs `auth.clientId` and
  `auth.clientSecret`; without them opaque tokens are rejected. Note that this is one round-trip to the provider per
  request — prefer configuring the provider to issue JWT access tokens where possible. In Zitadel that is the
  *Token Type* setting of the application.

A token is accepted when its signature, issuer and expiry check out, its `aud` contains one of the configured
`audiences`.

The cards are **shared by everyone who can sign in**: a server holds one collection, e.g. that of a family, and every
user sees, changes and deletes the same cards. Who that is, is decided at the provider: whoever can get a token with
one of the `audiences`. In Zitadel, turn on *Check authorization on Authentication* for the project, and grant it
only to the people who share the cards.

### Signing in from the app

The server knows nothing about the app: it only checks the tokens it gets. The user enters three things in the app
when adding a server: the url of the server, the `issuer` of the provider and the client id of the app at that
provider. The app then signs in at the provider with the authorization code flow and PKCE (RFC 8252), in the browser
of the phone, and sends the access token it gets to the server.

So the provider needs a client for the app:

- **A public (native) client** without a secret, using the authorization code flow with PKCE. In Zitadel that is an
  application of type *Native* with authentication method *PKCE*.
- **Redirect uris**: `com.georgeyt9769.cardabase:/oauth2redirect`, and for debug builds of the app
  `com.georgeyt9769.cardabase.debug:/oauth2redirect`. Custom schemes like these are what native apps redirect to;
  Zitadel only accepts them with *development mode* off when the application type is *Native*.
- **Refresh tokens**, so the app keeps syncing without asking the user to sign in every hour. The app asks for them
  with the `offline_access` scope; in Zitadel the *Refresh Token* grant type has to be enabled on the application.
- **An access token the server accepts**: a JWT whose `aud` contains one of the `audiences`. In Zitadel, put the app
  in the same project as this server and use the id of that project as audience.

### Configuration

| Field               | Required | Meaning                                                                                    |
|---------------------|----------|--------------------------------------------------------------------------------------------|
| `issuer`            | yes      | Base url of the provider, the one serving `/.well-known/openid-configuration`.              |
| `audiences`         | yes      | Audiences this server accepts. Keeps tokens issued for other applications out.              |
| `clientID`          | no       | Credentials this server introspects with. Only needed for opaque tokens; both or neither.   |
| `clientSecret`      | no       | See `clientID`.                                                                             |
| `signingAlgorithms` | no       | Algorithms a JWT may be signed with. Defaults to `["RS256"]`.                               |
| `disabled`          | no       | Turns validation off entirely. **Development only** — it leaves the api open to everyone.   |

The discovery document is fetched at startup, so a wrong `issuer` (or an unreachable provider) stops the server from
starting instead of failing every request later on. Docker restarts the container until the provider answers.

### Responses

| Status | When                                                                                  |
|--------|---------------------------------------------------------------------------------------|
| `401`  | No token, a malformed `Authorization` header, or a token which is expired, signed by someone else, revoked, or issued for another audience. |
| `500`  | The provider could not be reached to introspect the token. The token itself may be fine. |

### Development

#### Tools

- Go sdk to compile the application (https://go.dev/doc/install)
- Docker and docker compose to start the database (https://docs.docker.com/get-started/get-docker/)
- Curl to make requests.

#### Start the server

1. Start the service dependencies: run `docker compose up -d` inside the backend directory.
2. Start the backend: run `go run .` inside the backend directory.

The `config.json` in this directory points at a placeholder issuer: fill in the `issuer` and `audiences` of a
real provider before starting the server, which fetches the discovery document of the issuer at
startup.

#### Make requests

Without a token:

- Is the server up: `curl http://localhost:5054/healthz`

The cards take an access token, and a uuid as id:

```shell
ID=$(uuidgen)
AUTH="Authorization: Bearer $TOKEN"

# save (add or replace) a card
curl -H "$AUTH" -H 'Content-Type: application/json' -X PUT -d '{ "name": "test shop", "barcode": { "data": "123", "type": "CodeEAN13" } }' "http://localhost:5054/cards/$ID"
# get it
curl -H "$AUTH" "http://localhost:5054/cards/$ID"
# delete it
curl -H "$AUTH" -X DELETE "http://localhost:5054/cards/$ID"
# what changed: everything, or since a moment (pass the `cursor` of the previous answer)
curl -H "$AUTH" http://localhost:5054/cards
curl -H "$AUTH" "http://localhost:5054/cards?Changes-Since=2026-01-01T00:00:00Z"
```

`GET /cards` is what the app syncs with: it lists the changes, oldest first, deletions included (a deleted card stays
behind as `{ "deleted": true }` without its data, so the other devices hear about it). The
`cursor` it returns lies a few seconds before the moment of listing, so a save which was still being committed is not
skipped; the changes in that overlap come back twice, which the app takes in without effect.

#### Run the tests

`go test ./...` inside the backend directory. Nothing has to be started first and no docker is involved.

The end-to-end tests in `test/e2e` are the interesting part. They call `server.Start`, the same entrypoint `main` uses,
and then drive the running server through the client [ogen](https://github.com/ogen-go/ogen) generates from
`openapi.yaml` -- so what the tests can ask for is exactly what the api promised, and a request which no longer matches
the document stops compiling. Around it they start:

- **a postgres**, a real one which [embedded-postgres](https://github.com/fergusstrange/embedded-postgres) downloads
  and caches on the first run. The server runs its own migrations against it while starting, so the migrations are
  tested too.
- **an identity provider**, small but real: it serves a discovery document, the keys to verify JWTs with, and an
  introspection endpoint. Which means jwt verification, introspection of opaque tokens, expiry, audience and
  signature checks all run against the code that does it in production.

Both listen on a free port picked by the kernel, so a test run does not care what is already running on the machine.

Every one of them runs in parallel: they share one server and one database, and stay out of each other's way by
addressing their own cards by uuid and never asserting on anything they did not write themselves. Nothing truncates a
table, and a test which needs the provider to misbehave asks for a token which misbehaves rather than switching the
provider over for everybody.

The tests of `internal/config` are the exception -- they set environment variables and change the working directory,
which are process-wide, so Go forbids running them in parallel. They are fast and packages still run next to each
other.

The whole suite takes a few seconds. `go test ./test/e2e/ -run TestJwtTokens -v` narrows it down while working on
authentication, and `go test ./... -race -count=5` is a decent soak.
