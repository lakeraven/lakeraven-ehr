# Trusted connection (ONC §170.315(d)(9))

## Requirement

Every endpoint that carries PHI is served over TLS 1.2 or later only.
TLS 1.0, TLS 1.1 and SSL are disabled.
TLS terminates at the load balancer in front of the app.

The endpoint families are:

- the EHR UI under `/lakeraven-ehr/`, including sign-in at `/lakeraven-ehr/login`;
- the FHIR API at the engine root, e.g. the capability statement `/lakeraven-ehr/metadata` and resources such as `/lakeraven-ehr/Patient`;
- the SMART on FHIR OAuth endpoints `/lakeraven-ehr/oauth/authorize` and `/lakeraven-ehr/oauth/token`;
- bulk export kickoff, status and download under `/lakeraven-ehr/exports`.

The engine does not set the http to https redirect exclude; the host app does.
A host that needs one must use the engine's `Lakeraven::EHR::TrustedConnection::HEALTH_CHECK_EXCLUDE`, which exempts only `/up`, the health check, which carries no PHI (as the dummy app's `config/environments/production.rb` does):

```ruby
config.ssl_options = { redirect: { exclude: Lakeraven::EHR::TrustedConnection::HEALTH_CHECK_EXCLUDE } }
```

The check task reports any other exclude, whatever it does, because an exclude is code the check cannot bound.
A host-written lambda that also tests for `/up` is reported too: the check accepts the engine's constant itself, not an equivalent.

## What the app enforces

- `config.force_ssl`: `ActionDispatch::SSL` marks cookies secure, sends HSTS (`Strict-Transport-Security`) on every https response, and redirects requests it sees as cleartext to https.
- `config.assume_ssl`: in the documented load-balancer deployment this is on. The app then treats every request as https and never redirects, so the load balancer is the control that refuses cleartext.
  The app cannot verify that, so the check task prints `cleartext_refusal_at_load_balancer` on success, and checklist step 5 is the required evidence for it.
- Bulk export manifest URLs (the `request` URL and the download URLs) are built at kickoff; https while TLS is forced, however the request arrived.
- `bin/rails lakeraven_ehr:trusted_connection:check` (the task as named in the host app) reads the booted config and middleware stack and exits non-zero on any finding. It does not touch the database.

The task boots its own process, so it checks only the config that process sees.
Run it with the same environment as the server: the same image and the same `-e` variables (for example `RAILS_FORCE_SSL`).

The check's findings:

| Finding | Meaning |
|---|---|
| `force_ssl_off` | `config.force_ssl` is not exactly `true` |
| `ssl_middleware_missing` | `force_ssl` is on but `ActionDispatch::SSL` is not in the running middleware stack |
| `hsts_disabled` | HSTS is off, or its `expires` is under 365 days |
| `hsts_overridden` | `config.action_dispatch.default_headers` sets a `Strict-Transport-Security` header (in any case), which replaces the app's HSTS |
| `secure_cookies_off` | `ssl_options` sets `secure_cookies` to false, so cookies are not marked secure |
| `redirect_disabled` | The http to https redirect is turned off (`nil`, `false`, or not a hash) |
| `cleartext_path_exempt` | The redirect `exclude` is set to anything other than `HEALTH_CHECK_EXCLUDE` |
| `ssl_options_invalid` | `config.ssl_options` is neither empty nor a hash |
| `config_unreadable` | The config could not be read (a missing or raising accessor); the check fails closed |
| `cleartext_refusal_at_load_balancer` | Not a failure: an obligation printed on success while `assume_ssl` is on (any truthy value) or `ActionDispatch::AssumeSSL` is in the middleware stack. The load balancer must redirect or refuse plain HTTP; attach checklist step 5 as evidence |

On success it prints `trusted connection: ok`, then one line per obligation.

An instance run with `RAILS_FORCE_SSL=false` serves plain HTTP.
It cannot be attested for (d)(9), and the check fails on it by design.

## Deployment checklist

Run each step against the deployed environment. `ehr.example.org` stands for the instance's hostname.

1. Run the check in the server's image with the server's environment variables:

   ```sh
   bin/rails lakeraven_ehr:trusted_connection:check
   ```

2. Verify the certificate chain.
   Save the certificates printed by `-showcerts`: the first is the leaf (`leaf.pem`), the rest are the chain (`chain.pem`).

   ```sh
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -showcerts </dev/null
   openssl verify -untrusted chain.pem leaf.pem
   ```

3. Verify TLS 1.0 and TLS 1.1 are refused, TLS 1.2 is accepted, and TLS 1.3 is accepted if the policy offers it.
   OpenSSL 3 clients refuse TLS 1.0 and 1.1 themselves at the default security level, so lower the client's level for those attempts.
   A handshake failure from the server is then the evidence.

   ```sh
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1 -cipher 'DEFAULT:@SECLEVEL=0' </dev/null
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0' </dev/null
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_2 </dev/null
   openssl s_client -connect ehr.example.org:443 -servername ehr.example.org -tls1_3 </dev/null
   ```

   A scanner is an alternative, for example `nmap --script ssl-enum-ciphers -p 443 ehr.example.org`.

4. Verify the HSTS header on an https response:

   ```sh
   curl -sI https://ehr.example.org/lakeraven-ehr/login
   ```

5. Verify cleartext http to each endpoint family returns a redirect (301 or 308) to https (or is refused) and no PHI.
   With `assume_ssl` on, the load balancer does this, not the app; this transcript is the evidence for `cleartext_refusal_at_load_balancer`.

   ```sh
   curl -si http://ehr.example.org/lakeraven-ehr/login
   curl -si http://ehr.example.org/lakeraven-ehr/metadata
   curl -si http://ehr.example.org/lakeraven-ehr/Patient/1
   curl -si http://ehr.example.org/lakeraven-ehr/oauth/authorize
   curl -si -X POST http://ehr.example.org/lakeraven-ehr/oauth/token
   curl -si -X POST http://ehr.example.org/lakeraven-ehr/exports
   curl -si http://ehr.example.org/lakeraven-ehr/exports/<id>/files/<name>
   ```

6. Verify the load balancer listener and security policy allow no plain-HTTP backend path that bypasses the app.

## Evidence

Capture for the ACB/ATL attestation:

- the check task's output, including the `cleartext_refusal_at_load_balancer` line;
- the openssl (or scanner) and curl transcripts from the checklist;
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
TLS 1.0 refused:    <transcript>
TLS 1.1 refused:    <transcript>
TLS 1.2 accepted:   <transcript>
TLS 1.3 accepted:   <transcript, if the policy offers TLS 1.3>
HSTS header:        <curl -sI transcript>
http refused:       <curl transcripts, one per endpoint family>
LB TLS policy:      <policy name or config export>
Captured by:        <name>
```

## Hosting

Production hosting and CSP selection are out of scope here and tracked separately.
Link the chosen target from this page once it is chosen.
