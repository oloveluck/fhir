# A FHIR application from its implementation guide

The guide is the program. In FHIR Shorthand (FSH) you write what the application holds and promises:
profiles, value sets, invariants, search parameters and one CapabilityStatement. One command serves it,
as a FHIR REST server over a SQLite store that refuses what the guide refuses and answers what the guide
says it answers. There is no application code to write.

```sh
fsh check guide                 # compiles the guide; each problem at its line
fhir-server serve-ig guide --port 8080 --no-examples
```

`serve-ig` takes the guide's directory (it compiles and packs it first; a compile error stops it), a
package file (`.tgz`) or a package's name. It prints one line when it is ready, with the url and
its pid; `--port 0` takes a free port. The store is a new temporary file unless `--db file` names
one, so every start begins empty. Without `--no-examples` the guide's own example Instances are
loaded into the store. `--gaps` prints, instead of serving, each thing the CapabilityStatement
asks for that the server does not do.

References: FHIR's REST API (https://hl7.org/fhir/R4/http.html), search
(https://hl7.org/fhir/R4/search.html), CapabilityStatement
(https://hl7.org/fhir/R4/capabilitystatement.html). FHIR Shorthand: `fhir guide fsh`.

## A worked example

A clinic keeps INR readings. `guide/sushi-config.yaml`:

```yaml
id: example.inr
canonical: http://example.org/inr
name: InrClinic
status: draft
version: 0.1.0
fhirVersion: 4.0.1
FSHOnly: true
```

The rules, `guide/rules.fsh`: a profile, and an invariant for what a profile's own rules cannot say.

```fsh
// rules
Alias: $loinc = http://loinc.org
Alias: $ucum = http://unitsofmeasure.org

Invariant: inr-range
Description: "An INR is between 0.5 and 10"
Severity: #error
Expression: "value.ofType(Quantity).value >= 0.5 and value.ofType(Quantity).value <= 10"

Profile: InrReading
Parent: Observation
Id: inr-reading
* status = #final
* code = $loinc#6301-6
* subject 1..1
* subject only Reference(Patient)
* effective[x] 1..1
* effective[x] only dateTime
* value[x] 1..1
* value[x] only Quantity
* valueQuantity.system = $ucum
* valueQuantity.code = #{INR}
* obeys inr-range
```

The server, `guide/server.fsh`: a CapabilityStatement with `rest.mode = #server`. Three rule sets
keep it to a line a fact.

```fsh
// server
RuleSet: Serves(type)
* rest.resource[+].type = #{type}

RuleSet: Does(interaction)
* rest.resource[=].interaction[+].code = #{interaction}

RuleSet: Searches(name, type)
* rest.resource[=].searchParam[+].name = "{name}"
* rest.resource[=].searchParam[=].type = #{type}

Instance: inr-server
InstanceOf: CapabilityStatement
Usage: #definition
* status = #active
* date = "2026-12-01"
* kind = #requirements
* fhirVersion = #4.0.1
* format = #json
* rest.mode = #server

* insert Serves(Patient)
* insert Does(read)
* insert Does(create)
* insert Does(update)
* insert Does(search-type)
* insert Searches(identifier, token)
* insert Searches(name, string)

* insert Serves(Observation)
* rest.resource[=].profile = Canonical(InrReading)
* rest.resource[=].referencePolicy = #enforced
* insert Does(read)
* insert Does(create)
* insert Does(update)
* insert Does(delete)
* insert Does(search-type)
* insert Does(history-instance)
* insert Searches(patient, reference)
* insert Searches(date, date)
* insert Searches(inr, number)

Instance: inr
InstanceOf: SearchParameter
Usage: #definition
* url = "http://example.org/inr/SearchParameter/inr"
* name = "inr"
* status = #active
* description = "The INR's number"
* code = #inr
* base = #Observation
* type = #number
* expression = "Observation.value.ofType(Quantity).value"
```

A reading to send, `reading.json`:

```json
{"resourceType": "Observation", "id": "o1", "status": "final",
 "code": {"coding": [{"system": "http://loinc.org", "code": "6301-6"}]},
 "subject": {"reference": "Patient/p1"}, "effectiveDateTime": "2026-11-20T09:00:00Z",
 "valueQuantity": {"value": 3.2, "system": "http://unitsofmeasure.org", "code": "{INR}"}}
```

Served, it answers (`B` is the url the server printed):

```sh
curl -X PUT $B/Patient/p1 -H 'Content-Type: application/fhir+json' -d '{"resourceType":"Patient","id":"p1"}'   # 201
curl -X PUT $B/Observation/o1 -H 'Content-Type: application/fhir+json' -d @reading.json                       # 201
curl "$B/Observation?patient=Patient/p1&date=ge2026-11-01&_sort=-date"                                        # a searchset
curl "$B/Observation?inr=gt3&_summary=count"                                                                  # {"total": …}
```

A reading of 24 is refused with what broke and what was found:

```text
422 Observation does not conform to http://example.org/inr/StructureDefinition/inr-reading
    inr-range: An INR is between 0.5 and 10 (found valueQuantity.value = 24)
```

and a reading of a patient the server does not hold with
`Observation refers to Patient/p9, which this server does not hold (referencePolicy: enforced)`.

## What each line of the statement makes the server do

| In the CapabilityStatement (`rest.resource`) | The server |
|---|---|
| `type` | serves the type; any other type is 404 |
| `interaction.code` | `read`, `vread`, `create` (POST; the server chooses the id), `update` (PUT; creates when the id is new: 201), `delete`, `search-type`, `history-instance`, `history-type`, `patch` (JSON Patch). One that is not listed is 405 |
| `profile` | holds EVERY create and update of the type to this profile, whatever the resource claims: one that does not conform is 422 and nothing is written. This is where the application's rules go |
| `supportedProfile` | only lists profiles a resource may claim in `meta.profile`; a resource is held to what it claims, and to nothing when it claims nothing |
| `referencePolicy = #enforced` | refuses (422) a create or update whose reference `Type/id` names a resource of a served type that is not stored |
| `searchParam` (`name`, `type`) | advertises the search. A name FHIR defines for the type needs nothing more; a search of your own is a `SearchParameter` Instance of the guide (`code`, `base`, `type`, `expression` in FHIRPath) |
| `searchInclude`, `searchRevInclude` | `_include=Observation:patient`, `_revinclude=Observation:patient` |

Every type also takes `_id`, `_lastUpdated`, `_sort` (`-name` descending), `_count`, `_offset`,
`_summary=count`, comma for OR, `:missing`, `:exact`, `:contains`, `:not`, date and number prefixes
(`ge`, `gt`, `le`, `lt`, `eq`, `ne`), one step of chaining (`subject:Patient.name=…`), conditional
create (`If-None-Exist`, and an entry's `ifNoneExist` in a Bundle), conditional update and delete (`PUT /Type?search`), `If-Match`, and
transaction and batch Bundles at the base url. A search parameter the server does not know is ignored
and said in the answer; with `Prefer: handling=strict` it is a 400. A deleted resource reads 410.

One profile holds a whole type. When a type has several kinds of record (two kinds of Observation),
write one profile for the type and say each kind's rules as invariants that begin with what tells
the kind: `code.coding.where(system = 'http://loinc.org' and code = '6301-6').exists() implies …`.

## A service over a guide that exists

A published guide (US Core, AU Core, IPS) comes with a CapabilityStatement of its own, and
`serve-ig <its package>` serves what THAT says: what the guide requires of every server, often read
and search and no write (AU Core's asks for none, so every PUT is a 405). A
service of your own is a guide of your own: it names the published guide as a dependency and
says what this service takes. `service/sushi-config.yaml`:

```yaml
id: example.uscore.service
canonical: http://example.org/uscore-service
name: UsCoreService
status: draft
version: 0.1.0
fhirVersion: 4.0.1
FSHOnly: true
dependencies:
  hl7.fhir.us.core: 6.1.0
```

and `service/server.fsh`:

```fsh
// service
Instance: uscore-write-service
InstanceOf: CapabilityStatement
Usage: #definition
* status = #active
* date = "2026-12-02"
* kind = #requirements
* fhirVersion = #4.0.1
* format = #json
* rest.mode = #server
* rest.resource[+].type = #Patient
* rest.resource[=].profile = "http://hl7.org/fhir/us/core/StructureDefinition/us-core-patient"
* rest.resource[=].interaction[+].code = #read
* rest.resource[=].interaction[+].code = #create
* rest.resource[=].interaction[+].code = #update
```

`fhir-server serve-ig service --no-examples` then holds every Patient written to US Core's
profile, with the published guide's value sets, extensions and datatype profiles in context: a
Patient with no identifier is a 422 that names the profile. With `supportedProfile` in place of
`profile`, a record is held to the profile only when it claims it. The dependency is found
among the packages that come with the tools, in `FHIR_PACKAGE_PATH`, or beside the guide.
One that is not there is fetched, with everything it depends on, by
`fhir fetch hl7.fhir.au.core 2.0.0`; a dependency still missing when the server starts is
named on stderr, and what it defines is not checked.

## Rules: where each kind goes

- A required element, how many, a fixed value, a type: profile rules (`1..1`, `= #final`, `only Quantity`).
- A code from a list: a `ValueSet` (and a `CodeSystem` for codes of your own), bound `(required)`.
- A rule between elements, a range, a condition: an `Invariant` with `Severity: #error`, applied
  with `* obeys name`. It must answer `true`; an expression that answers nothing does not hold, so
  write `x.exists() implies …` for a rule about an optional element.
- A rule about a date against today: `effective.ofType(dateTime) <= now()`.

What is not a rule about one record's shape has a place too, each a resource the guide holds
(an FSH `Instance` with `Usage: #definition`) and an operation the server then answers:

- Logic over a patient's records (an age, a latest value, "is due"): a `Library` whose content is
  CQL, asked with `GET /Library/<id>/$evaluate?subject=Patient/<id>`.
- A decision and what to do about it: a `PlanDefinition` whose actions' conditions name the
  Library's definitions (`text/cql-identifier`) and whose actions name `ActivityDefinition`s;
  `GET /PlanDefinition/<id>/$apply?subject=Patient/<id>` answers what it proposes (drafts, each
  naming its definition). A plan with a `named-event` trigger is also a CDS Hooks service
  (`GET /cds-services`).
- A count over everyone: a `Measure` over the Library, `GET /Measure/<id>/$evaluate-measure`.
- A form: a `Questionnaire`; `$populate` fills it from the records, `$extract` turns its answers
  into resources, and a `QuestionnaireResponse` is held to its form when written.

`fsh check guide` says a misspelt element, an expression that is no FHIRPath and an example
Instance that breaks the profile, each at its line. Example Instances are the guide's own tests:
keep a few that conform; one meant to fail goes in a folder of its own, checked with
`fsh check bad --context guide`.

## A guide with no CapabilityStatement

A guide that states no server is served from what it holds: every resource type it has a resource
of, the types its Libraries read and its definitions make (a plan's RequestGroup, an activity's
ServiceRequest, a form's QuestionnaireResponse), each read, searched and written, and the
operations above for the definitions it holds. `serve-ig` says so when it starts. Its definitions
are stored as written (one that does not validate is listed, and still stored); its example
Instances are held to validation. What such a server does NOT hold a write to is a profile: that
takes the statement of "A worked example" (`rest.resource.profile`), so write one as soon as the
service takes records from outside. `--capability held` asks for this reading of a guide that
does state a server.

## A rule across records, and an operation of your own

Two things a profile cannot say have a place the standard publishes, and the generated server
acts on both. The logic is a Library, as above:

```cql
library Referrals version '1.0'
using FHIR version '4.0.1'
include FHIRHelpers version '4.0.1'
parameter "limit" Integer default 1
context Patient
define "Open Referrals": [ServiceRequest] R where R.status = 'active'
define "Open Count": Count("Open Referrals")
define "Within Limit": "Open Count" <= "limit"
define "any": exists "Open Referrals"
```

**A rule that refuses a write** is FHIR's `targetConstraint` extension on a definition: "a
constraint that is enforced on instantiated (or target) resources". A record names the definition
it instantiates (`instantiatesCanonical`, or the `workflow-instantiatesCanonical` extension where
the type has no such element), and every create and update of it is held to that definition's
constraints of severity `error`: 422, in the constraint's own words. The expression is FHIRPath
over the record (`%target`), or a definition of the definition's Library, which is asked of the
patient's records as they would stand with the write made, so it can say "one open referral at a
time". A `warning` refuses nothing.

**An operation under a name of your own** is an OperationDefinition that carries `cqf-library`:
with no handler written, each `out` parameter is answered by the Library's definition of that
name, or by the one its `cqf-expression` names; an `in` parameter of a Library parameter's name
sets it.

Both blocks belong to a guide whose canonical is `http://example.org/rules`. The CQL above goes into the
Library as base64 (`base64 < referrals.cql | tr -d '\n'`):

```fsh
// rules-and-operation
Instance: Referrals
InstanceOf: Library
Usage: #definition
* name = "Referrals"
* version = "1.0"
* status = #active
* type = http://terminology.hl7.org/CodeSystem/library-type#logic-library
* content[0].contentType = #text/cql
* content[0].data = "BASE64-OF-THE-CQL-ABOVE"

Instance: referral
InstanceOf: ActivityDefinition
Usage: #definition
* status = #active
* kind = #ServiceRequest
* code.text = "Referral"
* library = "http://example.org/rules/Library/Referrals"
* extension[0].url = "http://hl7.org/fhir/StructureDefinition/targetConstraint"
* extension[0].extension[0].url = "key"
* extension[0].extension[0].valueId = "who"
* extension[0].extension[1].url = "severity"
* extension[0].extension[1].valueCode = #error
* extension[0].extension[2].url = "expression"
* extension[0].extension[2].valueExpression.language = #text/fhirpath
* extension[0].extension[2].valueExpression.expression = "%target.requester.exists()"
* extension[0].extension[3].url = "human"
* extension[0].extension[3].valueString = "a referral says who asked for it"
* extension[1].url = "http://hl7.org/fhir/StructureDefinition/targetConstraint"
* extension[1].extension[0].url = "key"
* extension[1].extension[0].valueId = "one-open"
* extension[1].extension[1].url = "severity"
* extension[1].extension[1].valueCode = #error
* extension[1].extension[2].url = "expression"
* extension[1].extension[2].valueExpression.language = #text/cql-identifier
* extension[1].extension[2].valueExpression.expression = "Within Limit"
* extension[1].extension[3].url = "human"
* extension[1].extension[3].valueString = "a patient has one open referral at a time"
* extension[2].url = "http://hl7.org/fhir/StructureDefinition/targetConstraint"
* extension[2].extension[0].url = "key"
* extension[2].extension[0].valueId = "why"
* extension[2].extension[1].url = "severity"
* extension[2].extension[1].valueCode = #warning
* extension[2].extension[2].url = "expression"
* extension[2].extension[2].valueExpression.language = #text/fhirpath
* extension[2].extension[2].valueExpression.expression = "reasonCode.exists()"
* extension[2].extension[3].url = "human"
* extension[2].extension[3].valueString = "a referral is better with a reason"

Instance: open-referrals
InstanceOf: OperationDefinition
Usage: #definition
* name = "OpenReferrals"
* status = #active
* kind = #operation
* code = #open-referrals
* resource[0] = #Patient
* system = false
* type = false
* instance = true
* extension[0].url = "http://hl7.org/fhir/StructureDefinition/cqf-library"
* extension[0].valueCanonical = "http://example.org/rules/Library/Referrals"
* parameter[0].name = #limit
* parameter[0].use = #in
* parameter[0].min = 0
* parameter[0].max = "1"
* parameter[0].type = #integer
* parameter[1].name = #any
* parameter[1].use = #out
* parameter[1].min = 1
* parameter[1].max = "1"
* parameter[1].type = #boolean
* parameter[2].name = #count
* parameter[2].use = #out
* parameter[2].min = 1
* parameter[2].max = "1"
* parameter[2].type = #integer
* parameter[2].extension[0].url = "http://hl7.org/fhir/StructureDefinition/cqf-expression"
* parameter[2].extension[0].valueExpression.language = #text/cql-identifier
* parameter[2].extension[0].valueExpression.expression = "Open Count"
* parameter[3].name = #within-limit
* parameter[3].use = #out
* parameter[3].min = 1
* parameter[3].max = "1"
* parameter[3].type = #boolean
* parameter[3].extension[0].url = "http://hl7.org/fhir/StructureDefinition/cqf-expression"
* parameter[3].extension[0].valueExpression.language = #text/cql-identifier
* parameter[3].extension[0].valueExpression.expression = "Within Limit"
```

Served, a ServiceRequest that instantiates `…/ActivityDefinition/referral` with no requester is a
422 ("a referral says who asked for it (who, a constraint of …)"); a second active one for the
same patient is a 422 ("a patient has one open referral at a time"), alone or inside a
transaction; and `GET /Patient/<id>/$open-referrals?limit=2` answers `any`, `count` and
`within-limit`.

## Notifications: topics

`fhir-server serve-ig <guide> --topic <SubscriptionTopic.json>` (repeatable) makes the server
one that notifies, as the Subscriptions R5 Backport guide states a server: a topic is R5's
SubscriptionTopic resource (which resources, which interactions, the search or FHIRPath criteria
that make a write an event, what a subscriber may filter by, what a notification includes); a
`Subscription` written to the server names one, is sent a handshake, then each event, then a
heartbeat when it asks for one. The server's `/metadata` then instantiates the backport guide's
own server statement and names its topics, and `--gaps` lists what of that statement is not met.

## What a guide cannot say

These are outside what a guide's resources state, or what the generated server does with them:

- a target constraint INSIDE an action or an item (only a definition's own are held), and one of
  a type whose definition says no element names what it instantiates and that carries neither
  workflow extension;
- an operation whose outputs are no values of a Library's definitions (it is listed by `--gaps`);
- references are held on create and update, not on delete, and not inside a transaction Bundle.

## The whole guide compiled: `build`

A guide says more in English than its profiles and its statement do: what a server or a record SHALL
do. `build` compiles that too. (From the download, leave out `raco`.)

```sh
raco fhir-server build guide --list                       # the statements in English the server does not enforce
raco fhir-server build guide -o app --agent '<command>'   # compiled, by a coding agent, and checked
raco fhir-server serve app                                # the guide served with the code it was built with
```

The formal parts are compiled as above. Each statement in English that the generated server does not
enforce goes to a coding agent: any command that reads a prompt on standard input and edits files in its
working directory, which is the build directory. SHOULD, MAY and a client's duties are set aside. There
are three passes, each a session of its own:

- **Tests** are written from the statements alone.
- **Code** makes those tests pass: rules (Racket, or CQL where a rule reads as CQL), each asked of every
  create and update of its type, and code for operations with no logic. Or it declines a statement with
  a reason. It cannot change the test pass's tests (a change is put back), but it may dispute one in
  `disputes.json`, and the next test pass answers.
- **Review** reads each new decline and agrees or disagrees (`reviewed.json`). A disagreement goes back
  to the code pass; one that stands is a warning (`disputed`).

The compiler then checks the code: each file loads, no rule refuses or raises on one of the guide's own
examples, each test answers as it expects, and each statement is implemented or declined. What fails goes
back to the agent (`--rounds`, 3 by default), and a failure that remains fails the build (exit 1).

`app/build.lock` records each statement's words, where it stands and the code that implements it. A
statement that has not changed and whose code still passes is not given to the agent again, so an
unchanged guide builds again quickly, and without `--agent` a build only checks. `app/README.md` says how
each kind of file is written. Served, a write that breaks a rule is a 422 with the statement's words and
its id.
