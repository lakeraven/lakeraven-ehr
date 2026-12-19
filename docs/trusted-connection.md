# Trusted connection (ONC §170.315(d)(9))

## Requirement

Every endpoint that carries PHI is served over TLS 1.2 or later only.
TLS 1.0, TLS 1.1 and SSL are disabled.
TLS terminates at the load balancer in front of the app.

The endpoint families are:

- the EHR UI under `/lakeraven-ehr/`, including sign-in at `/lakeraven-ehr/login`;
- the FHIR API at the engine root, e.g. the capability statement `/lakeraven-ehr/metadata` and resources such as `/lakeraven-ehr/Patient`;
- bulk export kickoff, status and download under `/lakeraven-ehr/exports`.

Only `/up` is exempt from the http to https redirect. It is the health check and carries no PHI.

## What the app enforces

- `config.force_ssl`: cleartext requests are redirected to https, cookies are marked secure, and every https response sends HSTS (`Strict-Transport-Security`).
- `config.assume_ssl`: behind the terminating load balancer, the app treats requests as https.
- Bulk export manifest download URLs are always https while TLS is forced, however the status request arrived.
- `bin/rails lakeraven_ehr:trusted_connection:check` reads the running config and exits non-zero on any finding. It does not touch the database.

The check's findings:

| Finding | Meaning |
|---|---|
| `force_ssl_off` | `config.force_ssl` is not exactly `true` |
| `hsts_disabled` | HSTS is off, or its `expires` is under one year |
| `redirect_disabled` | The http to https redirect is turned off (or is not a hash) |
| `cleartext_path_exempt` | The redirect `exclude` exempts a UI, FHIR or bulk export path, or raised when probed |
| `ssl_options_invalid` | `config.ssl_options` is neither empty nor a hash |

On success it prints `trusted connection: ok`.

An instance run with `RAILS_FORCE_SSL=false` serves plain HTTP.
It cannot be attested for (d)(9), and the check fails on it by design.

## Deployment checklist

Run each step in the deployed environment. `ehr.example.org` stands for the instance's hostname.

1. Run the check:

   ```sh
   bin/rails lakeraven_ehr:trusted_connection:check
   ```

2. Verify the certificate chain.
   Save the certificates printed by `-showcerts`: the first is the leaf (`leaf.pem`), the rest are the chain (`chain.pem`).

   ```sh
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -showcerts </dev/null
   openssl verify -untrusted chain.pem leaf.pem
   ```

3. Verify TLS 1.1 is refused and TLS 1.2 and 1.3 are accepted:

   ```sh
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_1 </dev/null
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_2 </dev/null
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_3 </dev/null
   ```

4. Verify the HSTS header on an https response:

   ```sh
   curl -sI https://ehr.example.org/lakeraven-ehr/login
   ```

5. Verify cleartext http to each endpoint family redirects (301 or 308) to https and serves no body:

   ```sh
   curl -si http://ehr.example.org/lakeraven-ehr/login
   curl -si http://ehr.example.org/lakeraven-ehr/metadata
   curl -si http://ehr.example.org/lakeraven-ehr/Patient/1
   curl -si http://ehr.example.org/lakeraven-ehr/exports
   curl -si http://ehr.example.org/lakeraven-ehr/exports/<id>/files/<name>
   ```

6. Verify the load balancer listener and security policy allow no plain-HTTP backend path that bypasses the app.

## Evidence

Capture for the ACB/ATL attestation:

- the check task's output;
- the openssl and curl transcripts from the checklist;
- the load balancer TLS policy name, or an export of its config;
- the date and the environment name.

```text
Criterion:          170.315(d)(9) trusted connection
Environment:        <environment name>
Hostname:           <ehr.example.org>
Date:               <YYYY-MM-DD>
Release:            <image tag>
Check task output:  <paste>
Certificate chain:  <openssl s_client / openssl verify transcript>
TLS 1.1 refused:    <transcript>
TLS 1.2 accepted:   <transcript>
TLS 1.3 accepted:   <transcript>
HSTS header:        <curl -sI transcript>
http redirects:     <curl transcripts, one per endpoint family>
LB TLS policy:      <policy name or config export>
Captured by:        <name>
```

## Hosting

Production hosting and CSP selection are out of scope here and tracked separately.
Link the chosen target from this page once it is chosen.
