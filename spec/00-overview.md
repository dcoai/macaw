# 00 — Overview {#overview}

## 1. Purpose {#overview-purpose}

Macaw is a family of building blocks for live, data-driven applications (§4). Together they compose pages out of independent components, which share typed data and interactive state through one source contract. You declare the arrangement and the data flow in validated documents, and Macaw runs them per viewer on Phoenix LiveView: rendered on the server, safe under a strict security policy, and reproducible afterwards.

Its first adopters are visualize (charts and boards), metresis (measurements and dashboards) and Collpa (sites). The model was derived from their requirements (`design/requirements/`).

## 2. Goals {#overview-goals}

1. **Composition effects: the whole is greater than the sum of its parts.** This is why Macaw exists. Components composed through Macaw gain effects none of them can produce alone, for *every* combination, including combinations nobody planned.

   **The principle is N + M, not N × M.** Without composition, making N components interact needs code for every pair, so it never happens. With Macaw, each component declares itself once (its slots, identity, kinds, state, events, observation and renders), and every combination works.

   | Effect | What happens | Provided by |
   |---|---|---|
   | cross-highlighting without wiring | a selection in one component highlights or filters every component sharing the identity, though none knows the others | state sources, declared identity ([03](03-state.md)) |
   | one time, one "now" | every component shows the same window and freshness | the surface owns window and clock ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md)) |
   | a write updates everything | data changed through one component updates every reader, here and on other viewers' pages | change notification ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-change)) |
   | values derived across components and surfaces | a value computed from several components' data, shown in another | derived sources, exports, the page DAG ([03](03-state.md), [macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)) |
   | the whole view in one link | a shared link restores every component's state | host-owned persistence ([03](03-state.md#state-persistence)) |
   | whole-page replay | what a viewer saw, across everything on the page, at any step | records ([08](08-records.md)) |
   | "why this number?" | any shown value traces back through its derivations to its data | the declared graph ([03](03-state.md#state-dag)) |
   | disclosure that matches | the host's privacy note, observation code and CSP are right for this exact combination | declared observation, from one closed vocabulary ([05](05-components.md), [10](10-web.md#web-observation)) |
   | accessibility of the whole | one outline, one tab order, one announcer, landmarks | pages and templates own structure ([10](10-web.md#web-a11y)) |
   | one look | every component matches; contrast is checked once | one theme; drawing colors come from its roles ([macaw_layers 04](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md)) |
   | consistent access | every component honors what this viewer may see | the viewer reaches every source ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md)) |
   | shared fetching | components reading the same data cost one fetch, and so do pages making the same viewer-independent request | sources pooled by the page and across pages ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md)) |
   | whole-page output | the page prints, or is output, as one document | every component's neutral render and printout ([05](05-components.md), [08](08-records.md)) |
   | an assistant that understands the page | an agent sees structure, state and declared actions, and acts within a person's rules | everything declared |

   **Two design rules follow:**
   - **Every declaration must buy a composition effect.** A proposed addition to a contract states which effect it enables, or it doesn't belong.
   - **No back doors.** A component never communicates with another directly, never fetches outside a source, and never keeps state the runtime can't see. Each back door silently breaks an effect.

     **A declared local scope is not a back door.** Fast interaction state (hover, a brush band in flight) may stay in the browser in the `:local` scope ([03](03-state.md)). Components share it only through the client bus, and each declares what it reads and writes there, so the runtime knows the scope exists, who shares it and what it carries.

   **The test** is the example app (goal 7). Its components are written as if by different authors, none references another, and a page document alone assembles them. It shows the effects, and **a component added later joins every effect with no change to the existing ones.**

2. **Composes components in any Phoenix LiveView app.** Macaw is a set of building blocks, not a framework a host is built around. Any LiveView mounts a page or a surface with one call, from a document plus a map of sources. It needs no host framework, database, tracking or router.

3. **Every host concern is a behavior with a working default.** The smallest app is a few lines; a host replaces only what it cares about.

   | Concern | Behavior | Default |
   |---|---|---|
   | who is viewing | viewer | none (anonymous) |
   | what is observed | observation | nothing |
   | where definitions live | store | in memory |
   | where state persists | persistence | nowhere |
   | what is recorded | recording | nothing (closed by default) |
   | where a link or drill goes | navigation | an event to the host |
| how a change reaches other pages and nodes | notification: change notification and cross-page pooling ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-change)) | this node only, through a `Registry`; a host plugs in its PubSub to reach other nodes |

4. **Complete without a socket.** A page renders as complete server HTML, and `macaw_live` only adds to it.
5. **Strict web rules for every component:**
   - nothing inline: `script-src` limited to the app's own files plus the hash of a host's own inline script, `style-src` to the app's own files;
   - nothing from another origin;
   - WCAG 2.2 AA ([10](10-web.md)).

   A component that meets these works in any host.
6. **Dependencies run one way.** No Macaw library depends on an adopter (visualize, metresis, Collpa or any other). An adopter may depend on a Macaw library, and may do so **optionally**: it compiles its Macaw integration only when that library is present, and builds, tests and runs without it. A CI check forbids every edge from a Macaw library to an adopter; edges from adopters to Macaw are theirs to choose (§4).
7. **Proven by an example app** in this repository, using none of the three, run in CI with accessibility and keyboard checks.
8. **Open to third parties.** Built-in components and sources use the same public contracts as any package, through an explicit, default-closed registry ([12](12-registry.md)).
9. **Portable: save and restore, right where you were.** Configuration travels as a **bundle**, and state as a **state snapshot**. Restored on another machine, the same pages, configuration and state come back, re-attached to whoever restores them ([macaw_layers 03](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md#stores-portable)). This works because everything configurable is composable data ([07](07-documents.md#documents-everything)).

## 3. Non-goals {#overview-non-goals}

- **A web framework.** Routing, sessions, sites and endpoints are the host's.
- **An identity or access system,** in the composition libraries. The viewer arrives from the host; `macaw_auth` is a separate host library a host may use for it (§4).
- **An analytics or tracking system.** Components declare what they would observe; the host decides and collects.
- **A charting library or a data store.** Charts are components (visualize). Data stores are sources (metresis, exio, a database).
- **Data-editing machinery.** Drafts, change sets and transactions belong to a component library on top, `macaw_edit` ([13](13-writes.md)).
- **A CMS or editor.** Macaw runs documents; editing tools sit on top. A **runtime page builder** is out of scope for v1 but not precluded ([06](06-pages.md#pages-runtime)).

## 4. The Macaw libraries {#overview-packaging}

**Macaw** is a family of building blocks that lead to applications (macaw_compose#18). Each library is one package with a descriptive suffix, and **each has its own spec in its own repository** (#61): `macaw_data`'s is in dco-tek/macaw_data; the host libraries' in theirs; the rest are in this repository's spec/ until their repositories exist, and move with them.

| Package | Module | Holds | Depends on |
|---|---|---|---|
| **`macaw_base`** | `Macaw.Base` | what every Macaw package shares: names, closed vocabularies, the fault `{path, reason}` with its order, its formatter and the general words, version lines and migration, the canonical encoding and digest, optional callbacks ([macaw_base 01](https://github.com/dcoai/macaw_base/blob/main/spec/01-base.md)) | nothing |
| **`macaw_layers`** | `Macaw.Layers` | the document kernel; fragments, use sites, composites, stacking, masks, `explain`; the library (store, bundle); **themes**: document, roles, registry, stylesheet compilation, contrast; the words for its own fault reasons, `Macaw.Layers.Words` ([macaw_layers' spec](https://github.com/dcoai/macaw_layers/blob/main/spec/README.md)) | `macaw_base`; no Phoenix |
| **`macaw_units`** | `Macaw.Units` | units as meaning: UCUM codes (`Macaw.Units.Unit`), the currency extension (`Macaw.Units.Currency`), conversion, and the fixed list of quantities with their kind, bounds and additivity (`Macaw.Units.Quantity`) ([macaw_units 01](https://github.com/dcoai/macaw_units/blob/main/spec/01-units.md#units-codes), [quantities](https://github.com/dcoai/macaw_units/blob/main/spec/01-units.md#quantities)) | `macaw_base` |
| **`macaw_format`** | `Macaw.Format` | presentation: formats and their notation, the locale (`Macaw.Format.Locale`), numbers, measures and times ([macaw_format 01](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md), [the locale](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md#format-locale)); the aliases a person types (`Macaw.Format.Alias`), a quantity's families, unit systems and label (`Macaw.Format.Quantity`) ([macaw_format 02](https://github.com/dcoai/macaw_format/blob/main/spec/02-presentation.md)) | `macaw_base`, `macaw_units` |
| **`macaw_data`** | `Macaw.Data` | the data model (Table, Schema, Delivery, facts), its units and quantities macaw_units'; the **interaction event** and its recorded form; the **source contract**, push, the source conformance kit; **derived sources**; the **transform** and **aggregate** behaviors and the table operations ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md), [macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)) | `macaw_base`, `macaw_units` |
| **`macaw_component`** | `Macaw.Component` | the component contract: what a component declares, kinds and their output rules, the rendering rules, drawn states, the `:contained` value's transitions; the context a component renders in; the standard state a component may write; the rendering modes' rules; the package side of the registry; the component conformance kit and its check sets ([macaw_component's spec](https://github.com/dcoai/macaw_component/blob/main/spec/README.md)) | `macaw_base`, `macaw_layers`, `macaw_data`, `macaw_units`, `macaw_format` |
| **`macaw_frame`** | `Macaw.Frame`, `Macaw.Draw` | **the visual components:** the Frame (one visual: a coordinate model, its layers, axes, legend, text summary and keyboard reach; every chart, map and diagram), the Sparkline and the shared Legend; the frame document type; coordinate models; registered layer kinds and the layer kit; and `Macaw.Draw`, the pure drawing library (scales, shapes, layouts, geo, the scene and its render targets). visualize's visuals carried into Macaw's model (#334; [macaw_frame's spec](https://github.com/dcoai/macaw_frame/blob/main/spec/README.md)) | `macaw_layers`, `macaw_data`, `macaw_component` |
| **`macaw`** | `Macaw` | **the core: page composition.** Sources on pages, state sources, exports, the page DAG; cells and containers; the built-in content components, the table among them; pages, templates, layers, regions, surfaces; records; the host side of the registry; the template and layer checks ([03](03-state.md), [05](05-components.md) §5–6, [06](06-pages.md), [08](08-records.md), [10](10-web.md), [11](11-themes.md), [12](12-registry.md), [13](13-writes.md)) | `macaw_base`, `macaw_layers`, `macaw_data`, `macaw_units`, `macaw_format`, `macaw_component` |
| **`macaw_live`** | `Macaw.Live` | the LiveView runtime around the core's pure values: mounting, page and surface processes, contained cells, persistent regions, live data through the page DAG, cross-process edges, static hooks, focus, the announcer, the client bus, the page-shortcut registry, the asset proxy, generated stylesheets (#335; [macaw_live's spec](https://github.com/dcoai/macaw_live/blob/main/spec/README.md)) | `macaw`, Phoenix LiveView |
| `macaw_edit` (later) | `Macaw.Edit` | drafts, change sets, sinks, the Ecto adapter, the effect discipline ([13](13-writes.md)) | `macaw` |

**What another library uses lives in its own library** (owner, 2026-10-27; #137). `macaw_layers`, `macaw_data` and `macaw_component` are shared: visualize, metresis and other component packages use them without the core. **`macaw` is the core** the way `phoenix` is its family's: it holds only what composing pages needs, and owns the `Macaw` namespace, so its modules name the concept directly (`Macaw.Page`, `Macaw.State`, `Macaw.Surface`). Dependencies run one way:

```
macaw_base ← macaw_layers                ┐
macaw_base ← macaw_units ← macaw_data    ┼ macaw_component ← macaw ← macaw_live ← macaw_edit
             macaw_units ← macaw_format  ┘        ↑
                                              macaw_frame
             visualize, metresis, other component packages (optionally)
```

**What every package shares is macaw_base's** (dco-tek/macaw/macaw#478 step 3, #485, #486). The core names it where it uses it: a fault is macaw_base's `{path, reason}`, typed, sorted and formatted by `Macaw.Base.Fault`; a name is read by `Macaw.Base.Names`, a closed vocabulary by `Macaw.Base.Vocabulary`; a document type's version line is `Macaw.Base.Version`; and a digest is `Macaw.Base.Encoding.digest/1`. Base words only the general reasons, so wherever the core words a fault that may carry one of macaw_layers' reasons (a limit, a URL, a tag, a color), it passes `Macaw.Layers.Words.words/1` as `words:`, after its own words, each answering `nil` for a reason it doesn't word; every message reads as it did before the split. None of their old names under macaw_layers (its `Fault`, `Names`, `Vocabulary`, `Version`, `Digest` and `Callback`, and its document's digest and encoding) remains in the core.

**Units are macaw_units' and presentation macaw_format's** (dco-tek/macaw/macaw#478 steps 4 and 5, #487). A schema's `quantity` is one of `Macaw.Units.Quantity.all/0`, and the text component shows a unit by `Macaw.Units.Unit.symbol/2` ([macaw_units 01](https://github.com/dcoai/macaw_units/blob/main/spec/01-units.md#units-codes), [quantities](https://github.com/dcoai/macaw_units/blob/main/spec/01-units.md#quantities)); the stat and the meter write a reading by `Macaw.Format`'s measure format ([macaw_format 01](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md)), and the `units` preference is one of `Macaw.Format.Quantity.systems/0` ([macaw_format 02](https://github.com/dcoai/macaw_format/blob/main/spec/02-presentation.md)). Every answer and message reads as it did before the move. None of their old names under macaw_data (its Unit, Quantity and Format) remains in the core.

```test:base-names-moved
no file of lib/ or test/ names Macaw.Layers.Names, Vocabulary, Fault, Version, Digest or Callback, or the layers document's digest or encode: what every package shares is macaw_base's; nor Macaw.Data.Unit, Quantity or Format: units are macaw_units' and presentation macaw_format's
```

The core was planned as `macaw_compose`; its repository is `dco-tek/macaw/macaw` since 2026-10-28 (#151), in the `dco-tek/macaw` group with every Macaw project (#152). Issues before the rename cite it as `macaw_compose#N`. **The contract is unstable until two implementers pass its kit**, the core's table and `macaw_frame`'s Frame (#334); until then it is released at 0.x, and its documentation says so.

**visualize stays visualize.** It holds more than charts (the design builder among it) and is a product built on the blocks, not one of them. It depends on `macaw_layers` and `macaw_data`, and registers its theme roles into Macaw's themes. Its deprecation path, and any migration of its stored designs and boards, are visualize's own decisions and are not specified here (owner, 2026-11-16).

**visualize's visuals become Macaw components in `macaw_frame`** (owner, 2026-11-16; #334). The earlier plan, components implemented inside visualize as `Visualize.Macaw.*` (visualize#940, #946), is superseded: Macaw-side components would then depend on an adopter, against goal 6. What visualize is good at is carried into Macaw's model rather than wired into it: a design is a `macaw_layers` document type, its variables are parameters bound at the use site or to state sources, its data roles are component slots bound to sources, its interactions write state sources, and its runtime is `macaw_live`'s generic contained cell. Each mechanism is replaced, never ported ([macaw_frame 00](https://github.com/dcoai/macaw_frame/blob/main/spec/00-overview.md)). **A page composes components; a frame composes layers**, and a layer is never a component. visualize may itself depend on `macaw_frame`.

Other component packages (metresis's panels, components built on ryutronic) depend on `macaw_component` and bring their own dependencies; Macaw never imports them.

**Host libraries.** Every deployable project also carried the same host-side code: request guards, configuration on the data volume, secrets, release tasks, the control script, and authentication. Implemented separately, the copies drifted, security fixes included (macaw_compose#32–#34). These are implemented once, as host libraries in the same family:

| Package | Module | Holds | Depends on |
|---|---|---|---|
| **`macaw_plug`** | `Macaw.Plug` | the client address behind trusted proxies, rate limiting, security headers and CSP hashing | Plug |
| **`macaw_host`** | `Macaw.Host` | the literal `config.exs` on the data volume, generated secrets, release tasks, health, build info, and the `<app>-ctl` generator | OTP; `ecto_sql` optionally |
| **`macaw_auth`** | `Macaw.Auth` | authentication: a narrow contract (the current user, plugs and hooks, sessions and revocation) and its native backend (passwords, LDAP, sessions, throttling, TOTP) | `macaw_plug`, Plug, Phoenix, Phoenix LiveView and PubSub, Ecto (all required since #51); the password hasher, bcrypt or Argon2, is the host's choice |
| **`macaw_auth_ash`** | `Macaw.Auth.Ash` | the same contract over AshAuthentication, and the native LDAP source as an Ash strategy | `macaw_auth`, AshAuthentication |

**They sit outside the composition model.** `macaw_layers`, `macaw_data`, `macaw_component`, `macaw` and `macaw_live` never depend on them, and an identity or access system stays a non-goal of composition (§3): the viewer still arrives from the host ([00](00-overview.md#overview-goals) goal 3), which may get it from `macaw_auth` through `Macaw.Auth.viewer/1`. A host uses any of them alone; they are released by git tag like the rest of the family.

**Boards are superseded.** A visualize board is a surface with a grid region: shared window and selection are state sources, virtual sources are derived sources, drill is a cell action, sync groups are `:local` keys, board variables are explicit bindings to state sources ([06](06-pages.md), [03](03-state.md)). Its runtime is `macaw_live`'s generic one, with no case for charts ([macaw_live 08](https://github.com/dcoai/macaw_live/blob/main/spec/08-not-carried-over.md)); its visuals are `macaw_frame`'s; a printout is a composition of a bundle, a state snapshot, a captured static source and a `:socketless` render with the print layer. No board-to-surface migration is specified (owner, 2026-11-16).

### 4.1 How a Macaw library is built {#overview-library-rule}

Every Macaw library, the host libraries included, is built the same way, from its first commit (owner, 2026-10-27; #61). A new library starts with all of it:

1. **Its own spec**, in its own repository's `spec/`: complete, not a summary, each section naming the public functions it governs and carrying test hints. Sections that wait in this repository for a library not yet created move with it, anchors unchanged. Links between repositories' specs are full URLs, checked by `ci/spec_links.exs` (against a sibling checkout where present, by shape otherwise), which every repository's CI runs.
2. **surfex** as a hard CI gate (`mix surfex.status`), a dev/test-only dependency: code counts as implementing a spec unit only when a test for that unit failed and then passed against it, or a reviewed test passes. Code that predates a library's adoption is adopted by review (`mix surfex.validate` with a note).
3. **depdep** in CI as the only dependency cache, set up as visualize's is: `scripts/depdep.exs`, a pull before `mix deps.get` and a push after a green build, the store named by the DCOTek group's `DEPDEP_*` variables (never set per project), no runner `cache:`. A store that can't be reached degrades to a cold build, never a failed one.
4. **extla** models **only where they make sense**: the GenServers that manage state and its transitions, where correctness depends on message orderings no example test explores. Each model is checked in CI, and the running process checked against it. A library with no such process has no model; nothing else is modeled.

The rest of each repository follows the family's conventions: private on GitLab, fast-forward merges with a green pipeline required, released on Hex by the owner, bottom-up, each release tag pushed to its public home on GitHub first (#155; RELEASING.md), CI on the DCOTek runner, format, compile with warnings as errors, tests and American spelling as gates, and the rules for tests and state (§4.4). A library that depends on another by git tag is added to that library's CI job-token allowlist (by numeric project id).

### 4.2 Terms are the form {#core-terms}

**A value is a BEAM term, and its encodings are adapters** (#188), as in macaw_layers ([macaw_layers 00 §2](https://github.com/dcoai/macaw_layers/blob/main/spec/00-overview.md#layers-terms)) and macaw_data ([macaw_data 00 §2](https://github.com/dcoai/macaw_data/blob/main/spec/00-overview.md#data-terms)):
- **Identity is the term's.** A recorded definition, a page, a template stack or a surface, is identified by the kernel's digest of its value ([08 §2](08-records.md#records-content)).
- **Validity is the term's.** A surface is built and judged as the value it is ([06 §3.1](06-pages.md#pages-surface-document)); a cell's settings are checked against its component's declared parameter types, never against what JSON can hold ([06 §3.2](06-pages.md#pages-cells), [06 §3.4](06-pages.md#pages-surface-validate)).
- **Each value has one form.** Names are strings, normalized once, at construction; a name is never rewritten to fit an encoding.
- **JSON is an adapter at the edge,** converted to and from terms only where a document or the browser meets macaw, never inside it (#292):
  - **a surface's JSON form** is written and read through macaw_layers' JSON adapter, which alone refuses a value it can't hold, naming its path ([06 §3.1](06-pages.md#pages-surface-document));
  - **the event wire** is read by `Macaw.State.event/3`, which reads every value into its term by where it goes, and written by macaw_component's `Client.event/3` from the terms a component holds ([03 §1.6](03-state.md#state-wire)).
  - **Enforced in CI:** `ci/json_edge.exs` fails on a call into a JSON module (`JSON`, `Jason`, `:json`) from any module in `lib/` its allowlist doesn't name with a reason, today only the module behind `Macaw.State.event/3`, and on a stale entry.

### 4.3 Errors are values {#core-errors}

**A failure is answered as a value, and a raise is asked for by name** (#243), as in every Macaw library:
- **Every public function that can fail on its input** (a document, attrs, a setting, a request, a host's configuration, a source's answer) answers `{:ok, value}` or `{:error, faults}`, every fault by path, or `:ok`. A host decides what a failure means; a wrong document never crashes it.
- **A function raises only as the `!` twin** of a value-answering function of the same name and arity (`Registry.new!/2` beside `new/2`, `from_config!/1` beside `from_config/1`, `Surface.build!/2` beside `build/2`), so a caller who wants the raise, a host at boot or a surface written in code, asks for it by name.
- **Nothing raises, throws or exits on input a document, a viewer or a source controls,** implicit raises included: a `Map.fetch!/2`, `hd/1` or failed match that such input could reach is a value instead, or is unreachable because the value was validated first (a `%Macaw.Surface.Validated{}` holds only what validation proved).
- **A host's configuration is input:** a configuration whose registry can't be built, or a missing ceiling, answers faults from the call it is given to (`Registry.from_config/1`, `Surface.show/2`), with the `!` twin for a boot. A call that breaks a function's own argument contract (a required `env` key of `fetch/2` or `render/3` left out, a value of the documented struct that isn't one, an `env` value `render/3` can't build a cell's context from, having no fault to answer) is a mistake in the calling code, not input, and fails as any wrong call does. A value of `fetch/2`'s `env` is still judged: one that can't fetch draws its cells `invalid` ([06 §3.5](06-pages.md#pages-surface-fetch)), and a limit is never silently off.
- **A callback a component, source or layout supplies may raise;** the core answers that as a value where its contract says so (a fetch runs in `Macaw.Data.Bounded`'s process), isolating by process and never catching with `try/rescue`.
- **Enforced in CI:** `ci/raises.exs`, the family's copy, finds every explicit `raise`, `throw` and `exit` in `lib/` and fails on one outside `ci/raises_allowlist.exs`, which names each by function with its class (`:bang`, `:compile`, `:mix_task`, `:invariant`) and reason, defaults to `[]`, and fails on a stale entry. Implicit raises are guarded by property tests: over generated malformed attrs and documents, `Surface.new/1`, `from_map/1`, `from_json/2`, `validate/3` and `show/2` answer a value.

```test:errors-values
over generated malformed attrs, documents, text, sources and env values, Surface.new/1, validate/3, show/2, from_map/1 and from_json/2 answer {:ok, _} or {:error, faults}, never a raise, and fetch/2 keeps the caller alive, as render/2 does over malformed sources; a required key left out, no struct, and a value render/3 can't build a context from fail as a wrong call does
```

### 4.4 Tests and state {#core-tests-state}

**Four rules hold in every Macaw project, so a test proves its claim on any machine, and a library's state can be held twice** (#280). They come from the family's flakes: about twenty-two of them, in four patterns (state shared across the VM or the machine, measuring the machine, random data, and races in asynchronous code), each fixed on its own until these rules named what to do instead.

1. **Time.** A claim about cost is proved by counting, in this order:
   - the operations the code performs;
   - reductions (`Process.info(pid, :reductions)`), asserted as a bound or a ratio, never an exact count, since they vary by OTP version and see neither native code nor other processes;
   - and for a claim about order, waiting on messages.

   Milliseconds are measured only when time itself is the behavior. A hang costs no reductions, so a test of giving up on one synchronizes on the source and doesn't time it. A test doesn't sleep to let something happen; it waits on the message that says it did.

   A test file defines no module after its test module, the first module that does `use ExUnit.Case` (macaw_frame#102, #103). ExUnit starts an asynchronous test module as soon as the module is loaded, so its tests can run before the rest of the file has defined a helper module they call; that race failed one of macaw_frame's tests at random in CI. A helper module goes before the test module, or into `test/support/` when more than one file uses it. A later test module of its own is fine.

   A failure has a history, and a flake is shown from it, never proven fixed by running the suite again (dco-tek/macaw/macaw#363). surfex keeps each test's pass/fail flips in the committed `.surfex/transitions.log`, each with its commit, its failure and what changed since the opposite result:
   - When a test fails, `mix surfex.failures` is read before anything else. It classes each flip as `nondeterministic`, `code_changed`, `test_changed`, `recurred` or `new`.
   - A CI test job keeps its flips as an artifact (`SURFEX_TRANSITIONS_OUT`, kept 90 days, and kept when the job fails). Whoever fixes a CI failure, or retries it, brings its flips in with `mix surfex.failures --ingest <artifact>` and commits the log.
   - Stress runs are a source of flips too, the one the history most needs, since they're where flakes show (dco-tek/macaw/macaw#390). `ci/stress.exs` keeps each run's flips and combines them into one file, `_build/surfex/stress-transitions.out` by default, and the scheduled `stress` job keeps it as an artifact the same way. Whoever reads a stress failure, in CI or locally, brings its flips in with `mix surfex.failures --ingest <file>` and commits the log, so a flake found under stress can be judged.
   - Stress runs at once, from several worktrees or projects, don't touch each other's copies (dco-tek/macaw/macaw#395). Each run copies the checkout under a root of its own in the system's tmp, `stress-<os pid>-<random hex>`, refused if it already exists, and removes that root, and only it, however the run ends, naming it in its summary. A run killed outright leaves its root; each run lists those whose pid no longer runs, and `elixir ci/stress.exs --clean-stale` removes them.
   - A flake's fix is its root cause, the fix at that cause, a regression case that fails before the fix and passes after it, and one run. There are no repeat-run proofs. A fix that doesn't hold shows as `recurred` at the next failure.
   - `mix surfex.failures --judge TEST --note NOTE` records what was done ("cause found in #N", "load-dependent, filed #N"), so the history says it.
2. **Inputs.** A guard states a function's whole range, its type included: `is_float(x) and x >= 0.0 and x <= 1.0`, never only `x >= 0.0 and x <= 1.0`, since a value that isn't a number orders above every number. Testing follows the range:
   - A property's generators stay inside the range and cover its edges, and one test goes outside it, a wrong type among its cases.
   - A fixed set of accepted values is tested exhaustively, with a small random sample from outside it.
   - Data from outside (a document, a viewer, a source, a directory, a URL) is answered as a fault at the boundary (§4.3), and is tested more broadly at random, since its domain is open.

   A case that fails inside the range is fixed in the code, or in the claim if the claim was wrong. The range is never narrowed to make a test pass. The failing case stays as a fixed regression test.
3. **Global state.** A library reads no global state: no application environment, and no process or table it didn't start and wasn't given. Every value is passed in, per call or through a process the host starts and names, so two instances can coexist and each test can start its own. An application may read its own configuration at its outer edge and hand it down. Read-only shared test infrastructure isn't shared state. One exception is recorded: `Macaw.Test.Endpoint`, the core's test endpoint. It's a named endpoint process, started once in `test_helper.exs` with every setting passed to `start_link/1`, and Phoenix keeps its configuration in `:persistent_term`. No test writes to it or depends on another test's use of it, and it gives `Phoenix.LiveViewTest` a real mount and channel. A library's compile-time build settings, which decide what is compiled and not what a call does, are outside the rule: a build has one set of code, so no call could be passed one, and two instances in a node share the build whatever is passed. Each is recorded as an exception, with its reason, in the library's spec and its allowlist. Neither alternative is better: an environment variable is the same global read under another name, and `Mix.env()` in `lib/` is a test hook in shipped code. The second recorded exception is macaw_data's `native:` and `native_probes:`, read with `Application.compile_env` in `Macaw.Data.Native.Kernels` at 5 sites ([macaw_data 04 §1.7](https://github.com/dcoai/macaw_data/blob/main/spec/04-operations.md#operations-native), macaw_data#288). `native: :optional | :required` says whether a build must have the native kernels, and `native_probes:` makes macaw_data's own test build export its allocation-probe kernels. `ci/rules.exs` is unchanged: it still flags every `compile_env`, so each build setting stays a counted, reasoned allowlist entry.
4. **Shared state.** A database, an ETS table or a process's state sits behind a behavior at the edge of its component, and the logic stays pure, so a race has only one place to live.
   - Most tests use a mock of the behavior. The mock is passed in, never swapped in globally.
   - Logic that builds a query is tested as a pure function on the structure it builds, not on the query's text.
   - One contract suite runs against both the mock and the real thing, as macaw_auth's conformance kit does.
   - A small integration set covers what a mock can't see: migrations, constraints and column limits, transactions and locking, and one round trip per query shape.

**Enforced in CI:** `ci/rules.exs`, the family's copy, reads each source's syntax tree, not its text. In test code, it fails on the clocks that time code (`:timer.tc`, `System.monotonic_time`, `:erlang.monotonic_time`, `:os.perf_counter` and `:timer.now_diff`), the sleeps (`Process.sleep` and `:timer.sleep`), and reading the node's atom count, which every process on the node moves (rule 1). It also fails on a test file (`test/**/*_test.exs`) that defines any module after its test module (rule 1); that check has no allowlist, since a trailing module can always be moved. Reading the date isn't timing. Test code is everything under `test/`, plus a file under `lib/` the allowlist names as test code that ships, such as a conformance kit. Under a library's `lib/`, it fails on `Application.get_env`, `fetch_env`, `fetch_env!`, `compile_env`, `compile_env!` and `get_all_env` (rule 3). An honest use is allowed only by an entry in `ci/rules_allowlist.exs`, which names its file, its call and how many times it appears, with the reason. More or fewer sites than the entry says fails, so the list shrinks as uses are removed and never quietly grows. The ban isn't softened for a use; each use is settled one by one. An application runs the test rules only (`--app`). A scheduled job in each project runs the suite repeatedly under load, six at a time, so a flake is found by itself rather than on a loaded runner, and a failed run is red on the project. The job starts at once (`needs: []`), apart from the check stage, so a failed check can't skip it and hide a flake (#473: on 2026-11-23 a new advisory failed `audit`, and GitLab skipped the test stage behind it, stress included). Every repository in the family carries the schedule, and claude-tools' `macaw_schedules.exs` checks both across the family. A `docs` job in each project builds its Hex docs with `MIX_ENV=dev mix docs --warnings-as-errors`, in dev since ex_doc is a dev dependency, so a reference ExDoc can't resolve (a callback named without `c:`, a link to a hidden module) fails the job rather than rendering dead on hexdocs (#361).

## 5. Order of work {#overview-order}


**Macaw builds first what its adopters consume, in the order they consume it** (macaw_compose#28). visualize moves its generic core into `macaw_layers` and `macaw_data` once, and metresis migrates once, so neither is ever blocked on Macaw features no one uses yet.

1. **`macaw_data`: the interaction event** ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-event)). It unblocks visualize's Event v2 (visualize#941).
2. **`macaw_layers`: the document kernel** ([macaw_layers 01](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md)): Document and its faults, names and term tagging, the map and JSON forms, the digest. visualize's planned extractions (#880, #893, #912) are closed there as superseded by this step.
3. **`macaw_data`: the data model** ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-data)): the columnar Table (from visualize#916), Schema, Delivery, units, quantities and facts. `Schema.to_json/1` and `from_json/1` are public, so no adopter reads a hidden function (visualize#879).
4. **`macaw_data`: the source contract and its conformance kit** ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md)), a strict superset of `Visualize.Feed`, with the budget fields and `reduced_by`.
5. **`macaw_data`: derived sources** ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)): the engine and sandbox, with `evaluate/4` (from visualize#881). **The sandbox's gates move with it** ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md#derived-gates)); until `macaw_data` passes them, visualize keeps its own sandbox.
6. **`macaw_data`: transforms, table operations and aggregates** ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md#derived-operations)). Transforms that need geometry stay in visualize.
7. **`macaw_layers`: themes** ([macaw_layers 04](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md)), with an extension point for visualize's chart theme roles; and the fragment machinery: Fragment, Use, Composite, Store and Bundle ([macaw_layers 02](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md#documents-fragments), [macaw_layers 03](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md)).
8. **Only then, `macaw_component`, `macaw` and `macaw_live`** (#137), starting with what adopters use optionally:
   1. **`macaw_component`:** the contract, the context and the mode rules, kinds, drawn states and the component conformance kit, which `macaw_frame`'s Frame implements as its second implementer (#334);
   2. **`macaw`:** surfaces with a grid region, the model boards are superseded by and the target of metresis's dashboards (metresis#452), first validated and rendered without a socket, with the built-in table (#154); then state (#164), pages and templates (#165), records (#166) and the web plans (#167);
   3. **`macaw_live`:** the runtime around them, the announcer among it ([macaw_live's spec](https://github.com/dcoai/macaw_live/blob/main/spec/README.md), #335);
   4. **`macaw_frame`:** `Macaw.Draw` first, then the frame document type, coordinate models, layer kinds, the Frame, its render targets and hooks, and the catalogs ([macaw_frame 00](https://github.com/dcoai/macaw_frame/blob/main/spec/00-overview.md), #334). Its pure parts are built beside `macaw_live`; its interactive end-to-end tests wait for it.

**Each step is released before an adopter switches to it:** tagged in git, and depended on by tag. Until then the adopter keeps a field-identical interim definition, and switches by alias. Publishing to Hex is the owner's decision and comes later.

**An adopter published on Hex switches at Hex publication** (owner, 2026-10-27; #55). Hex refuses a package with a runtime git dependency, so visualize, which is on Hex, can't depend on a foundation by git tag without stopping its own releases. It keeps its field-identical interim definition until the foundation is published on Hex, and **checks it against the real one** through a dev/test-only git dependency (which Hex ignores, as it does visualize's extla dependency): a test asserts the two definitions' fields are identical, so they can't drift. Adopters not on Hex (metresis's server, Collpa, the host libraries) switch at the git tag.

**Adoption:** visualize on `macaw_layers` and `macaw_data`, with its visuals implementing the component contract (visualize#939, #940); metresis on `macaw_data` and, for its dashboards, Macaw surfaces, migrating once from where it paused (metresis#556, #452); Collpa on `macaw` and `macaw_live` (macaw#130).

The CI dependency check (goal 6) and the example app (goal 7) are acceptance criteria of the first implementation proposal that ships code.

## 6. Status {#overview-status}

Implemented and tagged, each with its own spec, surfex and CI (#61); each library's versions are its mix.exs's and its CHANGELOG's, never the spec's (#297). **The core builds on `macaw_base`, `macaw_layers`, `macaw_data` and `macaw_component`** (#242, #246, #250, #265, #486): a delivery a source caps under a budget can hold the first rows in the order a component asks for (#241).
- **`macaw_layers`:** the document kernel (step 2, #56), and themes with the fragment machinery (step 7, #94): fragments, compose, stack and `explain` over a type's declared rules, variables, use sites, masks and composites flattened at deployment; the store behavior, the memory store, typed ids and portable bundles imported as a relocation; colors with OKLab and color-vision simulation; and the theme, its color table, ramps, roles and style palette under their contracts and contrast floors, extensions registered default closed, the color profile, the theme document and its stylesheet of `--mw-` properties. Ids on object storage stay open ([#4](https://gitlab.conet.yarina.org/dco-tek/macaw_compose/-/issues/4));
- **`macaw_data`:** on `macaw_base`, no longer on `macaw_layers` (#144, macaw_data#467); the interaction event (order-of-work step 1), the data model (step 3, #57), the source contract with its conformance kit (step 4, #58), derived sources with the sandbox and its gates (step 5, #82), and transforms, table operations and aggregates (step 6, #83): the transform and aggregate behaviors and the default-closed registry of enabled packages (macaw_compose spec/12 §1 builds on it), twelve table operations and thirteen statistics, `Macaw.Data.Ops` through which a stored function reaches them by literal name, and budget reducers by name. Geometry-needing transforms stay in visualize. Of the source contract, the behavior, description, request and parameters, finishing, push and the kit are built. Running sources on pages (pooling across pages, change notification, fetching off the caller) waits for the page runtime ([#108](https://gitlab.conet.yarina.org/dco-tek/macaw_compose/-/issues/108));
- **`macaw_component`:** order-of-work step 8.1 (#143), its own repository since #141: the component contract (the behavior, its static and configured declarations, slots and their binding check, the standard state, events, announcements, observation, shortcuts, assets, proxy routes, isolation and access), rendering (the assigns, the context, the four modes, kinds' output rules, the rendering rules, drawn states, the contained value, the client protocols: the announcer, the client bus, the event wire as the outbound edge, and the shared client module for hooks, #142, #39, #44), the package side of the registry, and the conformance kit with its checks, fixtures and the visual check set. Unstable until two implementers pass its kit (§4);
- **`macaw`**, the core, from this repository: surfaces (spec/06 §3, #154): the surface document and its cells with their forms, version line and fragment type, the short code form, layouts as a behavior with the grid, the stack, the flow and named areas, each with its classes and static stylesheet, the registry's host side, validation, fetching (budgets clamped to the ceiling, ordered, pooled within the surface, bounded) and rendering in every mode; state on a surface (spec/03 §1–§2, #262): its declaration, bindings and actions, `Macaw.State` as a pure value, the event wire's inbound edge (#292), default actions as per-cell state, so a table sorts with no declarations (#263); and persistence and snapshots (spec/03 §3–§4, #264): the persistence behavior with none, the URL and the session, restoring as untrusted input, links that work with no socket, and state snapshots; and the built-in table, status grid, stat, meter, record and feed, which pass `macaw_component`'s kit;
- **the host libraries:** `macaw_plug`, `macaw_host`, `macaw_auth` and `macaw_auth_ash`.

The rest is spec, built in the order of work (§5). Decisions are recorded on macaw_compose#1 (the anchor), #2 (vocabulary), #3 (state), #8 (templates), #9 (writes), #10 (composition effects) and #22 (agreement with visualize; the analysis is [`design/visualize-alignment.md`](../design/visualize-alignment.md)). Open and deferred questions are in [14](14-open.md).
