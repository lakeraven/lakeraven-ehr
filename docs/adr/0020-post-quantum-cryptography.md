# ADR 0020: Key exchange goes post-quantum first, signatures follow through one algorithm registry

**Status:** Proposed
**Date:** 2026-12-11
**Decides:** which cryptography in and around this engine must become quantum-resistant, in what order, at what strength, and how the engine stays able to change algorithms
**Builds on:** ADR 0011 (a broker session is the only way to RPMS), ADR 0012 (every request carries identity and scope), design principle 2 (a failure is never an answer)
**Issues:** #1326 (epic), #1327 to #1333, rpms-rpc#1067

## Context

A large enough quantum computer breaks RSA and elliptic-curve cryptography: Shor's algorithm recovers private keys and shared secrets. Symmetric ciphers and hashes are only weakened (Grover's algorithm halves their effective strength), so AES-256 and SHA-256 or larger stay adequate.

There are two threats, on two clocks:
- **Harvest now, decrypt later.** Someone who records encrypted traffic today can decrypt it once the machine exists. A patient record stays sensitive for the patient's life, so every link that carries PHI or sign-on secrets is already exposed if its key exchange is classical. This clock has started.
- **Forgery.** A classical signature can only be forged after the machine exists. Nothing recorded today helps an attacker forge one, so signatures can move later, as long as the engine can swap them in without a rewrite.

The standards that apply:
- **FIPS 203, 204, 205** (August 2024) standardise ML-KEM (key encapsulation), ML-DSA (lattice signatures) and SLH-DSA (hash-based signatures).
- **NIST IR 8547** (final, October 2026) deprecates quantum-vulnerable public-key algorithms after 2030 and disallows them after 2035, at every key size. It accepts hybrid key establishment (classical plus ML-KEM) and recommends ML-KEM-768 as the default parameter set.
- **NSA CNSA 2.0** sets ML-KEM-1024, ML-DSA-87, AES-256 and SHA-384 for National Security Systems. Web servers and cloud services should support and prefer it now and use it exclusively by 2033. NSA's December 2026 advisory tells owners and vendors to accelerate the transition now:
  - inventory cryptographic dependencies;
  - plan the modernisation;
  - build in cryptographic agility;
  - check vendors' readiness.
  This engine is not a National Security System. We use CNSA 2.0 as the strength bar where we control both ends of a link, not as a compliance claim.
- **RFC 9964** (May 2026) defines ML-DSA for JOSE and COSE, so a JWT can carry an ML-DSA signature.
- **OpenSSL 3.5** ships ML-KEM, ML-DSA and SLH-DSA, and offers the hybrid TLS groups `X25519MLKEM768`, `SecP256r1MLKEM768` and `SecP384r1MLKEM1024`. Current browsers offer `X25519MLKEM768` by default.

### Inventory

What the engine and its deployment use today, and whether a quantum computer breaks it:

| Use | Where | Primitive | Quantum | Who chooses |
|---|---|---|---|---|
| Browser to the engine | load balancer or reverse proxy in front of the host | TLS, key exchange per the terminator's policy | **vulnerable** unless a hybrid group is negotiated | deployment |
| Terminator to the engine (Puma) | from the load balancer or proxy to the container's port 3000 (`docs/deploy_container.md`) | plain HTTP by default; carries PHI and sign-on traffic | **exposed in the clear** unless it stays on loopback or a private network, or is re-encrypted | deployment |
| Engine to PostgreSQL | `DATABASE_URL` with `sslmode=require` | TLS via libpq and the image's OpenSSL | **vulnerable** unless a hybrid group is actually negotiated; OpenSSL 3.5 at both ends makes that possible but does not prove it | deployment and image |
| Engine to RPMS broker, TLS tunnel | rpms-rpc over plain TCP, wrapped by stunnel or a connector's mTLS (rpms-rpc `docs/tls.md`) | TLS 1.2 or later, default groups; access/verify codes inside use the reversible XWB cipher | **vulnerable**; highest-value harvest target | deployment, sample configs in rpms-rpc |
| Engine to RPMS broker, VPN tunnel | the same broker bytes over WireGuard or IPsec | WireGuard: Curve25519 handshake. IPsec: IKEv2 with classical Diffie-Hellman | **vulnerable** unless WireGuard peers share a preshared key, or IKEv2 adds an ML-KEM exchange (RFC 9370) or a post-quantum preshared key (RFC 8784) | deployment |
| Engine to outside services (eRx, eCR, ELR, identity providers, client `jwks_uri`) | `Net::HTTP` | TLS via the image's OpenSSL | **vulnerable** unless a hybrid group is actually negotiated, which needs OpenSSL 3.5 in the image and a far end that offers one | image, far end |
| Client authentication (SMART Backend Services, confidential asymmetric clients) | `ClientAssertion`, `ClientJwks`, `SmartDiscovery` | JWS RS384, ES384 (client-held keys) | **vulnerable** (forgery only) | engine plus client |
| Access tokens, authorization codes, launch contexts, handover tokens | Doorkeeper, `SmartAuthorization`, `LaunchContext` | random values from `SecureRandom` (128 bits or more) | tolerant | engine |
| Signed form and review tokens | `Rails.application.message_verifier` (registration review, `Registration::PatientsController`) | HMAC with the digest the host app's verifier configuration selects; the engine does not pin one, and Rails' default is SHA-1 | tolerant (HMAC is not broken by a quantum computer), but SHA-1 is below this ADR's bar; the CBOM records the digest and #1327 checks it | host app |
| Encrypted attributes | Active Record encryption | AES-256-GCM | tolerant | host app |
| Storage encryption | database and volume encryption, keys in the host's KMS | AES-256, symmetric key wrapping | tolerant | deployment |
| Audit and rate-limit digests, device fingerprint, note and order body digests | `RateLimitable`, `LoginThrottle`, `DeviceFingerprint`, `ProgressNoteService`, `CpoeOrder` | SHA-256, HMAC-SHA256 | tolerant | engine |
| RPMS electronic signature code | rpms-rpc `ValidSignature` | XWB cipher (not cryptography) | not cryptography; protected only by the broker link | RPMS |

The engine does not sign anything with its own private key today. It issues no signed tokens and holds no signing certificate. So its own signatures have nothing to migrate, but the first one it adds must be chosen under this ADR.

## Decision

1. **Key exchange first.** Every link the deployment controls negotiates a hybrid post-quantum key exchange on TLS 1.3. We use hybrid, not pure ML-KEM: if the lattice scheme is ever broken, the classical half still holds, and NIST accepts it.
   - **Links with a browser or an outside party at the other end** offer `X25519MLKEM768` first, the NIST default that browsers ship. They still accept classical groups for older clients and report every classical handshake.
   - **Links where we control both ends** (the broker tunnel, and later the database link) offer only `SecP384r1MLKEM1024` (CNSA 2.0 strength) and `X25519MLKEM768`, and they refuse classical groups. The broker link goes first because it carries sign-on codes and PHI (rpms-rpc#1067).
   - **The broker link may run over a VPN instead of a TLS tunnel**, but only with that protocol's own post-quantum protection: a preshared key on every WireGuard peer, or an ML-KEM exchange (RFC 9370) or post-quantum preshared key (RFC 8784) in IKEv2. TLS group settings do nothing for a VPN.
   - **The hop from the TLS terminator to the engine** stays on loopback or a private network that only the terminator and the engine share. If it crosses any other network, it is re-encrypted with the same hybrid TLS as the browser link.
   - **We count a link as post-quantum only when the hybrid group was negotiated.** A library that supports one is not evidence; the probe (#1330) and the status report (#1329) read what was negotiated.
2. **The image links OpenSSL 3.5 or later, and CI proves it** (#1328). Every outbound link depends on this, so it is the first build slice.
3. **What the deployment controls, the engine documents and measures.** The engine cannot set a load balancer's TLS policy. It ships a probe that reports the negotiated group (#1330) and a status report that claims only what it checked (#1329).
4. **Signatures move through one registry.** The accepted client-assertion algorithms live in one place (#1331).
   - ML-DSA-65 and ML-DSA-87 (RFC 9964) are added next to RS384 and ES384 (#1333), after a spike proves the Ruby stack can verify them (#1332).
   - ML-DSA-44 is not accepted.
   - RS384 and ES384 stay until the SMART specification and our clients move. Their removal is due by the NIST IR 8547 disallow date (2035) at the latest.
   - Any key the engine itself signs with in future uses ML-DSA-87. It may be composite with a classical key while relying parties need it, but never classical alone.
5. **Symmetric cryptography and hashes stay as they are.** AES-256-GCM, SHA-256 and HMAC-SHA256 remain adequate. The one exception is any HMAC still on SHA-1 by framework default (the message verifier); the engine pins it to SHA-256 or larger when the CBOM test finds it. We do not churn them to SHA-384 for a label. New uses pick AES-256 and SHA-384 or larger where it costs nothing.
6. **The inventory is code.** A CBOM in the repo, kept complete by a test (#1327), is the record of every cryptographic use. Adding a primitive without an entry fails the build.
7. **Fail closed, and say which kind of failure.** A link that should be hybrid and is not fails to connect; it does not silently downgrade. A check that cannot read the negotiated parameters reports "could not determine", never "secure".
8. **No vendor coupling.** Everything here uses OpenSSL and open standards (FIPS, RFC 9964, TLS groups registered with IANA). A managed KMS, HSM or cloud load balancer can sit behind it, but no slice depends on one vendor's post-quantum product.

## Consequences

- The broker tunnel will refuse peers on OpenSSL older than 3.5. Every RPMS-side tunnel host needs that OpenSSL before it adopts the new config, so hosting stacks and site kits have a dependency to track.
- CI jobs that prove TLS behaviour need an OpenSSL 3.5 environment, for example a Debian trixie container. Ubuntu 24.04 runners ship OpenSSL 3.0.
- Hybrid TLS adds about 1 KB in each direction to a handshake. ML-DSA signatures are larger than ECDSA ones (about 3.3 KB for ML-DSA-65 and 4.6 KB for ML-DSA-87), which matters for JWT size limits in headers. The spike (#1332) measures it.
- Classical client assertions keep working, so no SMART client breaks.
- Release and image signing (CNSA 2.0's earliest category) is outside this engine's code. It belongs to the factory and hosting repos and needs a post-quantum option in the signing tool first. We revisit it when one exists.

## Alternatives considered

- **Pure ML-KEM, no hybrid.** Rejected for now. Browsers negotiate hybrid. If an implementation of the new scheme turns out weak, hybrid keeps the classical protection. NIST IR 8547 accepts hybrid.
- **CNSA 2.0 parameters everywhere (ML-KEM-1024 on the browser link).** Rejected for the browser link, because browsers offer `X25519MLKEM768`. Requiring 1024 would push them back to classical. We use 1024 where we control both ends.
- **Native TLS inside rpms-rpc.** Not needed for this goal. The brokers speak no TLS, so a client-side TLS still needs a server-side terminator. Setting the hybrid groups in the documented tunnel gets the same protection with no change to the gem's protocol code.
- **Wait for a vendor product (a managed post-quantum load balancer, KMS or HSM).** Rejected as a dependency. Those can be adopted per deployment, but the engine's posture must not depend on one.
