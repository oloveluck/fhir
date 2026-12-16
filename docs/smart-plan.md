# SMART on FHIR and Backend Services: the plan

The owner, 2026-12-15: "Authorization I think is the main part. The smart backend services and the
smart on fhir aren't implemented." Then: "Yes, write the plan and start on step 1".

A server generated from a guide (`raco fhir-server serve-ig`, `build`) answers anyone. The one
requirement no build could meet in experiment U was a 401 for an unauthorised request, and Inferno's
SMART groups were not run, because there was nothing to run them against. This plan makes a
generated server issue and check access the way SMART App Launch 2.2.0 says, in four steps, each
judged by Inferno's own SMART tests.

## 1. What exists

- `serve-app #:bearer` (fhir-server `http/server.rkt`): one fixed token for every request but
  `/metadata`. No tokens are issued, no scope is read, no data is withheld.
- Nothing in the family signs or checks a JWT. Racket's `openssl/libcrypto` loads the system's
  libcrypto (OpenSSL 3.0 here; the wheels carry Racket's own).

## 2. The source of truth

SMART App Launch 2.2.0 (`hl7.fhir.uv.smart-app-launch`). Its package carries little of the protocol
(the launch-Task profiles, a few codes, the user-access-brand profiles, an app-state server
statement). The protocol is prose, lists and tables on the specification's pages, so, as for CDS
Hooks, the pages' Markdown source is vendored (`fhir-spec/inputs/smart-app-launch/`, tag 2.2.0,
SOURCE.txt) and read:

| generated (`raco fhir regen smart`) | from |
|---|---|
| the capabilities (`launch-ehr`, `client-confidential-asymmetric`, `permission-v2` …), each with its group | conformance.md, "Capabilities" |
| the `.well-known/smart-configuration` fields, each with its obligation (REQUIRED, CONDITIONAL, RECOMMENDED, OPTIONAL) | conformance.md, "Metadata" |
| the permissions (`c r u d s`) and the interactions each covers; v1's `.read .write .*` as v2 | scopes-and-launch-context.md |
| the token request parameters, with their fixed values | backend-services.md |
| the authentication JWT's header values and claims | client-confidential-asymmetric.md |
| the access token response's properties | backend-services.md |

Written by hand, because only prose says it, naming the generated tables: the scope grammar's
parser, the signature-key resolution algorithm, the interaction-to-permission check, the token
endpoint's steps. The OAuth error codes (`invalid_client`, `invalid_grant`, `unsupported_grant_type`,
`invalid_scope`, `invalid_request`) are RFC 6749 section 5.2's prose: listed once, with the citation,
as the spec-driven test's named exceptions.

## 3. Where it goes

`fhir-server/auth/`, beside `http/`:

- `jose.rkt` — base64url; a JWS split and its header and claims read; a JWK (RSA `n e`, EC `crv x
  y`) turned into an OpenSSL key (its DER SubjectPublicKeyInfo, `d2i_PUBKEY`); RS256/384/512 and
  ES256/384 verified (`EVP_DigestVerify`; an ES signature is `r||s`, re-encoded as DER for
  OpenSSL); and signing with a private JWK (PKCS#8 DER, `d2i_AutoPrivateKey`), which tests need now
  and step 2's id_token needs later. A thin binding to libcrypto: no new package.
- `scopes.rkt` — a scope string read as SMART's grammar (`patient|user|system / Type|* . cruds |
  read|write|* [? param=value & …]`), v1 read as v2; `permitted` answers which scopes grant an
  interaction on a type.
- `clients.rkt` — the client registry, a JSON file the server is started with: each client's id, its
  JWK Set (inline) or JWK Set URL, the scopes it is pre-authorised for, its authentication method.
- `token.rkt` — the token endpoint (`client_credentials` with a signed assertion now; the code flow
  in step 2), the replay cache of `jti`s, issued tokens (opaque random strings, kept in the process
  with their scopes, client and expiry; a restart ends them, which a five-minute token survives).
- `enforce.rkt` — a request held to its token: none or an unknown or expired one is 401 with
  `WWW-Authenticate: Bearer`; an interaction no scope grants is 403 (OperationOutcome
  `forbidden`); a search whose scopes carry `?param=value` keeps only the resources a search with
  those parameters finds (the store's own search), `_include`d resources of types not granted are
  left out; a transaction or batch is held entry by entry (scopes-and-launch-context.md: "validated
  based on the actual requests within them"). `/metadata` and `/.well-known/smart-configuration`
  need no token.
- `http/server.rkt` asks `enforce` before routing, and serves the discovery document and `/token`.
- `raco fhir-server serve-ig … --auth clients.json` (and `serve <build dir> --auth`) turns it on;
  without it nothing changes. The CapabilityStatement says `rest.security.service` = SMART-on-FHIR
  (R4's `restful-security-service`, a generated code).

## 4. The steps, and what each is held to

Inferno: the US Core test kit 1.2.1 and the SMART App Launch test kit 1.0.2 it bundles, run as in
experiment U (no Docker; HL7's validator behind it). TLS tests are not run (no TLS here; a deployed
server sits behind a proxy that terminates it), as in U.

**Step 1: Backend Services, and enforcement.**
- SMART App Launch STU2.2 suite, group 3, "Backend Services": discovery (the well-known endpoint,
  its JSON, CORS on it and on `/metadata`) and the authorization group (an invalid `grant_type`, an
  invalid `client_assertion_type`, an invalid JWT, a successful request, the response body). Target:
  every test but TLS. One expected failure, said now: Inferno's "Well-known configuration contains
  required fields" asks for `authorization_endpoint` and `authorization_code`, which the
  specification makes CONDITIONAL on an app launch; it passes once step 2 exists.
- US Core v8 FHIR API group (the 543 tests of U) with Inferno obtaining a `system/*.rs` token
  itself (`auth_type: backend_services`). Target: 520, U's number without auth.
- The toolkit's own tests for what Inferno does not ask: 401 without a token, 403 for an
  interaction no scope grants, a granular scope filtering a search, a write refused for `.rs`, a
  transaction with one forbidden entry refused, a replayed `jti` refused, a JWT for another
  audience, an expired one, one signed by a key not registered.

**Step 2: Standalone launch, OpenID Connect, refresh, introspection.** `/authorize` (code flow,
PKCE S256 required, `aud` checked, a small page to pick the user and patient, an auto-approve
setting for tests), `/token` for codes and refresh tokens, the launch context (`patient`,
`encounter`, `fhirUser`, `need_patient_banner`), an `id_token` signed by the server's key, the
server's JWK Set, `/.well-known/openid-configuration`, `/introspect`, client secrets. Patient
scopes limit every read and search to the patient's compartment, read from R4's
CompartmentDefinition. Judged by the SMART suite's group 1 (Standalone Launch) and group 4 (Token
Introspection), and US Core v8's Standalone Patient App and Limited Access groups (Playwright drives
the browser step).

**Step 3: EHR launch and granular scopes.** The `launch` parameter, context from an EHR session.
Judged by the SMART suite's group 2 and US Core v8's EHR Practitioner App and granular-scope groups.

**Step 4: Bulk Data `$export`**, which Backend Services exists for; judged by Inferno's Bulk Data
test kit (fetched then).

## 5. Decisions taken, the owner's to change

1. The authorization server is built in. A server behind another identity provider (checking its
   JWTs against its JWK Set) is a later option, mostly configuration once `jose.rkt` exists.
2. For tests, a user is a Practitioner or Patient the store holds, picked on a plain page. Real
   login is out of the first version.
3. A thin libcrypto binding of our own, not the `crypto-lib` package.
4. Opaque access tokens kept in the process, not JWTs: nothing has to read them but this server.

## 6. Not in this plan

TLS (a proxy), dynamic client registration, token revocation, consent screens worth the name,
SMART App State, User Access Brands, the `fhirContext` launch parameter.

## 7. As built

**Step 1** (2026-12-16). As planned, with these differences, said:
- The patient compartment moved to step 2: with Backend Services alone no token has a patient, so
  there is nothing to limit a request to. Type, permission and `?param=value` checks are done.
- The names the code uses are checked when it compiles (`fhir-server/auth/names.rkt`):
  `(config-field "token_endpoint")`, `(capability "permission-v2")`, `(row <table> "grant_type")`,
  `(row-fixed <table> "grant_type")` are the strings, and a syntax error that lists what there is
  when the generated tables (`fhir/smart/spec.rkt`) lack them. The scope grammar's contexts and
  letter order are read from the railroad diagram's source in the page (`scope-contexts`,
  `scope-letters`).
- `rest.security.service` is R4's `restful-security-service` code set, generated (core-r4 target).
- The JWT layer (`auth/jose.rkt`, the bindings in `auth/libcrypto.rkt`) is held to the openssl
  command line both ways: RS384 and ES384 signatures it makes verify here, ours verify there, and
  the PKCS#8 it writes is one openssl reads.

Measured (Inferno run as in U: US Core test kit 1.2.1, its SMART App Launch kit 1.0.2, HL7's
validator offline; US Core 8.0.0 served with `--auth`, the reference data loaded first):
- SMART STU2.2 suite, group 3, Backend Services: **8 of 10**. The two not passed are the ones
  stated above: the TLS test (no TLS here), and "Well-known configuration contains required
  fields", which asks for `authorization_endpoint` and the `authorization_code` grant (CONDITIONAL
  on an app launch in the specification; step 2). The invalid `grant_type`, invalid
  `client_assertion_type`, invalid JWT, successful request and response body tests pass.
- US Core v8 FHIR API group with a `system/*.rs` token Inferno obtained with its own key: **520 of
  543**, and all 544 results the same, test for test, as U's run of the same server without auth.
- `tests/smart-backend-test.rkt` (23 checks, no socket) holds what Inferno does not ask: 401 with
  its challenge, 403 for a delete under `.rs`, for a type not granted, for a write under a
  restricted scope and for a transaction one of whose entries is not granted, a restricted search
  answering only what its restriction finds, a read outside it 403. `auth/authority.rkt`'s tests
  refuse an assertion for every way one can be wrong (an unknown client, another audience,
  expired, too far ahead, a replayed `jti`, a key not registered).

**Step 2** (2026-12-16; the owner chose the standalone launch, and not introspection, client
secrets, TLS, EHR launch or `$export`). Built: `/authorize` (code flow, PKCE S256 only, `aud` must
be this server, `state` returned), its page, `/token` for codes and refresh tokens (a refresh may
narrow the scopes, never widen them), the launch context (`patient`, `need_patient_banner`), an
`id_token` (RS256, the server's own RSA key, published at `/.well-known/jwks.json`;
`/.well-known/openid-configuration`), public clients (`token_endpoint_auth_method: none`), and the
patient compartment. Differences from the plan, said:
- No auto-approve setting: Inferno's run posts the page's own form (`authorize.sh`), as a person
  would. Fewer settings to get wrong.
- No `/introspect`, no client secrets, no `encounter` context: not chosen.
- The scopes and launch-context page's grid tables are generated too (`codegen/smart-spec.rkt`
  reads Markdown grid tables now: `launch/patient`, `online_access`, `offline_access`, the
  context parameters).
- The compartment is read from the R4 core package's CompartmentDefinition for Patient
  (`fhir-server/auth/compartment.rkt`; `compartment-type` joined the core-r4 code sets). A
  `patient/` scope's queries are each compartment parameter set to the patient (`_id` for the
  Patient itself); a type in no compartment is not limited; a write under a `patient/` scope to a
  compartment type is refused; a search that leaves a parameter out (an OperationOutcome entry in
  its answer) finds nothing (fail closed).
- CORS (`Access-Control-Allow-Origin: *`) on every answer under `--auth`, not only discovery: a
  browser app reads the API too, and Inferno's fhirUser read needs it.
- Tokens, codes and refresh tokens are in the process, as step 1's: a restart ends them.

Measured (Inferno as in step 1; US Core 8.0.0 served with `--auth`, a public client registered
with Inferno's redirect urls):
- SMART STU2.2 suite, group 1, Standalone Launch (discovery, the launch, OpenID Connect, the two
  refresh groups): **24 of 26**; the two not passed are the TLS tests.
- Group 3, Backend Services, again: **9 of 10** (8 at step 1: the well-known test passes now);
  TLS is the one.
- US Core v8, option `smart_app_launch_2_2`, 3.5 Standalone Launch: **21 of 24**. The two TLS
  tests, and "Well-known configuration does not include `introspection_endpoint`" (US Core's kit
  asks for introspection; not chosen).
- US Core v8 FHIR API group for patient 85 with the launched app's `patient/*.read` token: 331
  pass, 207 skip, 6 fail; and the same 544 results, test for test, as with a `system/*.rs` token
  for the same patient. The compartment hides nothing US Core asks of a patient's data. (The six
  failures are those of U: four validation, the capability statement's TLS, one data absent
  reason not in the reference data.)
- Behind a proxy that ends TLS (fhir-examples' `tls-proxy.rkt`, `Forwarded: proto=https`, which
  `http/server.rkt` now reads, RFC 7239, else `X-Forwarded-Proto`, so the urls it hands out are
  https): group 1 **26 of 26**, group 3 **10 of 10**, US Core's 3.5 **23 of 24** (the
  `introspection_endpoint` alone), US Core's group 4 one failure fewer (its TLS test). TLS 1.2 and
  1.3 accepted, 1.0 and 1.1 refused, by the proxy's OpenSSL. TLS stays the proxy's: the server
  itself speaks plain HTTP.
- Granular scopes and the terminology server (the owner: "Continue", after the list of what was
  left). With `tx.fhir.org` allowed, Inferno's validator checks codes online; US Core's group 6
  (SMART granular scopes: tokens of `patient/Condition.rs?category=…` and
  `patient/Observation.rs?category=…`, nothing of Patient) is **82 pass, 4 skip (data), 0 fail**.
  It was 78 and 4 fail: the app's read of its own fhirUser resource was refused. `auth/enforce.rkt`
  now lets a token granted `openid fhirUser` read (`GET /Type/id` only) the resource its fhirUser
  names, which SMART's scopes table calls "Permission to retrieve information about the current
  logged-in user"; `auth/launch.rkt` records the user on the grant only then. US Core's group 4
  over patients 85 and 355 with a system token: **528 pass, 14 skip, 2 fail** (experiment U: 520,
  17, 7): the TLS test (that run was over http) and the reference data's own Immunizations (a
  CVX display that CVX no longer gives). Inferno's token refresh sends a `jku`; the client must
  register that JWK Set url (`jwks_uri`), as the asymmetric-client page says.
- `tests/smart-launch-test.rkt` (32 checks): the page, allow, the code exchanged once, the
  `id_token` verified with the published key, the compartment (another patient's read 403, their
  Observation left out of a search), a write 403, a refresh. `auth/launch.rkt`'s tests refuse an
  unknown client and an unregistered redirect on the page, send plain PKCE, another `aud` and a
  denial back to the app, and refuse a wrong verifier, a code used twice and a refresh asking for
  more scopes.

### Step 3, its first half: the EHR launch (2026-12-16)

The owner: "yes, start on EHR launch". Everything it names was already in the generated tables:
app-launch.md's `iss` and `launch` (`table:app-launch/launch-app-ehr-launch/request`), the scope
`launch`, `launch/encounter`, the `encounter` context parameter, the capabilities `launch-ehr`,
`context-ehr-patient`, `context-ehr-encounter`.
- `auth/launch.rkt`: with the scope `launch` granted, `/authorize` takes `launch` as the id of an
  EHR session open on this server, and the context (who is signed in, the patient, the encounter)
  is that session's; the page asks only what it did not say. The scope without the parameter, or a
  `launch` that names nothing open, is sent back as `invalid_request`. The token answer carries
  `encounter` beside `patient`; the `id_token`'s `fhirUser` is the session's user. Discovery names
  `launch-ehr`, `context-ehr-patient`, `context-ehr-encounter`.
- The EHR is a stand-in (decision 2 again): `/ehr-launch`, a page where you choose who is signed
  in, the patient and the encounter (the store's Practitioners, Patients and Encounters) and give
  the app's launch url; posting it opens a launch (ten minutes) and sends the browser to
  `<launch url>?iss=<this server>&launch=<id>`.
- Not built: `encounter` in standalone launch (`context-standalone-encounter`), `fhirContext`,
  `intent`, launch context kept across a refresh (a refreshed token answers the scopes and no
  context, as before).

Measured over https (the proxy as before; `ehr.sh` opens the launch on `/ehr-launch` at Inferno's
wait, `authorize.sh` allows):
- SMART STU2.2 suite, group 2, EHR Launch (discovery, the launch, OpenID Connect, both refresh
  groups): **28 of 28**.
- US Core v8, option `smart_app_launch_2_2`, 3.6 EHR Launch: **25 of 26**, the
  `introspection_endpoint` alone. Its requested scopes as published do not include `launch`, which
  makes it a standalone launch in all but name; it was run with `launch` added.
- US Core v8 group 4 for patient 85 with that token: 338 pass, 204 skip, 2 fail, the same as
  step 2's standalone token for the same patient (the two are the reference data's: the
  Immunization's CVX display, no data-absent-reason for 85).
- `tests/smart-launch-test.rkt` (48 checks): the EHR stand-in's page lists an Encounter, its
  redirect carries `iss` and `launch`, the app's authorization page says the session's context,
  the token carries patient and encounter and the practitioner as `fhirUser`, a launch that names
  nothing is sent back; `auth/launch.rkt`'s tests the same without HTTP, and the user the form
  sends ignored in favour of the session's.

### The quality pass (2026-12-16)

The owner: "I now want to iterate on improving what was built. Code quality, correctness, safety,
elegance, and api". An independent security review of `auth/`, `http/server.rkt`'s SMART parts and
the tests came first (read-only, not anchored on the author's view); each finding below was
reproduced with a test before it was changed.

What was wrong, and is not now (each a test in `auth/enforce.rkt`, `auth/launch.rkt`,
`auth/authority.rkt`, `auth/store.rkt` or `tests/smart-launch-test.rkt`):
- **A transaction's entry was held to its url alone**: `PUT Patient/85` carrying an Observation
  of another patient passed a `patient/Patient.u` grant. An entry that writes now also needs write
  access to the type of the resource it carries; an entry with an absolute url is held as a
  request to the whole server (`bundle-needs`).
- **A history was not screened**: `GET /Observation/_history` under a patient scope listed every
  patient's versions. A history is screened as a search is, a deleted version by its request url
  (`screen`, `entry-key`). A vread is still checked against the current version.
- **Operations and CDS Hooks under a narrowed scope**: `Measure/$evaluate-measure` or a hook call
  with a `patient/` scope answered over the whole store. An operation needs a scope with no patient
  context and no `?param` (`open-scope?`): its answer is no search this server can narrow.
- **A total told what was screened out**: a searchset's or history's `total` (and `_summary=count`)
  counted what the token cannot see. It is left out when anything counted could be screened.
- **Bundle and Binary**: R4's Patient compartment lists them with no parameter, which read as
  "every one is the patient's". A `patient/` scope reaches neither now (`closed-to-patients`).
- **A conditional read answered 304** was not held as a read: whether a resource exists, and its
  version, leaked to any scope. It is held like a read.
- **Codes, jtis and refresh tokens were checked then used in two steps**: two requests at once
  could both exchange one code. `auth/store.rkt` (expiring tables, each behind a lock: `store-take!`
  removes atomically, `store-claim!` puts only when absent) holds every table of the authority;
  50 threads exchanging one code give exactly one token (tested). Expired entries are swept as a
  table grows; the authority's tables are named (`store-names`), no longer six struct fields.
- **The assertion's header**: the asymmetric profile's table requires `kid` and fixes `typ` to
  `JWT`; both were optional here. Both are held, read from the generated header table.
- **The base url came from the request's Host**: a request chose the `aud` an assertion is
  checked against and the `id_token`'s issuer. `--base-url` (`serve-app #:base-url`,
  `current-public-base`) fixes it; the banner says so when `--auth` is given without it.
- **A parameter given twice** (RFC 6749 3.1: "MUST NOT be included more than once") was read as
  its first value; it is `invalid_request` at `/authorize` and `/token` (`repeated`). A POSTed
  page reads its body alone, a GET its query alone (they were merged).
- **No CORS preflight**: an app in a browser could not send `Authorization`. `OPTIONS` is 204 with
  the methods and headers allowed.
- **The user a form named was taken whatever its type**: `user=Organization/1` became the
  `id_token`'s `fhirUser`. Only a Patient or a Practitioner, by an id FHIR allows (`user-param`).
- **A refresh could widen**: asking for a scope the original grant lacked, `launch` among them,
  was given it. A refresh is `within?` the grant or `invalid_scope`.
- **A 500 carried the exception's text** to the client; it is logged on standard error and the
  client is told the server failed.
- **The JWKS fetch had no time limit**: a client's `jwks_uri` that never answered held a token
  request open for ever. Five seconds (`fetch-seconds`), then the assertion is refused.
- The page's hidden field was named `request`, the name of an OpenID Connect parameter (a request
  object); it is `pending`.

The code: `enforce.rkt`'s Need is `(type letter screened?)` with codes written at their call sites
as `(code:restful-interaction "…")`; `restrictions` answers `'all | 'none | queries | #f` (the
first cut answered `'()` both for "no grant" and "no restriction", which is how Bundle leaked);
`launch.rkt`'s structs carry no expiry (the stores do), the `<select>`s are one `choice`, the
token answers one `token-answer` form, the server key a `delay/sync` (`authority-key`).

Not done, named (the manual's Limits say them): `/ehr-launch` redirects to any launch url (it is a
stand-in, like the sign-in page); the tables are bounded by expiry, not by size, so anyone who opens
launches faster than they expire (ten minutes) grows them; a JWS `crit` header and an RSA
key's size are not checked.

Measured after it, every Inferno run made again over https with `--base-url` (fhir-examples
`value-experiment/results/2026-12-16-smart-step2/`, "After the quality pass"): SMART groups 1, 2,
3 **26/26, 28/28, 10/10**; US Core v8 3.5 + group 4 361 pass, 204 skip, 3 fail and 3.6 + group 4
363 pass, 204 skip, 3 fail — the introspection endpoint and the reference data's two, as before.
`tests/smart-launch-test.rkt`, `tests/smart-backend-test.rkt` and the auth modules' own tests: 300
checks; fhir-server's suite 121,986, one of them (a check that no load directory is left behind)
failing only when run beside another test that loads, and passing alone.

## Refresh tokens that expire and rotate (2026-12-16)

The owner: "Make refresh tokens expire and rotate". What SMART says: a refresh token "SHALL be bound
to the same `client_id`" and its lifetime is "determined by a mechanism that the server chooses";
`online_access` is "usable for as long as the end-user remains online", `offline_access` "for as
long as the authorization server and end-user will allow"; the refresh response's `refresh_token`
row: "the app should discard any previous `refresh_token` associated with this launch and replace
it with this new value". RFC 6749 6: a new refresh token has the scope of the one it replaces.

As built (`auth/launch.rkt`):
- A Refresh carries its grant's `family` (a random id) and `ends`: 90 days after the user's
  decision (`grant-seconds`), not moved by rotation. An `online_access` grant without
  `offline_access` also ends an hour after its last refresh (`online-idle-seconds`): the server's
  reading of "while the user is online", for an app that refreshes every few minutes while used.
- Each refresh takes the token (`store-take!`: one request wins), keeps it in `spent` until the
  grant ends, and answers a new token of the grant's whole scope (a narrowed refresh narrows the
  access token, not the grant).
- A spent token used again, or a take lost to a request at the same instant, revokes the family
  (`revoked` family -> #t): every token of it is refused after. A refusal before the take (a wrong
  client, a scope beyond the grant) spends nothing.
- Not revoked with it: the access tokens already issued (five minutes).

Held: `auth/launch.rkt`'s tests (rotation, reuse revoking the newest token, the offline end, the
online idle hour, twenty refreshes of one token at once: one answered, the grant revoked);
`tests/smart-launch-test.rkt` over HTTP.


## Step 4: Bulk Data `$export` (2026-12-16)

The owner: "Do this" (step 4, as proposed: generated from the package first, Inferno's Bulk Data
test kit run on the server as it stood before anything was written to it).

Generated (`raco fhir regen bulkdata`, `codegen/guide.rkt` `target-bulkdata`; the package vendored
as `fhir-spec/inputs/hl7.fhir.uv.bulkdata-2.0.0.tgz`): `fhir/bulkdata/guide/` — the three
OperationDefinitions (`export`, `patient-export`, `group-export`: their parameters, types and
cardinality), the codes of `includeAssociatedData` and the issue codes an answer writes, and the
guide's server statement `bulk-data` (`serving.rkt`). `fhir/bulkdata/features.rkt` is the coverage
table: 8 rows, 7 done, `include-associated-data` not.

By hand, what the guide's export page says (fhir-server `http/bulk-export.rkt`): the kick-off at
the three levels (GET, or POST with a Parameters body), 202 with `Content-Location`; the status
url polled (202 with `X-Progress` and `Retry-After`; 200 with the manifest — `transactionTime`,
`request`, `requiresAccessToken`, `output` a file a type with its count, `error`); DELETE of a job;
the files as `application/fhir+ndjson`. Parameters held to the generated definitions (a name they
do not take, a value of the wrong type — `_since` an instant —, more values than allowed: 400).
`_type`, `_since`, `_typeFilter` (the store's own search; a parameter it does not apply, or a
result parameter, refused), `patient` (POST) are done; `_elements` and `includeAssociatedData` are
refused, and with `Prefer: handling=lenient` each refusal is a line of the manifest's error file.
A Patient export is FHIR's Patient compartment (auth/compartment.rkt: so a Group naming the patient
as a member is in it); a Group export the group's active Patient members.

With SMART (`--auth`): a kick-off needs `r` on the level's type with no restriction (the existing
operation rule), and exports only the types the token reads and searches whole
(`auth/enforce.rkt` `exports?`) — the guide's "SHALL limit the data returned to only those FHIR
resources for which the client is authorized"; the status and files need a live token of the
client that began the job (another client's job is 404). `serve-ig … --bulk-export`
(`make-ig-server #:bulk-export? #t`) imports the guide's statement, so `/metadata` instantiates it
and names the three exports.

Decided here and said in the module's header: a missing `Prefer: respond-async` or `Accept` is
taken as given (the guide: MAY); a job runs in a thread and is kept in memory until deleted (a
restart forgets it), its files in a temporary directory.

Measured (fhir-examples `value-experiment/results/2026-12-16-bulk-data/`, the kit's verdict before
committed first): suite `bulk_data_v200`, 48 tests — before `$export` 12 pass, 15 fail, 21 skip;
after **45 pass, 3 fail**. The three are one cause, the reference data's: 21 Immunizations carry a
CVX display the code system no longer gives (the same refusal the US Core runs meet). Found on the
way: the HTTP layer wrote `202 OK` (no reason phrase for 202).

Not done, named: `_elements` and `includeAssociatedData`; a job that outlives the process; the
manifest's `deleted` (resources deleted since `_since`); files split by size; a type's resources
are read whole into memory before they are written.
