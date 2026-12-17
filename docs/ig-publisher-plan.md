# A plan: the IG Publisher's work, done by this toolkit

The owner, 2026-12-17: "retargeting my IG compiler to have the functionality of the FHIR IG
publisher. It's currently in ruby and Java and I think I can compile to scribble and have all of
the functionality of the official one but maybe even faster."

Nothing in this plan is built. It says what the official tool does, what this toolkit already
has, how each step will be measured against the official tool's own output, and the decisions
left to the owner.

## 1. What the official tool is

The IG Publisher (HL7, `publisher.jar`, Java) turns an implementation guide's sources into the
web site and the package HL7 publishes. Jekyll (Ruby) is the last stage: the publisher writes
HTML fragments and Liquid data, and Jekyll assembles the pages with the template's layouts. Its
work, in order:

1. **Read the guide.** `sushi-config.yaml` (or `ig.ini` and an ImplementationGuide resource),
   `input/` (FSH, resources, examples, page sources in Markdown and XML, images, includes), the
   template (a package: layouts, includes, CSS, JavaScript, its own configuration), the
   dependency packages. Run SUSHI when there is FSH.
2. **Make the definitions whole.** Snapshots, expansions of value sets (through a terminology
   server, tx.fhir.org by default), the dependency graph, cross-references (what uses what).
3. **Check everything.** Every resource validated against its type and claimed profiles,
   links checked, the guide's own rules (publishing metadata, versions); the QA report
   (`qa.html`, `qa.json`) lists every issue.
4. **Write the narratives.** Each resource without its own narrative gets one generated.
5. **Write the fragments.** For each resource, dozens of HTML fragments that pages include:
   for a profile the differential, snapshot, key-elements and must-support tables, the
   dictionary, the mappings, the formal JSON/XML/TTL views, the examples that conform; for a
   value set its definition and expansion; for a code system its concepts; for a
   CapabilityStatement, OperationDefinition and SearchParameter their summaries; and the
   guide-wide ones (artifact index, table of contents, menus, cross-version).
6. **Assemble the pages** (Jekyll): one page per resource from the template's layouts, the
   author's pages from Markdown/XML with Liquid includes of the fragments, the menu.
7. **Write the products.** The package (`package.tgz`), `full-ig.zip`, `definitions.json.zip`
   and the other format zips, `expansions.json`, the validator pack, spreadsheets, the QA
   report, the guide's history page.

It is slow: a guide the size of US Core takes many minutes, and much of it is validation,
terminology round trips and rendering.

## 2. What this toolkit already has

| Step | Here | State |
|---|---|---|
| 1. Read the guide | `fsh/ig-config`, `fsh/project` (SUSHI's work, held to SUSHI text by text), dependency packages, `raco fhir fetch` | done, but no `ig.ini`, no template |
| 2. Definitions whole | snapshots (`fhir/sd/snapshot`), expansions offline (`fhir-tx`), CRMI dependency tracing (fhir-mcp) | done, offline only |
| 3. Check | the validator (held to HL7's on 13,000+ cases), `raco fsh check` | done; no QA report, no link check |
| 4. Narratives | — | **not started** |
| 5. Fragments | — | **not started** (`fhir/sd/structure` reads a profile as a tree, a start) |
| 6. Pages | — | **not started** |
| 7. Products | `raco fsh --pack` (the package) | the package only |

So the large new work is 4, 5 and 6: rendering. The rest is wiring what exists.

## 3. How it will be measured (the oracle)

The official tool is the truth, run here: `publisher.jar` from HL7's GitHub releases, Jekyll
from RubyGems, both reachable from a session. Before anything is built:

- **Pick the guides.** One small guide written here (the school guide), and two real ones with
  their full sources from GitHub: IPS 2.0.1 (its FSH is already vendored in fsh) and mCODE
  4.0.0. Each built by the official tool at a pinned version, offline where it can be.
- **Keep what it made, committed first**, as data the tests read, not as the site: the list of
  pages and fragments, each fragment's text and structure in a normal form, every link, every
  narrative (`text.div`), the QA report's issues, the products' contents, and the wall time.
- **Each step of the build is then held to it**, by cause, as the validator was held to HL7's:
  the same pages; each fragment the same in normal form, or a difference under a named class;
  no link that is broken here and not there; the same QA verdicts; the same package. A
  difference read once is a class; one under no class fails the test.
- **Speed** is measured on the same guides on one machine, the official tool's wall time beside
  this one's, cold and with an unchanged guide built again.

The published guides on hl7.org are a second, weaker oracle (built by other versions of the
tool).

## 4. Steps

0. **Run the official tool here and keep its output** (as above). Measure its time. Find out
   which outputs a guide's own pages actually include (most guides use a fraction of the
   fragments): that is the order of work.
1. **Narratives.** Generated narrative for every resource type the three guides hold, held to
   the official tool's `text.div` in normal form. It is used by every later step and is the
   largest single renderer.
2. **Profile fragments.** Differential, snapshot, key elements, must-support, the dictionary,
   from `fhir/sd/structure` and the snapshot. These are what make an IG's profile pages.
3. **Terminology and the rest of the per-resource fragments.** Value sets (definition,
   expansion), code systems, CapabilityStatement, OperationDefinition, SearchParameter,
   examples' views.
4. **Pages.** The template's layouts, the author's Markdown with Liquid includes, the menu and
   table of contents; the site is browsable and its links resolve.
5. **QA and products.** The QA report from the validator and the link check; the zips,
   `expansions.json`, spreadsheets.
6. **A command.** `raco fhir ig publish <guide>` (or a subcommand of `raco fsh`), incremental:
   an unchanged resource is not rendered again.

Each step is one guide's pages working end to end before the next kind of fragment is started,
so there is a usable result early.

## 5. Decisions for the owner

1. **What "compile to Scribble" means.** Two readings:
   - **Scribble as the page language** for authors (`#lang scribble`-style pages beside, or
     instead of, Markdown with Liquid), with the fragments as values a page calls. Existing
     guides' Markdown must still be read, or no published guide can be built.
   - **Scribble's renderer as the output.** Its HTML has its own structure and style sheets;
     making it look like an HL7 guide means overriding most of it.

   Recommended: Scribble's reader (`@`-expressions) as an authoring option, the fragments built
   as HTML values (x-expressions) in Racket, the template's own CSS and JavaScript reused, and
   existing Markdown/Liquid read as it is. Then the output can match the official site, and
   Scribble is the language rather than the renderer.
2. **Which template.** The HL7 template (`hl7.fhir.template`) is what HL7 guides use; others use
   the base template. Reproducing the HL7 one first is the honest comparison. Its license must
   be checked before its assets are copied into the output.
3. **Terminology online or not.** The official tool asks tx.fhir.org (reachable from here). This
   toolkit expands offline. Matching its expansions for SNOMED, LOINC and VSAC sets needs the
   server; offline is faster and is what this toolkit does now.
4. **What "all of the functionality" covers first.** The official tool has many outputs few
   guides use (XML and Turtle views, schematrons, spreadsheets, cross-version pages). Proposed:
   what the three guides' pages include, first; a coverage table (`fhir/kernel/feature-table`)
   with a row for every fragment and product the official tool writes, so what is not done is a
   list.
