# Lakeraven::Ehr
A web front end for RPMS.
RPMS stays the system of record: this engine reads and writes through its RPC brokers and keeps no clinical data of its own.

## Usage
App developers: the [FHIR API guide](docs/fhir-api.md) covers endpoints, app registration and search.

## Development

Rails runs on your machine; RPMS runs in Docker, from a pinned [openrpms](https://github.com/lakeraven/openrpms) release (`compose.yml`).
You need Ruby 4.0 (the version in `.ruby-version`), Docker and PostgreSQL.

Once, log in to the private image registry:

```bash
$ gh auth refresh -s read:packages
$ gh auth token | docker login ghcr.io -u <your GitHub user> --password-stdin
```

Then:

```bash
$ docker compose up -d        # RPMS; the first pull is about 6.5 GB
$ cd test/dummy
$ bin/setup                   # gems, database, Tailwind build; then starts bin/dev
```

`bin/dev` runs the Rails server and the Tailwind watcher.
Sign in at http://localhost:3000/lakeraven-ehr/login as `SYS123` / `RPMS.000`, the image's development operator.
`bin/rails lakeraven_ehr:consent_templates:install` installs the synthetic in-clinic consent templates the tablet handover needs.

- **No PostgreSQL on your machine:** `docker compose --profile postgres up -d`, then `export PGHOST=127.0.0.1 PGUSER=postgres PGPASSWORD=postgres` before `bin/setup`. To use another password, set `POSTGRES_PASSWORD` before the first start and export the same value as `PGPASSWORD`.
- **Start RPMS over**, or move to a new release after `RPMS_TAG` changes in `compose.yml`: remove the RPMS container and its volume only, so the database stays.

  ```bash
  $ docker compose rm --stop --force rpms
  $ docker volume rm "${COMPOSE_PROJECT_NAME:-lakeraven-ehr}_rpms-data"
  $ docker compose up -d rpms
  ```
- **Apple Silicon:** a release tag names an arm64 image only when one was gated for it (openrpms#802); otherwise Docker runs the amd64 image under emulation, which works but is slower. `docker manifest inspect ghcr.io/lakeraven/openrpms:$RPMS_TAG` lists the platforms a tag carries.

## RPMS backend

The app needs an RPMS broker to sign in and to read or write anything.
The host app names it in `config/rpms.yml`, one block per environment, the way `config/database.yml` names a database:

```yaml
default: &default
  broker: "<%= ENV.fetch("VISTA_BROKER", "cia") %>"  # cia (RPMS CIA broker) or xwb (stock VistA XWB)
  host: "<%= ENV["VISTA_RPC_HOST"] %>"
  port: <%= ENV.fetch("VISTA_RPC_PORT", 9100) %>

development:
  <<: *default
  host: "<%= ENV.fetch("VISTA_RPC_HOST", "127.0.0.1") %>"

production:
  <<: *default
```

The engine reads it with `config_for(:rpms)` at boot; the dummy app's copy is `test/dummy/config/rpms.yml`.
Each value can come from the environment (`VISTA_BROKER`, `VISTA_RPC_HOST`, `VISTA_RPC_PORT`), so a container or a stack sets them there.
With no host named, the app boots and logs `No RPMS backend configured`, and sign-in fails.
A host app may instead set `RpmsRpc.configure { |c| c.client = ... }` in an initializer; the engine leaves a configured client alone.

Each signed-in user gets an RPMS connection of their own, opened at sign-in and closed when their session ends, so RPMS runs every request as that user (ADR 0011).
`max_sessions` in `config/rpms.yml` caps how many users one app process holds at once (default 64); each is an M job on the RPMS host.
At capacity, sign-in is refused; no one already signed in is signed out to make room.
The connections live in the process's memory, so run one app process per instance (threads are fine): with more than one Puma worker (`WEB_CONCURRENCY`), the app refuses to boot.

**Local: an openrpms release in Docker.**
`docker compose up -d` runs one ("Development", above); development's defaults point at it.

**A deployed stack.**
Forward the stack's broker port to your machine (cloud-rpms runs its stacks behind SSM) and point `VISTA_RPC_HOST` and `VISTA_RPC_PORT` at the forwarded port.
A YottaDB stack serves CIA on 9100; an IRIS stack serves XWB on 9100 and CIA on 9200.
No UCI (namespace) setting is needed on either: the CIA client asks for the broker's own namespace.
`RPMS_UCI` overrides that, only to run in another namespace.

**Tests need no backend.**
`bin/rails test` and `bundle exec cucumber` run on the engine's own stand-in for RPMS, `test/support/rpms_stand_in.rb`: a test states what a gateway's read returns, and a pass proves the engine's logic.
What RPMS answers is proven by the `@live` Cucumber profile against the RPMS image.
`test/system/live` signs in against a real broker and skips unless `LIVE_RPMS=1`; its header says how to run it.

### CCD availability

`PatientDataService#ccds` calls the pinned `RpmsRpc::Phr.for_patient` API with `start_date:` and `end_date:`.
It returns the API's document array, including an empty array after a successful empty read.
An RPMS M error, such as a build without VistA Imaging, returns `nil` to mean unavailable; other errors still propagate.
The existing PHR availability guard is unchanged: it currently defaults to false, returns `[]`, and makes no CCD request.

For an authorized HTML chart with `DocumentReference` read scope, a `nil` result shows “CCD documents are not available on this system.”
This status read happens after the chart's egress filter succeeds and does not display CCD contents, titles, counts, or links.
FHIR chart requests do not make this additional read.

## Installation
Add this line to your application's Gemfile:

```ruby
gem "lakeraven-ehr"
```

And then execute:
```bash
$ bundle
```

Or install it yourself as:
```bash
$ gem install lakeraven-ehr
```

### Styles

Engine pages are styled with Tailwind CSS v4 and link the host's Tailwind build (`tailwind.css`).
The engine ships no build of its own.
The host needs `tailwindcss-rails` (4.x) and includes the engine in its build:

```bash
$ bin/rails tailwindcss:engines
```

Then add this line to the host's `app/assets/tailwind/application.css`:

```css
@import "../builds/tailwind/lakeraven_ehr";
```

The engine's styles cannot restyle the host's own pages.
They define no theme, and every element default is scoped to `.lr-ehr`, the class the engine layout puts on `<body>`.

## Disclosure surfaces

Every disclosure surface is closed until the host opens it by name (#968):

```ruby
config.x.lakeraven_ehr.open_disclosure_surfaces = %i[bulk_export]
```

The names are `fhir_api`, `bulk_export` and `ccda`.
The setting fails closed: only an Array opens anything, and only its entries that spell a name exactly.
A bare name, `true`, a Hash or an unknown name opens nothing.
A closed surface answers a bare 404 before authentication, audit or the action runs.
`bulk_export` gates `/exports` and its files.
`fhir_api` gates the FHIR resource routes, `Measure/$import`, and any `Authorization: Bearer` request to a SMART-authenticated controller (the chart included) unless that controller names its own surface for bearer clients, as `/exports` (`bulk_export`) and `/transitions_of_care` (`ccda`) do; a browser session without a bearer header is untouched.
The chart's FHIR form (`.json`, `?_format=json`, `Accept: application/fhir+json`) is `fhir_api` even for a browser session; the HTML chart offers "View as FHIR" only while `fhir_api` is open.
`fhir_api` also gates SMART App Launch: `smart/launch`, `oauth/authorize*` and the authorization-code `oauth/token`. The backend services (client_credentials) token stays open for bulk export.
`ccda` gates `/transitions_of_care` and `/ccda_imports` (#969).
`/ccda_imports` also needs `fhir_api`, as inbound C-CDA drops Part 2 labels today.
`/metadata` and SMART discovery stay open.

## Appointment reminders

Set `reminder_delivery`, `reminder_preference_source`, and `reminder_sites`. Each site names four keys:

```ruby
Lakeraven::EHR.configure do |config|
  config.reminder_sites = {
    "EXAMPLE CLINIC" => {
      name: "Example Clinic",
      phone: "505-555-0100",
      lead_hours: 24,
      resource_ids: [ 101 ]
    }
  }
  config.reminder_delivery = HostReminderAdapter.new
  config.reminder_preference_source = HostReminderPreferences.new
end
```

The job needs an authenticated RPMS connection for a named service account (ADR 0011 section 6, ADR 0013 decision 4). The engine does not sign one on yet.

The host runs it hourly per site as:

```ruby
RpmsRpc.with_client(service_account_client) { Lakeraven::EHR::AppointmentReminderJob.perform_now("site id") }
```

Use `perform_now`, because a queued job runs outside the scope. Never set a global `RpmsRpc.configure` client for this; it turns off per-user connections. Without a connection the run sends nothing and logs.

A reminder is attempted at most once per appointment time: a failed, refused or interrupted delivery is not retried. Each attempt writes an "attempt" row. After each attempt a "result" row (sent, failed or refused) is written, including when the adapter raises, unless the run is interrupted. Only `ReminderDelivery::FakeAdapter` ships.

## Contributing
Contribution directions go here.

## License
The gem is available as open source under the terms of the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0). See `LICENSE` and `NOTICE`.
