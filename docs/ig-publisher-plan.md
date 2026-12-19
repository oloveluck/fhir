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

Built so far (2026-12-18): steps 0 to 2, most of step 3, the value sets' narratives of step 4,
and step 8 — `raco fhir-site build` (section 4's end has the command and its measurements, and
the page shell of this toolkit's own).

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

Decided (the owner, 2026-12-17): **JSON and FSH only**: a guide's resources in XML, and the XML
and Turtle views of the output, are not done. The HL7 templates (`hl7.fhir.template`,
`hl7.base.template`, `fhir2.base.template`) are CC0-1.0, so their layouts, includes and CSS are
used as they are. "The same" means the same content, structure and links in a normal form, not
the same bytes.

The official tool has a seam that splits the work in two, each half with an exact oracle in the
baseline run (fhir-examples `ig-site/baseline/`, the run's `temp/` and `output/`):

- the **Java half** writes `temp/pages`: a Jekyll site source. A page per resource and language,
  the template's layouts with `{{[id]}}` and `{{[type]}}` filled in; `_includes/` with the
  template's includes and 9,025 fragments; `_data/*.json` (resources, pages, structure
  definitions, artifacts, strings);
- **Jekyll** renders it with a small part of Liquid (tags `include` with parameters, `if`/`elsif`/
  `else`/`unless`, `assign`, `capture`, `comment`, `for`; filters `escape_once`, `replace`,
  `split`, `last`, `escape`, `markdownify`, `append`, `downcase`, `upcase`) and Markdown
  (kramdown).

0. **Baseline** (done, fhir-examples 60234c1): IPS 2.0.1 from its sources, 206–213 s, what it
   needed and what it wrote.
1. **The renderer, in place of Jekyll.** Liquid and Markdown in Racket, a page at a time, given
   the official `temp/pages` for IPS; held to the official `output/` page by page (normal form:
   the HTML's text and structure, links). Its time against Jekyll's 7 s.
   *As built* (2026-12-17; `fhir-site`, fhir-examples `ig-site/jekyll-compare.rkt`): Liquid is
   `fhir/site/liquid` (the tags, filters and lax forms the HL7 templates use), Markdown is
   `fhir/site/markdown` (a port of kramdown 2.6.1 with kramdown-parser-gfm 1.1.0 and its HTML
   converter, with the settings the IG Publisher writes into the only configuration Jekyll reads:
   toc levels 1–3, plain quotes, `<<` and `>>` left as typed), and a site source is rendered by
   `fhir/site/build`. Given IPS's `temp/pages`, all 1,553 pages Jekyll writes are the official
   ones in normal form; the other 8 (`qa*.html`) the IG Publisher writes after Jekyll
   (`written-after-jekyll`). The Markdown is held to Jekyll's converter run at test time
   (`fhir-site/tests/markdown-corpus.json`, `kramdown-oracle.rb`): IPS's 114 texts all, kramdown's
   own test texts 197 of 211 and GFM's 11 of 13, the 16 others under two named classes (Rouge's
   syntax colouring of a code block in a real language, which is not ported; `{::options}`, read
   and not applied). Rendering the whole IPS site takes 4.4 s against Jekyll's 7 s (it took 14–16
   s until what `{% raw %}` holds, the pre-rendered fragments, was kept as bytes from file to
   page: 440 MB that were decoded and searched as text). No Ruby at run time.
2. **`_data` and the page stubs**, from the guide's resources: held to the official `_data/*.json`
   and stubs. Then the renderer gives a site with every page, whose fragments are still the
   official ones.
   *As built so far* (2026-12-17; `fhir/site/template`, `fhir/site/pages`, `fhir/site/data`,
   fhir-examples `ig-site/data-compare.rkt`). Read from the template's stylesheets and the IG
   Publisher's own Java source (HL7/fhir-ig-publisher at the commit its jar was built from), the
   files are made from the guide's resources, its ImplementationGuide and the core package. For
   IPS 2.0.1, info, artifacts, artifactsTable, stringsArtifacts, canonicals, structuredefinitions,
   languages, stringsBase, questionnaires, pages, resources and fhir are the official files, value
   for value. The HTML of a definition's description in resources.json and fhir.json is not
   kramdown's: the publisher writes it with commonmark-java 0.21.0 through HL7's MarkDownProcessor,
   which is ported too (`fhir/site/commonmark`), held to that class run at test time (Java, the
   publisher's jar): IPS's 73 descriptions, the CommonMark spec's 652 examples, the tables
   extension's 8 and commonmark-java's 35 regression files, each through both of the class's
   entries, all the same. What only the publisher's run knows is classed, not made: when it ran (the date a
   definition that states none is given, fhir.json's genDate), which tool, the error count, the
   git remote, its terminology server, the dependency versions its package cache resolved, and
   the guide's own file by its absolute path. The definition as the publisher publishes it
   (`published-resource`) is explicit: the guide's metadata by its apply-* parameters, a date and
   status where it states none, and the guide's maturity and standards status by propagate-status,
   marked as inherited. related.json (the guides the IG names in `related-ig`, read from each
   one's package manifest) is the official file too: all 13 `_data` files.
   *And the page stubs* (2026-12-17; `fhir/site/stubs`, fhir-examples `ig-site/stubs-compare.rkt`):
   the files under `temp/pages` that the IG Publisher writes for each narrative page (an include
   of the page template, by the guide's `template-html` and `template-md` parameters) and for
   each resource (each page its kind's configuration names — base, definitions, mappings,
   testing, examples, history, AI view, a format view — the layout with the resource's type, id
   and language put in), in each language's folder with a redirect at the root. Read from
   PublisherGenerator (makeTemplates, genWrapper, applyPageTemplate, makeLangRedirect) and
   IGKnowledgeProvider (findConfiguration, getProperty, doReplacements). For IPS all 1,316 this
   toolkit writes are the official files byte for byte, at the first run, in 0.4 s; the 470 the
   official tool writes and this does not are the XML and Turtle views (468, not made by
   decision) and the template's own `searchform.html` (2, copied as it is). What is still the
   official tool's before the renderer has a whole site: the fragments in `_includes` (step 3)
   and the resources' JSON views with their narratives (step 4).
3. **Fragments, kind by kind**, in the order the pages include them: the resource header and
   narrative; for profiles the differential, snapshot, key elements and must-support tables and
   the dictionary; value sets and code systems; the rest. Each held to the official fragment
   in normal form, every difference fixed or named; a coverage table (`fhir/kernel/feature-table`)
   with a row for every fragment kind the official tool writes.
   *As built so far* (2026-12-17; `fhir/site/fragments`, `fhir/site/fragment-features`,
   `fhir/site/definitions`, `fhir/site/phrases`, `fhir/site/xhtml`; fhir-examples
   `ig-site/fragments-compare.rkt`). The words are the publisher's own (its
   rendering-phrases.properties, vendored as its jar carries them, formatted as
   java.text.MessageFormat formats them) and its HTML is written as HL7's XhtmlComposer writes it.
   The coverage table has a row for each of the 181 fragments the publisher's generator writes
   (111 per resource, 9 named before the resource's id, 61 of the guide), read from its source
   (`fragments/publisher-fragments.rktd`, by fhir-examples' `ig-site/publisher-fragments.rkt`):
   17 made, 158 not yet, 6 XML or Turtle views not made by decision. Made, for IPS 2.0.1 each the
   official file byte for byte, 2,028 files in under 100 ms: maturity, status, validate, history
   and contained-index (every resource); for each profile its header, crumbs, typename,
   experimental-warning, other-versions, uses, ctxts and sd-use-context, and the publisher's own
   placeholders for shex and json-schema; and the summary table of every canonical resource
   (summary-table, and `summary` for the kinds whose summary is that table: value sets, actors,
   the operation's placeholder). The table's Committee row is the guide's work group, which the
   publisher writes onto each definition that is no example when the guide asks (`apply-wg`:
   now done by `published-resource`), linked into the terminology package its cache resolved
   (run-specific, as in step 2). The table's "Source Resource" links name every format the
   build writes: the comparison passes XML, JSON and Turtle as the official run wrote them; this
   toolkit's builds write JSON alone, so their tables link JSON alone. `uses` turned on how the publisher holds a definition:
   IPS asks it to pin every canonical (`pin-canonicals: pin-all`), so a profile's `type.profile`
   carries `|2.0.1` and never names a profile's bare url — the publisher writes no "refer to this
   profile" line at all, and neither does this (`definitions.rkt` `pinned`). What these do not do
   yet: a description's `[[[links]]]` and links relative to the core specification (a header with
   one is not made), an index of contained resources, the guide's Provenance history, an
   extension's context limited to FHIR versions. Every IPS kind not made is a row of the table
   (`fragments-compare` checks it).
   *The profile tables, first: the snapshot table* (2026-12-17; `fhir/site/profile-table`,
   `fhir/site/table`, `fhir/site/txcache`; fhir-examples `ig-site/profile-tables-compare.rkt`).
   The publisher's StructureDefinitionRenderer and HierarchicalTableGenerator, ported: drawn from
   the snapshot the run published, IPS 2.0.1's 32 snapshot tables are the official files line for
   line, 15,647 of 15,647 (as first measured 1,311). Read on the way, each a rule of the
   publisher's: the element rows, flags, cardinality and types (a type is linked only when its
   definition derives by specialization; a canonical with no target is still a reference type);
   the description (markdown in a binding read through the publisher's CommonMark into pieces;
   a binding's additional bindings and obligations as tables; a complex fixed or pattern value
   as JSON in its type's order, a code's display as a flyover; min and max values; examples;
   constraints by whose they are; slicing notes; a logical model's "can be the target" line; the
   type-profile mark the snapshot carries). Two things the publisher asks a terminology server
   (a code's display, a value set it fetched) are read from the guide's `input-cache/txcache`
   when it is there: that folder is what a guide keeps so a build needs no server, and IPS's was
   written by the official run, not committed by IPS. Every extension and code the table reads is
   a generated name (`ext:`, `code:`); `fhir-site/tests/site-spec-driven-test.rkt` holds it, its
   few allowed literals each with a reason.
   *Then the differential, and both as fragment kinds* (the same day). The differential table is
   the differential supplemented as the publisher supplements it (a root when it has none, the
   ancestors it skips: `SnapshotGenerationPreProcessor.supplementMissingDiffElements`), each row
   pointed at the snapshot element it became; what a row does not state (a flag, a bound, its
   types, its short) is that element's, drawn faded, and an element whose documentation the
   profile states carries "Other Changes: documentation". The publisher marks a value equal to the
   base on the processed COPY of the differential, which it does not render, so nothing a row
   states is faded; that is why the rule is "stated or inherited", not "changed or not". IPS: 32
   of 32 differential tables the official files line for line (4,118 lines; 367 before the
   supplement and the pointer). `snapshot`, `snapshot-all`, `diff` and `diff-all` are fragment
   kinds of `fhir/site/fragments` now (the `-all` ones are the same tables under the publisher's
   other anchor prefix), drawn from the snapshot the Site gives (`site-snapshot`) with the
   terminology answers it gives (`site-code-display`, `site-fetched-value-set`): 256 of 256
   fragments the same as the official run's.
   *The key-element and must-support views* (the same day; `fhir/site/profile-views`). The
   publisher's selections, ported: the must-support elements and their ancestors (an ancestor
   shown only for what it holds greyed out, with no binding or constraint; examples dropped; none
   drawn as must-support), and the key elements (what a constraint says something about: required,
   sliced, stated in the differential, a narrative, a bound changed from the base, a fixed,
   pattern or range, a binding changed, two of the publisher's significant extensions — the others
   it lists name no published extension). One rule found by reading a difference: the base the
   publisher compares a binding with is the core definition as its loader holds it, which pins a
   binding to one of the core's own value sets to `|4.0.1` (so a published profile's pinned copy is
   no change) and leaves a terminology.hl7.org one unpinned (so `v2-0916|3.0.0` is). IPS: all
   eight views (`snapshot`, `diff`, `snapshot-by-key`, `snapshot-by-mustsupport`, each with its
   `-all`) 512 of 512 fragments the same.
   *The bindings and obligations views* (the next day). The same four views in the publisher's two
   other table modes (its `initCustomTable`, `scanBindings`, `scanObligations`,
   `genElementBindings`, `genElementObligations`): the Name column, then a column for each binding
   strength and additional-binding purpose some element uses (in the renderer's fixed order), or for
   each actor an obligation names ("All Actors" first, then Java's HashSet order); a cell the value
   sets or obligations of that column; in the obligations mode an element with no obligation,
   itself or below, has no row, and one obligation is drawn without a list only when no element
   names one actor twice. Such a table is written as the generator writes it outside its XHTML mode
   (links not marked no-external, ancestors joined by " / " for a screen reader:
   `fhir/site/table`'s model says which). IPS: the 256 bindings fragments the same, 248 of the 256
   obligations fragments; the 8 are IPS's Coding profile, which the publisher draws as if an element
   named an actor twice, though its published JSON (and its FSH) names each once: what the
   publisher held in memory then is not what it wrote. The `obligations` table (the snapshot's,
   under another prefix) and a table for each actor the guide defines
   (`obligations-actor-<actor>`): the publisher draws those with its actor list cut to the one
   actor, which only that actor's obligations pass (`addObligation`), and with a renderer bound to
   the table's own prefixed context — so their anchors carry the prefix twice, and the check that
   reuses a slicer's row compares a prefixed id with a bare path and never agrees: every slice
   gets a "Slices for" row there. Both kept as the publisher writes them. IPS: 188 of 192 per-actor
   fragments the same, 124 of 128 `obligations`; the rest the Coding profile again.
   *The constraints* (`fhir/site/profile-invariants`: invOldMode, its ConstraintInfo and
   ConstraintKeyComparator as written — the comparator drops a character before comparing two
   keys' stems). `inv`, `inv-key`, `inv-diff`: 384 of 384 fragments the same on the first run. A
   constraint's requirements are written as text (the publisher renders them as markdown; no IPS
   constraint has any).
   *The terminology bindings* (`fhir/site/profile-terminology`: tx, txDiff, txItem,
   txValueSetCells, additionalBindings, showVersion through ResourceRenderer's
   renderVersionReference, getSourcePackageName and presentVersion, read from their source). A
   row a binding and one for each additional binding (the max and min value set extensions, the
   additional-binding extension); a value set's version as stated (`|v`), as this guide's, as a
   package's or as the terminology server answered; its source as the core specification, this
   guide, a package by its name and major.minor version, or the server's host; the
   documentation's markdown read back into the table as the publisher's XhtmlNode.markdown does
   (`parse-xhtml-fragment`). A definition now keeps its package's manifest, which the source cell
   reads. In the differential view an element points at what it derives from, so its value set's
   link is in the unchanged style. `tx`, `tx-key`, `tx-must-support`, `tx-diff`,
   `tx-diff-must-support`: 320 of 320 the same (as first run, 254; the 66 others were that style).

   *The data dictionary* (`fhir/site/profile-dictionary`: the publisher's dict, generateElementInner
   and its helpers, read from their source). A table of each element's rows — slice name,
   definition, short, comments, cardinality, binding (with the additional bindings in full, as
   render(…, fullDoco) draws them), types and their profiles, modifier, must-support, obligations,
   XML form, summary, requirements, aliases, limits, fixed and pattern values, examples, invariants,
   LOINC and SNOMED codes, mappings — in five views: the snapshot, without what it prohibits, the
   differential (each element beside the base's), the key elements (beside the core resource's),
   the must-support elements. What the dictionary reads from the core package as data: its
   mapping spaces (`other/mappingSpaces.details`, the links of a mapping's name) and its page list
   (`other/spec.internals`: the publisher makes a relative link of any markdown it shows absolute
   when the page is the specification's). Two things the publisher does to the core definitions
   it loads, measured by what they change: a canonical of the specification's own is pinned to its
   version (`|4.0.1`), and a relative link is made absolute only for the pages HL7's own list names
   (`ProfileUtilities.BASE_FILENAMES`, in the tool's code, kept as `publisher-base-pages.rktd` with
   its provenance). `dict`, `dict-active`, `dict-diff`, `dict-key`, `dict-ms`: 378 of 384 the same
   (as first run, 0: the first causes were a line break put before every row, a missing value read
   as `false`, the mapping spaces read from the wrong path). The 6 others are the three logical
   models' key dictionaries (each in two languages): the publisher compares their root with a
   `Base` definition its R4 context holds and no R4 package states. The classic mappings
   (`maps-classic` and its three views: a table for each mapping the profile declares, each
   element's map and comment): 256 of 256.

   *What uses a definition* (`sd-xref`: StructureDefinitionRenderer.references, read from its
   source). Profiles built on it, that draw in its obligations, impose it or comply with it, that
   use it as a type's profile or a reference's target; the guide's resources that claim it or
   carry it as an extension (named as the publisher names them: a resource's own `name` when it
   is text, else `Type/id`); search parameters over it as an extension; capability statements
   that name it — five links shown, the rest behind a button, then the link to the IG statistics.
   The four extensions it reads are generated into the tools catalogue. 64 of 64 the same (as
   first run, 62). And four that are empty or a sentence for every resource of IPS: `sd-changes`
   (only with an earlier version named), `adl` and `adl-all` (only for a profile made from an
   archetype), `idempotence` (an OperationDefinition's `affectsState`): 194 of 194.
   *The profiles a profile leads to* (`span`, `spanall`: generateSpanningTable): the profile, and
   under it a row for each element whose reference's first target is a profile of the guide, with
   the cardinality its ancestors give it, drawn by the same table generator as the profile
   tables. 116 of 116 (as first run, 0: the rows were written without the generator's line
   breaks).
   *The intellectual property a resource uses* (`ip-statements`, every resource:
   IPStatementsRenderer, `fhir/site/ip-statements`). Every Coding and Quantity in the resource,
   the value sets a profile, operation or questionnaire binds and a value set composes; for each
   code system its copyright as the publisher writes it (markdown, one paragraph's content, its
   web addresses made links as its composer does). Seven statements the publisher writes from its
   own code (SNOMED CT, LOINC, NUCC, CPT, ATC, ISCO, EDQM) are kept with their provenance in
   `publisher-copyrights.rktd`. 232 of 232 (as first run, 122). Reading the causes changed two
   things the other kinds share: which package's copy of a code system a url means (a package's
   copy of a definition under its own canonical — the terminology package's — over the core's; a
   code system no package owns that the core carries, the core's), and the context of the
   comparison (IPS's dependency IPA brings the terminology package 6.2.0, which holds LOINC's and
   UCUM's code systems; 7.5.0 does not). And a code system the terminology server supplied
   (`cs-externals.json` in the guide's tx cache) is read beside the value sets it supplied. No
   other kind moved. *The element view* (`eview`, `eview-all`): for a type the publisher groups
   none (its own package, hl7.fhir.pubpack, `other/resource-groupings.json`, groups four), its
   sentence: 44 of 44; the 20 grouped tables after, below.
   *What uses a value set* (`xref`: ValueSetRenderer.xref): the guide's value sets that include
   or exclude it, its profiles that bind it in their differential, questionnaires that offer it,
   plans whose triggers filter by it, each kind by url, else the sentence that it is not used
   here; and a value set's or code system's `changes` (empty, as `sd-changes`): 72 and 72 of 72.
   *The search parameters of a profile's type* (`search-params`: searchParameters): every search
   parameter in the context whose base is the type, one a code (the guide's own over another
   package's, else the one of fewer bases), sorted, its description's markdown with links to the
   specification made absolute: 38 of 64 the same, and the other 26 one cause. The publisher keeps
   every version of a url it loads (the core package's, the extensions package 5.3.0 IPS names and
   5.2.0 IPA names) and keeps the first of equals in the order of a Java hash set of objects
   (CanonicalResourceManager's `allResources`, no hash of its own): for IPS it chose 5.2.0's
   `researchStudy` and `mothersMaidenName`, 5.3.0's `age` and the core's `birthOrderBoolean`. That
   order cannot be reproduced; here the newest version is chosen.
   *A profile's summary* (`summary` and `summary-all`: StructureDefinitionRenderer.summary): over
   the differential below the root, the elements required (nested when an ancestor in the snapshot
   is optional), must-support, fixed and prohibited; the profiles its types and references name and
   the extensions it uses (pinned as the guide asks: a pinned core resource is listed, since the
   publisher's look-up of a type by name does not read a version); its slicings; its maturity. Two
   ways the publisher writes it that are followed as they are: a slicing's sentence is a plural
   phrase given the count first ("The element 1 is sliced based on the value of
   Observation.category"), and every required element of a specialization counts as nested (its
   differential's elements carry no snapshot pointer). 144 of 144 and 64 of 64 (as first run, 80
   and 0). An extension's own summary is not made: no guide compared here has one.
   *The grid* (`grid`: StructureDefinitionRenderer.grid, HierarchicalTableGenerator.generateGrid):
   the snapshot's root and, below each row, its must-support children, in a bordered table that is
   not "active" (no row ids, roles or expand actions; the plain join images, not the `-open` ones)
   with the screen-reader trail of ancestors. Two of the publisher's ways read from its code and
   followed: a name is never bold (the test asks `isPrimitive()` of the type REFERENCE, which no
   type reference is), and a binding's description is markdown cut into pieces as a definition is,
   so it ends in two breaks. 64 of 64 (as first run, 6).
   *The profile as annotated JSON* (`pseudo-json`: StructureDefinitionRenderer.pseudoJson,
   `fhir/site/pseudo-json`): ported as written, its slips with it (a value set the run found is
   linked as the core specification's `null.html`, its render file name being unset; `// sliced
   by` takes the "any order" phrase when the slicing is ordered; a complex extension says "Not
   handled yet" twice; a pinned core target is plain text, since the look-up of a type by name
   reads no version). A value set counts as found when the guide's context holds it or the
   guide's txcache does (the run asked a server for DICOM's CID 29). 64 of 64 (as first run, 8).
   *A profile's mappings* (`maps`: StructureDefinitionRenderer.mappings over core's mappings mode,
   `fhir/site/profile-mappings`): three tables — to the guide's own structures, to others the context
   holds, to what no structure stands for — each the profile table in its mappings mode: a column a
   mapping with a line on its left, named and linked by the mapping space the core package
   describes (or the tools package's `mapping-reference`, generated), checkboxes above the table
   when there are several, a row of the mappings' comments, a cell's map with its line breaks. The
   tables (`fhir/site/table`) gained what that needs: a cell's left line, a heading's anchor,
   column toggles. 64 of 64 at the first run. Not drawn: mappings a ConceptMap states, and
   reversed, those a structure outside the guide states to it (none in a guide compared here).
   *The grouped element view* (`eview`, `eview-all`: core buildElementTable and ElementTable,
   `fhir/site/element-table`): the publisher's groups for the type, in its priority order; under
   each, the elements the profile's differential says something definitional of (itself or below),
   a leaf (of a datatype) with the cardinalities of its children, else its own children nested;
   each with its short description, cardinality and type, its definition and comment, and its
   constraints by path then kind — types, profiles, targets, bindings, fixed and pattern values
   (a coding by its system's name and the code's page), ranges, lengths. A bound value set says
   how many codes it has, or lists them when six or fewer: that needs its expansion, which the
   publisher makes itself or asks its server for; the server's answers are in the guide's
   txcache (`fhir/site/txcache` reads its whole-value-set expansions), and the rest is expanded
   here by fhir-tx over the build's definitions (`fhir/site/expansions`, loaded by name). The
   tables (`fhir/site/table`) gained the layout it needs: a heavier border, headings for screen
   readers alone, no tree lines (every tree image a blank), a cell's inner table and least width,
   a row's silver top line. And the tools package's `view-hint` is generated (a type's hint that
   it is drawn as a leaf). 64 of 64 and 64 of 64 (as first run, 44 and 44: the unsupported
   sentence alone; then 60, the last four a code's display looked up in its code system).
   Drawn from this toolkit's own snapshots too (below, after the JSON tab).
   *The class table* (`class-table`: the publisher's classTable): the profile's type in bold (in
   italics when abstract) beside the type it is built on, its description, and the differential's
   top elements flat (the tables' `generate-attribute`), written as XML. The composer
   (`fhir/site/xhtml`) gained the publisher's rule for inline elements (b, a, span, code …, and a
   value's `div` marked so, `not-pretty`): what is inside one is written on one line, unindented.
   64 of 64 (as first run, 0: the composer's layout alone, then a base type's name and a coded
   value's title); every other kind unmoved.
   *A value set's logical definition* (`cld`: the publisher's ValueSetRenderer.cld, which renders
   a copy of the value set with no expansion; `fhir/site/valueset-render`). The narrative the
   renderers write: the header (the resource's anchors and a box of what `meta` says, its
   profiles by title and version), then each include and exclude — its code system linked where
   it is known (a package's page, a terminology server's address, the publisher's table of
   external systems), the version stated or found (the renderers' seven cases), the codes it
   lists with their displays and definitions (from the value set, else the code system, else what
   the server said), its filters (a code the filter names with its display) and the value sets
   it imports. The source read is the renderers' newer copy the publisher runs
   (`org.hl7.fhir.services.renderers`, beside the older `r5.renderers` it also carries). The
   value set is as the publisher holds it by then: under `pin-canonicals: pin-all` each include
   that names no version takes its code system's (`definitions.rkt` `pinned-value-set`:
   PublisherBase.checkValueSetVersions), and its profiles are pinned. And the core extension
   for a listed code's definition is generated. 72 of 72 (as first run, 4: the pins, then the
   definitions column, then a server's code system linked at its address and its codes at its
   page).
   *A value set's expansion* (`expansion`, `expansion-oids`: PublisherGenerator asks
   `expandVS(hierarchical, the page's language)` and renders a copy with no compose for an end
   user, the local anchors prefixed `x`; `fhir/site/valueset-render` `valueset-expansion`). The
   expansion is the server's answer the guide's cache keeps for exactly that request
   (`txcache-expanded-value-sets`: hierarchical, the language, the url) with the server's name,
   else expanded here by fhir-tx and marked as the publisher marks its own ("performed
   internally": `expansions.rkt` `make-page-expander`, each code system's version said once as a
   `used-codesystem` parameter). The renderer's parts, each from its source: what the expansion
   used (expRef: SNOMED CT's edition by module and date, LOINC's release, a definition at hand by
   title and version linked to its page, else a system's name — DataRenderer.displaySystem — and
   version; each with its copy button), its notes (the unclosed mark and reason, an
   OperationOutcome it contains, in a bootstrap panel by severity), how many codes (the total, or
   that only a selection is shown), then the table — a level column when codes nest, each row
   anchored `x-<system>-<code>` (makeAnchor's escaping), the code linked as the code-system
   renderer links it, a definition column when the code system defines one (as Markdown when the
   code system says so or a definition probably is: MarkDownProcessor.isProbablyMarkdown, its
   relative links resolved against the code system's page), the expansion's properties, another
   display in the page's language ("Other Display (English)", from the languages value set), and
   the coding to copy as JSON and XML with the version the expansion used. The composer gained
   text that is empty and kept (`empty-text`: `<td></td>`, as addText("") writes it). Three
   extensions are generated (toocostly, translation, codesystem-use-markdown); two the server
   writes are in no package and are read by their urls (allowed, with that reason). 70 of the 72
   value-set files (as first run, 54): every value set but one — results-radiology-component,
   which the server expanded in a request the cache does not keep and which cannot be expanded
   here (LOINC and SNOMED CT).
   *A profile's expansion* (the other 64 files of the kind: the igtools renderer's `expansion`
   and `genElement` over HL7's profile model, PEBuilder; `fhir/site/profile-expansion`). The
   profile model is read as data over the snapshots: a node an element, each named slice, type
   slice and extension a node of its own (an extension's children its definition's, a complex
   extension's its sub-extensions), names made unique as the builder makes them, Element.id and
   Element.extension left out (its NONE policy), the children of a node its own snapshot's else its
   type's definition's — and a node is opened only when it was read from a definition that is not
   FHIR's own (isProfiled), so the guide's datatype profiles and extensions are drawn inside the
   profile. A row's flags, cardinality, type (a choice of several types a row for each, their
   children under the element, as the renderer puts them) and the summary's description cell.
   What stops the builder stops the table, and its message is the fragment ("Error: Unable to
   resolve profile null" for a logical model of one element). The table draws its images inline
   (`set-model-inline!`, `fhir/site/table-images`): the publisher's own from hl7.fhir.pubpack, the
   tree lines made as its generator makes them (an 800 by 2 image, RGBA, unfiltered, deflated by
   zlib at level 4: ImageIO's PNG writer) — byte for byte — and kept as it keeps them, by a row's
   indents alone for the whole run (`current-tree-images`), so the first row drawn with an indent
   list fixes its image. The publisher writes its own temporary folder before each tree image
   (`url(<temp/pages>[/<lang>]data:…)`), which the comparison writes as `url(data:…)`. An
   obligation drawn from another definition than the profile shows its Source (the published
   snapshot's `snapshot-source`, generated in the tools catalogue): the expansion found it, and the
   regular tables draw it too. 64 of the 64 profile files (6 at the first run), 134 of the 136 of
   the kind.
   *A resource's JSON tab* (`json-html`; `fhir/site/json-html`: the element model's JsonParser
   writing into igtools' JsonXhtmlRenderer, read from both). Each element in its definition's
   order, its name a link to the definition its base names (resolveProperty: down the chain of
   constraints to the type, `datatypes.html#Meta#Meta.profile`; an element that holds a resource
   linked as that resource's root), a primitive's `_name` after its value, a reference, url, uri
   or canonical followed by a link to what it names, strings escaped as escapeJson then
   escapeXml, Prism's class when the resource's XML (counted, `xml-size`: attributes first, a
   value as `value="…"`, no indentation) is under 16,384 bytes. As a renderer it gives the
   official fragment for all 115 resources the official run published when given that run's
   JSON. The site renders the resource as the build writes it: the maturity and standards status
   it carried from the guide written as extensions marked `conformance-derivedFrom` the guide
   (generated in the tools catalogue), its canonicals pinned as the guide asks — in the order the
   publisher loads definitions (by type, `metadataResourceNames`, then file name), since it pins
   to what it has loaded: `…-component` does not pin `…-observations`, a CapabilityStatement pins
   the profiles; a value set's imports alike —, the made `Base` at the core's version, the
   guide itself as published (`published-guide`: no page markers, the parameters R4's
   guide-parameter-code lacks as ig-parameter extensions), a profile with what generating its
   snapshot makes (the snapshot, inherited mappings, the differential's root), and the narrative
   the build writes (the Site's `narrative`: the official run's until step 4 makes them). A
   language's copy is the resource switched to it (it and the resources inside it but contained
   ones say `language`; the fragment differs per language, `per-language`). 208 of the 236 (38 at
   the first run). What is left is step 4's: four Bundles whose entries get generated narratives,
   the `-en` copies whose generated narrative is made again in the language, and three
   ActorDefinitions, an R5 type the publisher shows through R5's definitions.
   *Drawn from this toolkit's own snapshots* (`fhir/site/snapshot`, `published-snapshot` and
   `snapshot-extensions`). Every table above was first drawn from the snapshot the official run
   published; a profile's snapshot is now this toolkit's own, made from SUSHI's differential by
   the generator the validator uses (`fhir/sd/snapshot`), with what the publisher adds over a
   snapshot added here. Those rules were read from the publisher's core library at the version it
   runs (org.hl7.fhir.r5 7.0.10: ProfileUtilities, ProfilePathProcessor, TypeProfileRootMerger,
   PackageHackerR5, fetched at that tag), and enter the generator through one seam
   (`current-differential-merger`, how a differential element is laid over the element it
   constrains):
   - a datatype profile's root is merged before the differential, and each type profile is
     marked with how much of its root the element carries (`type-profile-constraints`);
   - a new slice of a resource or extension element starts from the profile's root: for a
     resource its cardinality (marked partial) and no invariants; for an extension the root's
     own constraints;
   - the loader's corrections: `Resource.id` typed `id`, a SimpleQuantity's sqty-1 in the
     correction's own words, a type slicing on a choice closed and unordered, mapping maps
     trimmed;
   - a relative link inherited from a base made absolute at the base's web root;
   - an extension element with slices inside a slice sliced by url and documented as "An
     Extension"; a slice typed by an extension given the root's conditions;
   - what a datatype's elements do not pass on (as for a parent's) left out of the elements
     dived into;
   - an additional binding kept as its parts alone (the publisher holds R4 as R5, where it has
     no value);
   - each obligation marked with the profile that stated it (`snapshot-source`);
   - the snapshot naming its base's version (`snapshot-base-version`).

   With them, from our own snapshots, every kind is the same as from the official run's: the
   full census is identical kind for kind (`FRAGMENTS_SNAPSHOT=own` in fhir-examples'
   `ig-site/fragments-compare.rkt`), the profile tables and dictionaries 64 of 64 and 96 of 96, the JSON tab
   208 of 236. As first drawn, before these rules: the snapshot tables 6 of 64, the dictionaries
   16 of 96, the JSON tab 157. Three gaps of the generator itself showed, and are fixed in
   `fhir/sd/snapshot`: a slice named inside a datatype element dived into was built from the
   differential alone (no constraints, no definition); an extension element with slices inside a
   slice had no slicing; and dived elements kept the marks a datatype does not pass on. The
   snapshot conformance suite compares more elements now (cardinality 556 of 558, types 275 of
   276; it was 476 of 478 and 235 of 236), with the same misses. The whole census takes 116 s either way.
   Logical models are drawn from this toolkit's snapshots too. R4 has no StructureDefinition for
   Base, and the publisher's context makes one when no package has it (BaseWorkerContext
   .finishLoading, ProfileUtilities.makeBaseDefinition): one element, 0..*, no modifier, nothing
   else. A logical model built on Base (directly, or on another that is) has its root laid over
   that element, and its snapshot names Base's version, the context's FHIR version
   (`fhir/site/snapshot`'s `on-made-base`; `fhir/site/definitions` gives the made Base that
   element, so a dictionary compares a root with it: the three IPS logical models' `dict-key`
   now 64 of 64).

   *The gaps after it, read by cause* (each with the publisher's source where it decided):
   - `expansion` and `expansion-oids`, 136 and 72 of 136 and 72. One value set
     (results-radiology-component) was not in the server's kept answers: the publisher expanded
     it itself, include by include (an import as that value set's own answer; DICOM's codes from
     the core package; LOINC's and SNOMED CT's includes sent alone and kept as `<url>-inc-<i>`),
     at most 1,000 codes, the total every code the parts gave (1,037). `fhir/site/expansions`
     composes it the same way when nothing else answers (`composed`; `txcache-include-expansions`
     reads the per-include answers).
   - `search-params`, 38 of 64, and not changed: the 26 others each list one parameter whose code
     two packages define (the extensions package 5.2.0, which IPA depends on, and 5.3.0, which
     IPS does; or R4's own copy), all with the same number of bases. Which the publisher shows is
     the order of a Java hash set of objects; this toolkit takes the newest.
   - the twelve obligation kinds, 62 of 64 each, and not changed: the two are Coding-uv-ips
     (and its `-en` copy), where the publisher wraps each cell's one obligation in a list. Its
     rule (StructureDefinitionRenderer.scanObligations: lists when an element names one actor
     twice) gives no lists over the snapshot it published, and no other IPS profile differs; the
     duplicate is in the publisher's memory when it draws that table, not in anything it wrote.
4. **Narratives** for resources that have none, held to the official ones.

   *Measured first.* Every narrative of IPS 2.0.1 is the publisher's own: none of the 118
   resources SUSHI writes has one (33 + 3 value sets, 32 profiles, 13 Observations, 25 other
   resources of 19 types, three ActorDefinitions, one each of CapabilityStatement,
   ImplementationGuide and OperationDefinition; five Bundles keep none and their entries get
   theirs). The `html` fragment is that narrative as the page shows it: for 42 resources the
   narrative without its header line, for the canonical resources a rendering again (a value
   set's is its `cld` narrative, a profile's its differential table in the narrative's mode:
   prefix `X`, links to the definitions page, non-breaking spaces), for a Bundle the document it
   is.

   *As built so far.* The `html` kind: a value set's drawn by `valueset-render` (its box saying
   the language in a language's copy), any other's the narrative the build writes without its
   header line, 146 of 236 the same. Differing, 4: DiagnosticReport's heading is a level lower
   when drawn for the page (two), and two `-en` copies the publisher makes again in the language
   (Flag's attributes written in another order; Immunization's, whose author wrote it in French,
   generated afresh in English). Not made, 86: profiles (64) and the capability statement,
   guide, operation definition, actors and Bundles (22), whose renderers are not here.
   *The value sets' narratives are this build's own* (2026-12-18): the narrative written into
   each value set (its `json-html` and the published JSON) is `valueset-render`'s, with the
   header line a written narrative begins with and none of the page's `data-fhir` marks; its
   status is `extensions` when a listed code has a definition, a comment or a standards status,
   or an include is expanded by rules (ValueSetRenderer.genInclude), else `generated`. json-html
   208 of 236, as when the narratives were copied from the official run, now with all 72 value
   set copies made here.
   *Every other narrative the publisher generates is this build's own* (2026-12-18;
   `narrative.rkt`): a resource with no narrative of its own, of a type the publisher draws by
   its profile-driven renderer, or a patient, practitioner, practitioner role, organization or
   diagnostic report (the renderers of their own, ported), gets the narrative written into its
   JSON, its download and its `html` fragment: the definition order of its type, each element by
   the rules the IG Publisher's `ProfileDrivenRenderer` and `DataRenderer` follow in technical
   mode (simple values as a line, a list of complex values as a table, the rest as a block),
   codes with their displays and links, references by the target's summary and page, naming
   systems by the package that holds them. Held, before it was wired in, to the official run
   resource by resource (a scratch harness over IPS's 39 such resources): 38 the same byte for
   byte, the narrative's status the same for all. The one left is a link to a naming system
   that two loaded terminology packages both define: the publisher's choice between them is the
   iteration order of a Java `HashSet` of objects with identity hash codes (CanonicalResourceManager's
   `allResources`), which nothing reproduces from one run to the next; this build takes the
   package loaded last. In the site: the `html` fragment the same as the official run's for 144
   of 236 (the differences are the language copies' attribute order and one report's heading
   level, both older than this, and that link). A bare build lacks none of these narratives (it
   lacked 39). *A Bundle's entries* get theirs too (`with-entry-narratives`): each begins with
   the entry's anchor `Type_id`; a generated one writes a month as the technical mode does
   (`uuuu-MM`, where the page's own resource has `MMM uuuu`); an entry's own narrative is read
   and written again with the anchor put first; a reference to an entry links to its anchor on
   its Bundle's page — a full url to the first of the guide's Bundles that holds it (the
   publisher's resolver: two IPS Bundles share entries), a relative one to the referring
   Bundle's entry whose full url ends with it, the anchor the url with `-` for `:` for a urn,
   else `Type_id`. IPS: 98 of the 99 entry narratives the official ones byte for byte; the one
   left is a Consent, whose renderer of its own (a hierarchy table of its provisions) is not
   ported. The language copies now write again every narrative inside a resource (a document's
   section texts too) and leave out an inner element's `xmlns` that repeats its parent's, as the
   publisher's parser and writer do. JSON tab: 226 of 236 (218 before), the rest the three
   actors (both copies), the Bundle with the Consent and the naming-system link. Not yet made
   here: the narratives of the types with renderers of their own that are not ported (a code
   system's, a questionnaire's, a list's, a consent's …).
5. **QA report and link check**, from the validator.
6. **Products**: the package, zips, spreadsheets, Schematron (no XML or Turtle).
7. **More guides**: mCODE 4.0.0 and US Core 8, each with its own baseline.
8. **Incremental builds**: an unchanged resource is not rendered again. *Done* (below, "One
   command, worker processes, incremental builds").

At the end of step 3 the whole site is this toolkit's own, from FSH and JSON to HTML, with
nothing of Java, Node or Ruby.

**Speed, measured** (2026-12-18; the owner: "I think it's still slow to build and render an IG
site? This was the main issue with the current one"). IPS 2.0.1 on one machine (4 cores), each
part timed by itself, the code before (e5872b9) and after:

| part | before | after |
|---|---|---|
| reading the guide's context (packages, definitions, terminology cache) | 30 s | 6–8 s |
| fragments (6,960 files) | 105 s | 14–16 s |
| pages (1,788, Liquid and Markdown) | 2.9 s | 2.1 s |
| the official IG Publisher, whole run | 206–213 s | |

Every fragment and every rendered page is byte-identical before and after (compared file by
file). What was slow, each found by a profile, none an algorithm of the publisher's: work
repeated per use that depends on less (a value set's expansion asked for every row whether its
code system's definitions are Markdown, walking the whole code system; each profile table read
the snapshot again; the JSON view worked out an object's possible children for every object);
strings built a character at a time (an attribute's escaping was quadratic); a regular
expression where a scan would do (the terminology cache split by a backtracking match, 3.8 s;
Liquid's scanner matched from an offset for every tag); racket/json where the family's fast
reader is held equal to it (read-package, the cache); and the terminology cache read four times.
Tried and not kept: Racket's parallel threads (4 threads 53 s against 15 s on one: the shared
heap), as the CQL notes found. What remains is spread thin (the largest parts: writing XHTML,
the JSON view, the dictionary).

**One command, worker processes, incremental builds** (2026-12-18; step 8, with what it needed
first. The owner: "I still think there is room for improvements to the efficiency of this tool
while making the functionality just as good as the official one").

`raco fhir-site build <project> [-o <out>] [--jobs n] [--snapshots own|published]
[--shell own|template] [--full] [--full-ig-zip]` builds a guide's site whole. IPS 2.0.1, one machine (4 cores), this toolkit's own snapshots:

| build | time | made |
|---|---|---|
| the official IG Publisher | 206–213 s | |
| from nothing, one process | 23.4 s | 6,960 fragments, 1,316 page stubs, 13 data files, 1,788 pages |
| from nothing, `--jobs 4` | 11.8 s | the same files, byte for byte |
| again, nothing changed | 0.3 s | nothing |
| again, an example's value changed | 2.1 s | 80 fragments, 1 page |
| again, a value set's title changed | 2.0 s | 174 fragments, 10 pages |
| again, a profile's cardinality changed | 5.0 s | 424 fragments, 3 pages |
| again, the Patient profile's short text changed | 5.1 s | 492 fragments, 3 pages |

*As built.*
- **A project** (`fhir/site/project`, `open-project`): a guide's project directory as SUSHI and
  the template's scripts leave it (`fsh-generated/resources`, `template/`, `input-cache/`), read
  as what a site is made from: `project-data`, `project-stubs`, `project-units`. The comparison
  harnesses of steps 2 and 3 read the guide through it, so what is compared with the official run
  is what the command builds. **What this toolkit does not make yet is read in place** from the
  official run's `temp/pages` when the project has one (`build-site #:base`): the template's own
  files, the fragment kinds of step 3 not made, the XML and Turtle pages — and the command says
  how many (IPS: 2,563 files, 504 includes). A guide with no official run builds what is made
  here alone (`fhir-site/tests/fixture-guide.rkt`: 14 pages, 400 fragments, 6 s). Still taken from
  an official run, a known limit: the ImplementationGuide as the template is handed it
  (`template/onGenerate-ig-working.json`) and the narratives of resources other than value sets.
- **Worker processes** (`--jobs n`; `fhir/parallel`'s pool): each opens the project itself and
  makes the fragments of the resources it is dealt; the data files, the stubs and then the pages
  are this process's. It needed one decision. The IG Publisher keeps ONE table of tree images
  (the lines beside a table's rows) for a whole run, so which image file a row names depends on
  every table drawn before it: a fragment's bytes were a function of the build's order. A build
  now names each row's own image (`table.rkt` `current-tree-images` #f); the comparison harness
  gives a run-wide table and reproduces the official bytes as before (58 fragments differ between
  the two readings, in an image's file name alone).
- **Opening a guide's context**: 5–6 s -> 2 s (a package's definitions are read when asked for,
  `definitions.rkt` `def`; the terminology cache trimmed by a scan; JSON files read whole, then
  decoded once), then the three things every build asked of the core package and that never
  change are kept once a machine (`project.rkt` `kept-of`: its manifest, its `spec.internals` —
  both near the END of the archive, a second of inflating each — and each definition's kind,
  derivation and type, which `fhir.json` lists). The data files: 2.6 s -> 0.3 s.
- **Incremental builds** (`build-project.rkt`, `reads.rkt`). A UNIT is a resource's fragments of
  one kind. While a unit is made, whatever answers its questions records a READ: another resource
  of the guide looked up by canonical or id (`held`: whether there is one), each top-level element
  read of it (`field`: a looked-up resource is handed out as a chaperone that tells — so a table
  that links to a profile depends on its title, not on its elements), a resource walked whole
  (`ref`), every resource of a type (`type`), which resources there are (`names`), a file of the
  project (`file`), and the snapshot generated here for a profile (`snapshot`, stamped by the
  snapshot's own content: an edit that leaves a profile's snapshot as it was reaches nobody
  through it). A value kept from an earlier computation brings its reads to every later asker
  (`tracked`, `kept/reads`). The build keeps, under `<out>/.fhir-site/state`, each unit's files
  and reads with a stamp (a SHA-1) of everything read; the next build makes again the units for
  which a stamp differs, and everything when what no Read names differs (the template, the
  ImplementationGuide, the terminology cache, the dependencies, this toolkit's own code). A
  generated snapshot is asked for again only when something it can depend on changed (every
  guide StructureDefinition it names, transitively: more than it reads, never less). Pages the
  same way: a page records the includes it asked for and each key it looked up in `site.data`
  (`build.rkt` `watched`), and is rendered again when its stub, one of those files or one of
  those values changed.
- **THE LAW**: the site built again after an edit is, file for file, the site built from nothing
  over the edited guide; with the edit undone, the first site again. Held on a small guide
  written for it (`fhir-site/tests/build-project-test.rkt`: an example, a profile another is
  built on, a value set a profile binds to, a resource taken out) and on IPS for fifteen edits
  (fhir-examples `ig-site/incremental-law.rkt`: examples changed, added and removed; a profile's
  short text, cardinality and title; a datatype profile; a profile added; a value set's title and
  description; an actor's title; a Bundle's entry; an operation's and a capability statement's
  description): the law holds for every one. It caught one mistake on the way: a page whose stub
  is no longer made here but that the official run still holds was not rendered again.
- **What a build no longer leaves behind**: each build wrote its generated snapshots as a
  throwaway package, which the machine's package cache then kept for ever (38,780 files, 2.9 GB
  found). An archive under the temporary directory is read into memory (`fhir/package-store`),
  and the throwaway package is deleted as soon as it is read.

*Limits, named.* A unit still depends on a resource it walks whole (a "used by" list reads every
StructureDefinition: cheap units, made again for any profile edit); an actor's title reaches
every obligation table (2,344 fragments). What a build costs when one example changes is now
mostly fixed: opening the context (0.7 s), the stubs (0.5 s, all written again though few
differ). Not seen by the record: how many keys an object has when nothing is looked up in it.
A change to `input/pagecontent` is not followed where the page comes from the official run.

**A page shell of its own; a pass on speed and on the code** (2026-12-18. The owner: "Can it be
made to look better?", "Should I be including the official logos and names like hl7
international? I'm not affiliated with them", and "another pass on improving the code quality,
efficiency, and aesthetics of how it is rendered").

*The shell.* Every page of a guide reaches what stands around its content through two Liquid
includes, `fragment-pagebegin.html` and `fragment-pageend.html`; the HL7 template's hold HL7's
and FHIR's logos, a search box that is a DuckDuckGo link, and a 468 KB syntax highlighter loaded
by every page. `fhir-site/site/shell/` holds this toolkit's own pair, with a stylesheet (8.5 KB)
and a script (1.1 KB) written beside each folder's assets (`shell.rkt` `shell-files`); a build
writes them into its page source, where they are read before the template's files of the same
names. The guide's own menu, stylesheet, language switcher and footer links are kept (they are
the guide's), the template's stylesheets and scripts too (a page's content is written for them).
What changes: the guide's title where the logos stood, **no logo at all** (HL7's trademark terms
allow the names with attribution and forbid the logos without permission; the README and the docs
front page carry HL7's notice); a menu that stays in view; plain tabs, tables and a phone layout;
and the highlighter loaded only by a page that holds highlighted code.

| a page's CSS and scripts | the template's frame | fhir-site's shell |
|---|---|---|
| a profile, a value set, the home page | 843–847 KB in 28–30 files | 376 KB in 26 files |
| the artifacts list (a sortable table) | | 607 KB |
| a resource's JSON view (highlighted) | | 848 KB |

`raco fhir-site build --shell template` keeps the template's frame, logos and all (a guide whose
publisher may use them). The shell is part of a build's stamp: changing it builds from nothing.
Checked in a browser (Chromium, headless): menus open, tabs switch, the phone menu opens, no
console error; `fhir-site/tests/build-project-test.rkt` holds both shells on a guide with a
template frame of its own.

*Limits of the shell, named.* The page content is the IG Publisher's HTML, so a profile page is
still 798 KB (4,220 inline style attributes, 1,079 images of tree lines); no dark mode; no search
(the template's is not shown, none replaces it); the guide's footer still links a QA report this
build does not make.

*Speed.* IPS 2.0.1, the same machine, each change measured by timing the thing itself — the
sampling profiler's attributions (contract wrappers, an attribute sort, an escaper) did not hold
up when the code was changed, three times, and those changes were taken out again — and every
fragment and page held byte-identical (a digest of all 6,960 fragments; `diff -r` of the site).

| build | before | now |
|---|---|---|
| from nothing, `--jobs 4` | 11.3–13.3 s | 7.3–7.9 s |
| from nothing, one process | 23.4 s | 19.4 s |
| again, nothing changed | 0.3 s | 0.2–0.3 s |
| again, an example's value changed | 2.1 s | 1.8 s |
| again, a value set's title changed | 2.0 s | 2.1 s |
| again, a profile's cardinality changed | 5.0 s | 4.4 s |
| again, the Patient profile's short text changed | 5.1 s | 4.2 s |

- **Pages are rendered by the workers** (2.5 s -> 0.8 s). `build.rkt` is now an opened source
  (`open-source`) and a renderer of any of its files (`render-files`), whose Reports merge
  (`merge-reports`); a page depends on its stub, its include files and the data, so the build's
  workers, once the fragments are written, render the pages in batches while the build itself
  copies the 2,095 other files (`build-project.rkt` `site-worker`, `render-on`). A build's
  worker processes are closed however it ends.
- **The core package is read once a machine** (`kept.rkt`, moved out of project.rkt). Three more
  things were read by inflating the whole 13 MB archive in EVERY process and every worker: the
  specification's link targets and its mapping spaces (the dictionary tables), and its 1,400
  search parameters. 1.8 s a process; the dictionary kind 1.9 s -> 0.7 s over the guide.
- **A JSON view works out an element's link once** (`json-html.rkt` `property-link`, kept in the
  view's Context): a quarter of the view's time went to the same link for every entry of a
  Bundle. And the XML size that decides whether a view is highlighted is counted up to the
  limit (16 KB), where it was written out whole (9 MB for the Bundle profile) to be measured.
- A published narrative is read once a resource (it was read, a whole resource's JSON, at every
  view).

Where a build's time is now (one process, about 14 s of making 296 MB of fragments): the
value-set expansion tables about 3 s (106 MB of HTML), the JSON views 2 to 2.5 s (37 MB), the
dictionaries about 1.5 s. What a worker pays before its first fragment: 0.5 s to start, 0.75 s to
open the guide's context (0.35 s of it parsing the 9 MB terminology cache), and about 0.7 s of
first uses. Tried and taken out: the parsed terminology cache kept once a machine — the kept
form is 5 MB and reads back in 0.2 to 0.3 s, which is what parsing takes. Not done: HTML written
as bytes, not strings.

*The code.* `build.rkt`'s one 80-line function is `open-source`, `source-files`, `render-files`,
`render-page!` and `merge-reports`, each tested (a site rendered in parts is the site). Which
pages a change reaches is a function of its own (`build-project.rkt` `stale-page?`), tested case
by case. The command line's options are a table (`cli.rkt` `options`). `pages.rkt` had copies of
five definitions of `template.rkt` (the publisher's two extension urls and their readers): it
imports them. Every function of the rendering modules has its signature and purpose (28 lacked
one). A new test builds a guide with worker processes and without and holds the two sites equal,
and it found a slip at once: include files read from the official run were counted once a
worker.

**A build that needs no official run** (2026-12-18. The owner, of the next steps: "Do this" —
a site built from SUSHI's output alone, no Java, no Ruby, no `temp/pages` to read from). Each
piece is held to the official run's file, byte for byte, before it replaces it; IPS 2.0.1 is
built twice, once beside its official run (where the run still answers what is not made yet)
and once from a bare copy of its project (`fsh-generated/`, `input/`, `sushi-config.yaml` and
`ig.ini` only).

*As built* (each a commit of that day):
- **The guide's own folders and the template** (`inputs.rkt`, `templates.rkt`): the template's
  pre-processing of pages (its `processPages.xslt`, done in Racket), the guide's includes and
  images, the publication pack's files by the publisher's own rule; the template assembled from
  its packages as the publisher's TemplateManager does (base first, `_append` files joined,
  configs merged). IPS: 60 input files, 906 pack files and 226 template files the same.
- **The working ImplementationGuide** (`working-ig.rkt`): what the publisher's loader does to a
  guide before the template sees it (the template's parameter defaults, the automatic
  dependencies, licence, language, page statuses). Equal to the official
  `onGenerate-ig-working.json` but for its date and narrative.
- **The resource lists** (`lists.rkt`: list-, list-simple-, table-, the grids of each canonical
  type, the -mm variants; 8,264 files), **the table of contents** (`toc.rkt`) and the template's
  generated includes, **the cross-version analysis, global profiles and IP statements**
  (`guide-includes.rkt`), **the dependency tables** (`dependency-table.rkt`, the publisher's
  DependencyRenderer: the long and short tables and the plain one): all the same as the official
  run's, the dependency tables but for the publisher's run-wide tree images and an absolute path
  it puts before an inline image.
- **A resource's JSON files** (`fragments.rkt` `json-includes`, `json-html.rkt`): its compact
  `.json` include and its `.escaped.json`; and the file a reader DOWNLOADS, `R.json` at the
  pages' root and in each language's folder, in the element model's pretty printing (a third
  style of the JSON writer: objects indented, an array's items on its line). A unit may now write
  a file of the pages themselves (named `../<file>` among its files: a rebuild copies it again,
  a gone one is taken out of the site too — the incremental law caught the first). The language
  copy is the resource as the publisher holds it: switched to the language (a value's
  translations taken away, one into the language in its place), a narrative it READ (one the
  source holds, any of a definition's) written again by its XHTML writer (`xhtml.rkt`
  `rewritten-xhtml`: an empty element closed in its tag, attributes in HashMap order), a
  narrative in another language left out. **An R5 type in an R4 guide** (an ActorDefinition) is
  in its JSON file and download the Basic the publisher's version converter writes
  (`cross-version.rkt`: each element a cross-version extension, in R5's order, R5's definitions
  read from its core package). IPS: 448 of 472 of these files the same as the official run's.
- **The tree lines' images a table names** (`table.rkt` `current-named-backgrounds`,
  `table-images.rkt` `named-background`, `fragments.rkt` `drawing`): a hierarchical table that
  is not inline names an image per row (`tbl_bck<indents><colour and children>.png`); the
  publication pack holds 306 of them and the IG Publisher draws the others as it writes the
  table. A unit writes those its tables named and the pack lacks, beside the pages: the images a
  language's text named in that language's folder, the plain text's at the top. IPS: the bare
  build has the official run's 699 images exactly (48 drawn here, at zlib level 4 as the
  publisher's own are; the pack's are level 9), byte for byte.
- **Three guide-level files beside the pages.** `canonicals.json` (data.rkt `canonicals-text`:
  the rows of `_data/canonicals.json` as the publisher's own JSON writer prints them,
  `java-json`), `url-literals.json` (`{}`: the urls a data set names, and a guide with no
  `dataset` parameter names none; with one the file is not made), and `usage-stats.json`
  (`usage-stats.rkt`, the publisher's ExtensionTracker: the guide's package, its extensions with
  their value types, its profiles by type, where each extension is used — read off every resource
  as its download writes it, the guide's own among them, and the definitions' snapshots — written
  as Gson pretty-prints). IPS: the first two the official files byte for byte; `usage-stats.json`
  the official file but for the ActorDefinition named below (made from the official downloads,
  it is the official file exactly).

*What still differs, named.* The five example Bundles (their entries carry narratives the
publisher generates, which this build does not make: their JSON, JSON tab and downloads); one
ActorDefinition (the publisher's in-memory model of it is part R6: `capabilities` dropped, an R6
`baseDefinition` added); the JSON tab of the three ActorDefinitions (drawn by the publisher in
their R5 form, with "X" anchors into R5's pages). A bare build still lacks the narratives of
the four types this build redraws (actors, Bundles, the server statement, the operation;
10 includes), the expansions only a terminology server makes
(24), some archives and the other packages (below; the spreadsheets are made since 2026-12-19); the XML and Turtle
forms, and with them the Schematron, are out of scope.

*The value set and code system lists* (`terminology-lists.rkt`; PublisherGenerator's
`generateSummaryOutputsBefore`, `saveVSList`, `saveCSList`, and CrossViewRenderer's
`buildDefined…List`, `buildUsed…List`, `renderVSList`, `renderCSList`, `describeSource`). Six
lists, each a fragment (and one a language) and, beside the site, a JSON file and a CSV file:
the guide's own value sets and code systems; those its definitions bind in their differentials
(and every value set of the guide) with the code systems those value sets include; and the same
over snapshots and imported value sets. A referenced term is read where the build's context holds
it, else from the terminology server's answers the guide keeps (`input-cache/txcache`, value sets
and code systems); a code system named with a version resolves only to that version (R4's
`v2-0360|2.7` resolves to nothing, as in the publisher). An additional binding counts (R4 states it
as the tools package's extension); the maximum and minimum value set extensions do not. The
publisher's own slips are kept: the value set JSON's key is `codeSystems`, its `sources` repeat the
OIDs, its CSV has ten headers and nine columns, and the code system lists ask whether versions
differ of the last value set list. IPS (36, 40, 144, 0, 13, 80 entries): the two lists of the
guide's own terms the official files byte for byte; the four reference lists every entry the
same. What cannot be the same: a term's "uses" are a Java `HashSet` of resources, iterated in
identity-hash order, so they come here in the order found (compared as sets they are the
publisher's). One cell differs, named: the publisher shows R4's Common Languages value set as not
experimental, which its package says it is.

*The OpenAPI file* (`openapi.rkt`; HAPI's `OpenApiGenerator` and its writers, called by
PublisherGenerator's `generateOutputsCapabilityStatement`): each CapabilityStatement as
`<id>.openapi.json` beside the site. The document is built as Gson builds it (an ordered tree, a
member set again keeping its place, nulls left out, Gson's escapes, a byte-order mark first): the
statement's metadata as `info` (its licence named as SPDX names it, from the core package's
`spdx-license` code set), its servers, the paths of each interaction it declares and of each
operation (`get` when the operation's definition affects no state), and the shared parameters. The
schema links are the publisher's own table by FHIR version. IPS's `ips-server.openapi.json`: the
official file byte for byte.

*The CSV files* (`profile-csv.rkt`; `services.utilities.CSVWriter` through ProfileUtilities'
`generateCsv` and `addToCSV`, and PublisherGenerator's `generateMappingsCsv`): for each
StructureDefinition `StructureDefinition-<id>.csv` (a row an element of the snapshot its pages
draw, a column for each mapping it declares), for a profile or a logical model
`StructureDefinition-<id>-mappings.csv`, and `all-profiles.csv` (every definition's rows, in id
order). CSVWriter's own ways are kept: a mapping column takes one cell for each of the element's
mappings to it (so a row is short by the mappings it lacks), a discriminator is written
`type:path}`, and a fixed, pattern, example, default, minimum or maximum value is its XML — the
publisher builds the CSVs with XML on — which `json-html.rkt`'s `datatype-xml` writes from the
same walk as the size count (definition order, `id` and an Extension's `url` as attributes). IPS:
all 65 files byte for byte.

*The package* (`package.rkt`; HAPI's `NPMPackageGenerator`, `NpmPackageIndexBuilder` and
`PackageDependencyPlanner`, and the publisher's `SpecMapManager` and `makeSpecFile`):
`package.tgz` and `package.manifest.json` beside the site, made at the end of a build from what it
wrote (`project-package`: each resource's JSON include without its Liquid wrapper, the OpenAPI
files, the site's pages) — so nothing is derived twice, and a build in which nothing changed does
not make it again. In it: `package.json` (the dependencies as the planner plans them, the core
package first), the resources (the guide first, then by type and id; an example in `examples/`;
a resource the publisher writes as another type under that type's name), the OpenAPI files in
`openapi/`, `other/spec.internals` (where a guide built on this one finds its pages) and the
project's `publication-request.json`, then `.index.json` and `.index.db` (a SQLite file, its
table made by the publisher's own text, lines and all). IPS, entry by entry against the official
package: the same 124 names in the same order; 118 the same bytes; `.index.json` the same bytes,
`.index.db` the same rows and schema, `spec.internals` the same paths in the same order and the
same pages. The six that differ, each named: `package.json`'s `url` (the publisher writes its
local output folder for a build that is not a publication, `file:///…`; this toolkit writes the
guide's canonical, so no local path ships), `spec.internals`' `tool-version` and `tool-build`
(this toolkit names itself) and its `targets` in name order (the publisher's are in the order
its file system lists them), `.index.db`'s header bytes (SQLite's version), and three resources
already named (the Server actor's R6 extension, the Consent narrative not ported, a naming
system chosen in hash order). Not in it: the Schematron (`xml/`: out of scope, below) and the publisher's QA
files (`other/validation-summary.json`, `validation-oo.json`). The archive itself differs by
its gzip and its time stamps, so it is compared by entry. A full build of IPS takes about 1 s
more for it and the archives below (gzip 0.3, the SQLite index 0.15).

*The archives beside it* (`guide-zips`, `zip-bytes`; generateExampleZip, generateCsvZip):
`examples.json.zip` (each example's JSON download) and `csvs.zip` (every CSV of the site), in name
order and stamped with the run date. IPS: the same 44 and 71 names; 42 and 67 the same bytes, the
others files already named (two examples' narratives; the four reference lists' "uses", in a hash
set's order there). Not made, each named: `definitions.json.zip` holds the publisher's in-memory
resources at the END of its run, after it has pinned canonicals and reworked value sets (38 of its
74 entries are this package's even allowing for the pins); `full-ig.zip` is made only when asked for
(`--full-ig-zip`, the owner's choice: deflating the whole site again costs IPS about 3 s, a 31 MB
archive of every file under `site/`, in name order, then the publisher's redirect page as
`index.html`; a build not asked for it removes one an earlier build made, and the official run's
own archive is no longer carried over from its pages folder — build.rkt `run-products`);
`expansions.json(.zip)` (expansions a terminology server makes); the version packages (`package.r4.tgz`, `package.r4b.tgz`,
`package-combined.tgz`) and the language package. **The Schematron is out of scope**, with the XML
and Turtle forms: it validates FHIR XML instances (`xml/*.sch`, `schematrons.zip`), and the owner
set this work to JSON and FSH.

*Rebuilding after an edit, again* (2026-12-19; the owner, of what to make faster next: "Do
this"). Measured first: after the package and the guide-wide files were added, an edit to one
IPS example took 5.8 s on four workers (4.5 s in one process) to make 132 fragments the build
itself makes in 0.1 s. The time was first-use loading, not work: the workers each opening the
project, the guide's summary (`usage-stats.json`) making every resource's download again (1.4 s),
every profile's snapshot generated again (0.6 s), and the package deflated by Racket's own
deflater. What changed, each held by the incremental law on IPS (all sixteen edits) and the suite:
- **Workers by the work, not the resources** (build-project.rkt `units-for-workers`): a build
  starts worker processes when it has 400 units (a resource's kinds) or more to make. An example
  edit reaches a few kinds of many resources; a profile edit (about 500 fragments) still gets
  them, and needs them (5.8 s with four, 8.2 s in one process).
- **The guide's summary is made at the end, from the downloads the build wrote**
  (project.rkt `project-usage-stats`, beside the package), not by making them all again: the same
  text, checked against the old way on IPS.
- **Generated snapshots are kept between builds** (`<out>/.fhir-site/snapshots/`, project.rkt
  `snapshot-name`, `own-snapshots #:kept`): a file a snapshot, named by the SHA-1 of what
  generating it reads — the global stamp (the guide as handed the template, its packages, the
  toolkit's code) and the stamp of every Read `structure-needs` names — so any process, a worker
  too, finds a valid one with no bookkeeping, and an edit that reaches no profile renames none. A
  generated snapshot was already one Read of its own (`without-reads`), so reading it from a file
  loses no Read. A build from nothing empties the folder; a build removes the files of snapshots
  the guide no longer holds as they were.
- **The archives are deflated by the system's zlib** (`zlib.rkt`, through the foreign-function
  interface; file/gzip where there is none): IPS's 6.5 MB of tar in 84 ms against 280, and
  `full-ig.zip` in 2.7 s against 10.2. The tar is built in one buffer and a resource's JSON is cut
  out of its include as bytes (three copies of 6.5 MB through strings were most of what was left).
  The package's entries are the bytes they were (118 of 124 the official file's, as before).

| IPS, `--jobs 4` | before | now |
|---|---|---|
| from nothing | 9.4–10.0 s | 8.9–9.5 s |
| from nothing, one process | 23.5 s | 23.6 s |
| again, nothing changed | 0.4 s | 0.4–0.5 s |
| again, an example's family name changed (132 fragments) | 5.8 s | 3.2 s |
| again, the Patient profile's title changed (about 500 fragments) | — | 5.8 s |
| the package step, after any change | 1.0–1.2 s | 0.6–0.8 s (with the summary) |
| `--full-ig-zip` | +10.2 s | +2.7 s |

What is left of an example edit's 3.2 s is the guide-wide includes (1.3 s: the cross-version
analysis, the IP statement, the terminology lists and the profiles' CSV, which read every resource
and are made again after any change; most of their time is the first look-ups of core
definitions, parsed from the package store when first asked for), the Site's own loading (0.5 s)
and the package step. Not built: making those includes from per-resource pieces kept like the
fragments (the IP statement is a map over resources then one render, so it could be), and a build
process kept warm between edits.

*The spreadsheets* (2026-12-19; `xlsx.rkt`, `spreadsheets.rkt`; HAPI's
`StructureDefinitionSpreadsheetGenerator`, `ValueSetSpreadsheetGenerator`,
`CodeSystemSpreadsheetGenerator`, `ConceptMapSpreadsheetGenerator`, PublisherGenerator's
`all-profiles.xlsx` and CrossViewRenderer's observations summary). A workbook is written here as
Apache POI writes one — the same parts in the same zip order, shared strings counted and escaped
as POI escapes them (`xml:space` by Java's whitespace, `&#13;`, `>` only after `]]`), the two cell
styles and the two conditional-format styles, a frozen pane, `bestFit`, hidden rows and columns,
the autofilter and its defined name — with no Java and no spreadsheet library. Each
StructureDefinition with a snapshot, ValueSet and CodeSystem gets `<Type>-<id>.xlsx` and each
ConceptMap `<id>.xlsx` (a kind of `fragments.rkt` that makes a file beside the site); the guide
gets `all-profiles.xlsx` and `observations-summary.xlsx` among its includes, and `excels.zip`
among the archives. Values are written as the publisher writes them: a datatype through the
narrative renderer (`display-value`), an R4 ConceptMap's equivalence through R5's relationship
codes (both code sets generated), a system in the observations summary named only where that
summary's own fragment would name it.

IPS: **the same 70 of 70 workbooks, cell for cell** — sheet names, every cell's value, hidden rows
and columns, the sheet XML but for its column widths and data, the styles, the defined names
(fhir-examples `ig-site/xlsx-compare.rkt`, over the official run's output and the site). Column widths are the one thing
measured otherwise. POI sizes a column by Java AWT's font metrics, which on the publisher's
machine came from a fallback font; here they are Calibri's, from Carlito (metric-compatible,
`calibri-widths.rktd`, 2,117 code points). Of 1,676 widths 728 are the same (the fixed ones);
the autosized ones are on median 6% wider (at most 14%). The owner's word: "No need to match the
publisher exactly". A full build of IPS is no slower for them (12.1–12.8 s on the machine of that
day without them, 12.1 s with: the workbooks are made on the workers, 0.5 s of their time). The
two guide-wide workbooks are made again after any change, 0.39 s of a rebuild (every element of
every profile is drawn into `all-profiles.xlsx`). The incremental law holds for all sixteen edits.

## 5. Decisions for the owner

1. **Terminology**: offline (no network; what this toolkit does now) is the default; expansions
   of SNOMED, LOINC and VSAC value sets that only tx.fhir.org can make are said as not expanded.
   Asking tx.fhir.org for those is the owner's call.
2. **Which "better" parts** after parity (section 2).

## No XML or Turtle views (2026-12-19)
At the owner's word, a site shows a resource as narrative and JSON only: `_data/info.json` says
`excludexml` and `excludettl` "y" whatever the guide's parameters, and the pages link the JSON
view alone. On Da Vinci CRD every tab to an XML or Turtle page is gone (only text inside the
template's HTML comments still names one).

## Spacing (2026-12-19)
At the owner's word, after reading screenshots of CRD and IPS, the shell's stylesheet
(`fhir-site/site/shell/site.css`) was tightened:
- the template's "Publish Box goes here" placeholder is hidden, since a build here never fills it;
- one vertical rhythm: 12 px between blocks, a label 4 px from its list, h2 36/12 px;
- a resource's narrative is a line a fact, and its profile badge sits on the text's edge;
- the facts under a title (`table.cols*`) form a three-column grid, so labels line up across rows;
  a row of two lets its second fact span the two right-hand columns;
- "Show n more" is a small link button; an element table fills its card;
- the footer is left-aligned and padded, and its colour continues below a short page;
- headings clear the sticky menu when linked to.

## Against the IG Publisher on one machine; reading a dependency's archive (2026-12-19)
The official IG Publisher 3.0.11 and this build, both on the same 4-core machine, the same day:

| guide | the IG Publisher | `raco fhir-site build`, `--jobs 4` | one process |
|---|---|---|---|
| IPS 2.0.1 | 217.5 s | 14.1–16.7 s | — |
| Da Vinci CRD 2.2.1 | 262.4 s first, 210.4 s again | 9.5–10.2 s | 17.8 s |

Every build here is from nothing (an empty output folder), with the machine's caches as they are
after one earlier build. CRD with an empty `FHIR_CACHE_DIR` as well: 18.6 s. The IG Publisher's
time includes validation and its QA report, which a build here does not do. The IG Publisher has
no incremental build; here an unchanged guide takes about 0.4 s and one edit 3 to 6 s.

The IPS times recorded above (8.9–9.5 s) were on an earlier machine: the code as of 5d2cd90 takes
15.1–15.5 s on this one, and today's about 1 s more (the spreadsheets: 5 to 7 s of CPU over the
workers). By fragment kind, in one process, IPS's 25 s of CPU are most of all `json-html` (5.9 s)
and `json` (3.7 s, where narratives are made).

**A dependency read from its archive** (project.rkt `archive-files`, `archive-text`). A build reads
a dependency from the IG Publisher's package folder (`~/.fhir/packages`) when it is there, else
from the package's archive. From an archive, every file asked for — `package.json`,
`other/spec.internals`, the OperationDefinitions, ImplementationGuides, SearchParameters and
NamingSystems — was a pass over the archive until the file was found, again in every process.
VSAC's package (15,332 resources, `package.json` at its end) took 6 to 7 s a pass: CRD took 137 s
in one process when the IG Publisher had not installed it. Those files are now read in one pass
and kept once a machine; the same build takes 18.6 s (32 s the first time, which reads the
archives), and its site is the one built from `~/.fhir/packages`, file for file but the run's
dates. Found on the way: Racket's `untar` misreads the header after an entry its handler leaves
unread when that entry's size is a whole number of blocks (VSAC's `other/.index.db`, 12,288 bytes,
before its `package.json`), so the reader reads every entry through; tests in project.rkt and
kept.rkt hold an archive of that layout.

A build again after one edit to an example (IPS, `--jobs 4`, the same machine): 5.7–6.1 s, where
the code as of 5d2cd90 takes 4.4–4.6 s. The difference is the guide-wide includes ("lists": 3.2 s
against 2.0 s), made again after any edit: the two guide-wide workbooks (`guide-spreadsheets`,
1.1 s, most of it writing every profile as published and the all-profiles sheet's XML) are made
even when no profile changed. Making the guide-wide includes record their reads, as fragments do,
is the next step there.

Not done, measured first: splitting the guide-wide includes into several jobs. On CRD they take
about 4.4 s in a worker and on IPS 4.7 s, against fragment phases of 6 and 9 s: no longer the
critical path.
