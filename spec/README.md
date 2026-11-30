# Macaw specification

Macaw is a family of building blocks for live, data-driven applications. Together they compose pages out of independent components, which share typed data and interactive state through one source contract. You declare the arrangement and the data flow in validated documents, and Macaw runs them per viewer on Phoenix LiveView: rendered on the server, safe under a strict security policy, and reproducible afterwards.

**Status:** what is implemented and tagged, library by library, is in [00 §6](00-overview.md#overview-status); the rest is spec, built in the order of work ([00 §5](00-overview.md#overview-order)). Decisions are recorded on macaw_compose#1 and the issues it links.

**Each component has its own spec in its own repository** (owner, 2026-10-27; #61). This one holds the family's anchor (00 overview, 01 vocabulary, 14 open questions) and the specs of components that have no repository yet, each row naming its library; a component's sections move to its repository when the repository is created. Sections keep their anchors when they move, so links into them stay stable.

| File | Covers | Library |
|---|---|---|
| [00 — Overview](00-overview.md) | purpose, goals (composition effects first), non-goals, the libraries, order of work | all |
| [01 — Vocabulary](01-vocabulary.md) | every term, one meaning each, and the renames in the adopting projects | all |
| [macaw_data 01 — Sources](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md) | the data model, the source contract, deliveries, push, change notification, the interaction event | `macaw_data` (moved, #62) |
| [03 — State](03-state.md) | state sources, scopes, persistence and recording, exports, the page DAG | `macaw` |
| [macaw_data 02 — Derived sources](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md) | checked, bounded, deterministic functions over sources | `macaw_data` (moved, #62) |
| [macaw_component — The component contract](https://github.com/dcoai/macaw_component/blob/main/spec/README.md) | the behavior and its declarations, rendering, the context, modes, drawn states, packages, the component kit | `macaw_component` (moved, #141) |
| [05 — Components](05-components.md) | cells, containers, the built-in components; which library holds what (§7); §1–4 point to `macaw_component` | `macaw` |
| [06 — Pages](06-pages.md) | pages, templates, layers and masks, regions, surfaces, persistent regions, the runtime builder (deferred) | `macaw` |
| [macaw_layers 01 — The document kernel](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md) | names, vocabularies, faults, version lines, the gates, the forms and tags, the digest | `macaw_layers` (moved, #95) |
| [macaw_layers 02 — Fragments and stacking](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md) | fragments, composites, use sites, stacking, masks, `explain` | `macaw_layers` (moved, #95) |
| [07 — Documents](07-documents.md) | composable data, validation time | `macaw` |
| [08 — Records](08-records.md) | view paths, base renders and events, attention, requery, the two stores | `macaw` |
| [macaw_layers 03 — Stores](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md) | the store behavior, typed references, bundles, portability | `macaw_layers` (moved, #95) |
| [10 — The web](10-web.md) | CSP, responsive layout, accessibility; §2, the rendering modes, points to `macaw_component` | `macaw`, `macaw_live` |
| [macaw_layers 04 — Themes](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md) | one theme system: rules and delivery | `macaw_layers` (moved, #95) |
| [11 — Themes](11-themes.md) | switching at runtime, user themes | `macaw`, `macaw_live` |
| [12 — Registry](12-registry.md) | explicit registration, the conformance kits (one per contract) | `macaw` (host side, template and layer checks); the package side and component kit: `macaw_component`; source kit: `macaw_data` |
| [13 — Writes](13-writes.md) | the four seams; what belongs to `macaw_edit` | `macaw`, `macaw_edit` |
| [14 — Open questions](14-open.md) | by experiment, deferred, and in the adopting projects | all |
| [15 — Definition documents](15-definitions.md) | the schema, derived and static source documents' map and JSON forms, moved from macaw_data | a host reading or writing definitions |

**Sources:** requirements from the adopting projects are in [`design/requirements/`](../design/requirements/) (`visualize.md`, `metresis.md`, `dcotek_web.md`), cited in each file as `<project>.md C<n>`. `dcotek_web` is the former name of **Collpa**, the content server (renamed 2026-10-26); its requirements file and citations keep the old name, and its issues are cited as `macaw#<n>`. The first draft of the model, written under the working name "composex", is kept as [`design/study-draft-1.md`](../design/study-draft-1.md).
