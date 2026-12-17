# A plan: a guide's web site, built by this toolkit

The owner, 2026-12-17: "The issue the IG publisher now is that it's very slow and requires a lot
of heavy dependencies. I'm hoping to be able to use my compiler and language oriented approach
with racket to do better but have all of the same powerful features." Before that: "a docs site
like the IG publisher but better and faster from an IG package"; Scribble was a first idea and is
not required.

So the goal is a replacement for the IG Publisher: the same features, from the same sources a
guide's author has today (sushi-config.yaml, FSH, resources, pages in Markdown with Liquid
includes), as one program with no Java, no Ruby and no terminology server needed, and fast —
built the way this toolkit builds everything: each artifact compiled once, the site a function of
the definitions, an unchanged artifact not built again. A published package is a second input:
any guide's site from its package alone.

The official tool's dependencies, as it runs: Java (publisher.jar), Ruby and Jekyll (the pages),
a template package, the dependency packages, and tx.fhir.org over the network (terminology). This
toolkit's: one standalone program (`build-tools.sh`), the packages, nothing on the network.

Nothing in this plan is built. Step 0 measures the official tool first.

## 1. The input: what a published package holds

Looked at in US Core 8.0.0 (`fhir-spec/hl7.fhir.us.core-8.0.0.tgz`):

- **Every artifact** (67 StructureDefinitions, 108 SearchParameters, 21 ValueSets, 5
  CodeSystems, 2 CapabilityStatements, an OperationDefinition) and the examples
  (`package/example/`).
- **Their narratives, as the official tool wrote them**: a profile's `text.div` already holds its
  tables (the Patient profile's is 70 KB of HTML). A package this toolkit packs from FSH has none
  (nothing here writes narratives yet).
- **The ImplementationGuide resource**: the guide's description, its dependencies, every resource
  it lists (432, with name, description and whether it is an example), and the page tree
  (Home, Conformance, Guidance, … each a file name and a title).
- `other/`: the official tool's validation summary, `spec.internals` (where each resource's page
  is), and in some packages OpenAPI and XML forms.

What it does NOT hold: the author's prose pages (their titles are in the page tree; their text is
in the guide's source repository), images, and the template.

## 2. The output: what the site shows

For every resource: a page with its narrative (given, or generated), its JSON, and views
computed from the definitions:

- **a profile or extension**: differential, snapshot, key elements and must-support tables, the
  dictionary of its elements, its bindings and constraints, the examples that claim it, what
  uses it;
- **a value set**: its definition and its expansion (offline, `fhir-tx`); **a code system**: its
  concepts;
- **a CapabilityStatement, OperationDefinition, SearchParameter**: their summaries;
- **an example**: its narrative, its JSON, the profiles it claims.

For the guide: a home page from the ImplementationGuide's description, the page tree (a page the
package has no text for links to the published one at the guide's canonical), an artifact index
by kind, the dependencies, downloads (the package itself).

"Better" (proposed; each the owner's to choose):
- **Search** across every artifact, element and code, in the browser.
- **Fast to build and to load**: a static site, one stylesheet, no Jekyll.
- **Cross-links** to the dependencies' own pages and to FHIR's core pages.
- **Two versions compared**: what changed in each profile between two packages of one guide.
- **Built from any package**, including one packed from FSH here (narratives generated then).

## 3. How it will be measured

There is no single tool to compare with on the same input: the official tool builds from sources,
not from a package. So two oracles, both committed before the site is built:

- **Content.** The published site of the same version on hl7.org (US Core STU8, IPS 2.0.1, mCODE
  4.0.0, SDC 4.0.0, CRMI 2.0.0). For each artifact page there, a normal form of what it states
  (its title, its elements with cardinality, type, flags, binding and short description; a value
  set's codes; an operation's parameters). Each page here must state the same, or the difference
  is under a named class; a page there with no page here fails the test.
- **Links.** Every link on every page resolves (in the site, or to an outside url that answers).
- **Time.** The site from the package here, against the official tool building the same guide
  from its sources on the same machine (`publisher.jar` and Jekyll both run here). Not the same
  input, but the same product: what a guide's author waits for.

## 4. Steps

0. **The official tool, run here.** Build a small guide and IPS 2.0.1 from their sources with
   `publisher.jar` and Jekyll; record what it needed installed, its time by phase, and what it
   wrote (pages, fragments, products, QA). Keep the published pages' normal form for the five
   guides. This is the baseline every step is compared with.
1. **A site from one package.** `raco fhir site <package> -o <dir>`: a page per resource with its
   given narrative and JSON, the artifact index, the home page and page tree. US Core 8 browsable
   end to end, every link resolving.
2. **Profile views computed** (`fhir/sd/structure`, snapshots): differential, snapshot, key
   elements, must-support, dictionary; held to the published pages' content.
3. **Terminology, operations, capability, search parameters, examples**; held the same way.
4. **Narratives** where a package has none, for the resource types the guides hold, held to the
   official narratives in the packages (they are the oracle for that step).
5. **The "better" parts** the owner chooses (search, version comparison).

## 5. Decisions for the owner

1. **The pages a package has no text for**: link to the published page (proposed), or leave
   them out. Generating prose is not proposed.
2. **Which look.** The HL7 template's layout (familiar to readers; its license must be checked
   before its assets are used) or a design of this toolkit's own (cleaner, nothing to license).
3. **Which "better" parts first** (section 2).
