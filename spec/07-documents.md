# 07 — Documents {#documents}

Every declarative value Macaw reads is a **document**: pages, surfaces, templates, layers, themes, visualize designs, component settings and records. One kernel reads them all: the **document kernel**, specified in [macaw_layers 01](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#documents-kernel). It generalizes what visualize built for its designs, spread over `Visualize.Chart.Migration`, `Chart.Limits`, `Chart.Codec.Tags`, `Chart.Codec`, `Chart.Validator`, `Chart.Names` and `Visualize.Vocabulary` ([00](00-overview.md#overview-order) step 2). **Fragments and stacking** are specified in [macaw_layers 02](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md#documents-fragments). Both moved to `macaw_layers` with its repository (#95); what stays here is how pages and components use documents.

## 1. Everything is composable data {#documents-everything}

**Every configurable thing is a document of the fragment shape,** and there is no second configuration format (owner, 2026-10-26). That covers:
- pages, surfaces and cells;
- **component settings;**
- templates, layers, themes and styles;
- source declarations.

Each stacks, masks, validates and explains the same way ([macaw_layers 02](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md#documents-fragments)). A configured component is a stack: its defaults, then a **preset** (a fragment), then the cell's local settings. So "why is this table sorted by date?" answers through `explain`, like any other value.

**A component's settings schema is made of parameters** ([05](05-components.md#components-parameters)): typed, with a default, legal values and documentation. One shape describes every component's options, so validation, builder forms and an AI author read the same thing.

**A cell's settings may be inline or referenced.** A cell may carry a component's whole settings inline (a complete visualize design, for instance), or a reference to a preset plus local overrides. Both are the same stack and validate the same way. Inline settings keep a page in one document, which suits AI authoring; a reference keeps a shared design in the library, where every page using it follows its changes (macaw_compose#22, decision 3). This uniformity is what makes portability possible ([macaw_layers 03](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md#stores-portable)), and what lets an AI author anything through one format.

### 1.1 Presets {#documents-presets}

**A preset is a fragment of one component's settings,** kept in the library and referenced by name: `%Macaw.Preset{name, component, settings, doc}`.

| Key | Value | Default |
|---|---|---|
| `name` | its name: lower-case words joined by `_`, optionally qualified with `.` (`"ops.dense_table"`) | required |
| `component` | the name of the component whose settings it holds, as its package registers it | required |
| `settings` | its settings by parameter name, each the term it is, a binding to state (`{:state, name}`, [03 §1.4](03-state.md#state-bindings)) among them | `%{}` |
| `doc` | a line for a person | `nil` |

- **`Macaw.Preset.new/1`** builds one from a keyword list or a map with atom keys: `{:ok, preset}`, or every fault at once, by path from the preset:
  - a missing `name` or `component`, `:required` there, and one that isn't a name `{:type, :name}`;
  - `settings` that aren't a map, `{[:settings], {:type, :map}}`, and a setting's name that isn't a name `{:type, :name}` at `[:settings, name]`;
  - a `doc` that isn't a string, `{[:doc], {:type, :string}}`;
  - another key, `:unknown_key`; what isn't a map or a keyword list, `{[], {:type, :map}}`.
  - A name given as an atom is read as its spelling, and no atom is made from one.
- **Whether its settings are the component's to take is judged where it is stacked,** in a cell with the cell's own settings over it (§1.2): a preset may leave out a parameter every cell that uses it gives.
- **A package's presets are its members** answering `__preset__/0`, a keyword list or a map of a preset's keys, gathered by the registry at boot as its templates and layers are ([12 §1.1](12-registry.md#registry-host)). **`Macaw.Registry.preset/2`** answers one by name, `{:ok, preset}` or `:error`, and **`Macaw.Registry.presets/1`** every one, `{name, preset}` in name order. The registry's faults, beside its others, each failing the boot:
  - a member whose preset doesn't build, its faults at `[package, module | path]`;
  - a name two presets share, `{:duplicate_preset, name, [{module, package}, …]}` at `[]`;
  - a preset of a component no listed package provides, `{:unknown_component, name}` at `[package, module, :component]`.

```test:preset-new
a preset builds from its keys with names read as their spelling, every bad key a fault at once by path; a package's presets reach the registry by name and in name order; a preset that doesn't build, two presets of one name and a preset of a component no package provides fail the registry's boot, each at its path
```

### 1.2 A cell's settings stack {#documents-settings-stack}

**A cell names a preset with the key `preset`,** its name, or `nil`, the default, for settings carried inline ([06 §3.2](06-pages.md#pages-cells)). A cell's `settings` are then its local overrides.

- **One stack, three layers,** lowest first: the component's defaults (its parameters' `default`s), the preset's settings, and the cell's own. **`Macaw.Preset.stack/2`**, of a preset (or `nil`) and the cell's settings, answers the stacked settings: macaw_layers' cascade (`Macaw.Layers.Fragment.stack/2`) with `Macaw.Preset` as its fragment type, every setting an `:override` replaced whole by the higher layer. Inline settings are the same stack without the middle layer.
- **Validated the same way** ([06 §3.4](06-pages.md#pages-surface-validate)): `Macaw.Surface.validate/3` stacks a cell's settings before anything reads them, so a preset's setting is judged, bound and resolved exactly as the same setting given inline, its faults at the cell's own `[:cells, cell, :settings, param | path]`, whichever layer gave it. A cell with a preset and the cell with the stacked settings inline validate to the same cell and render the same markup. Beside them, at `[:cells, cell, :preset]`:
  - a name the registry holds no preset by, `{:unknown_preset, name}`;
  - a preset of another component, `{:preset_component, name, component}`, its component named.
  - With either fault the cell's own settings are judged alone, so one fault never hides another.
- **Explained the same way:** **`Macaw.Surface.explain_settings/2`**, of a validated surface and a cell's name, answers `{:ok, entries}` or `:error` for a name that is no cell. Each entry is macaw_layers' provenance of the stack (`Macaw.Layers.Fragment.explain/2`), `%{path: [param], value, layer, overrode}` in name order, `layer` one of `:defaults`, `{:preset, name}` and `:cell`, and `overrode` the layers below it that held the setting, lowest first. Each layer holds its literal settings: a setting bound to state is the state's ([03 §1.4](03-state.md#state-bindings)), named in the validated cell's `bound`, so a cell whose default bindings are written out ([03 §1.3](03-state.md#state-default-actions)) explains as it did. **`Macaw.Preset.layers/3`** and **`Macaw.Preset.explain/1`** are that stack and its provenance for any defaults, preset and settings, so what is explained is what was validated. **The layers are built when they are explained, never at validation** (#418): the validated cell holds what they are built from, its preset and its own settings, and `explain_settings/2` builds them from those and its component's defaults when it is asked, so a host validating per request and never explaining pays nothing for them.
- **The forms.** `to_map/1` writes a cell's `preset` only when it has one, so a cell with inline settings is the value it was, byte for byte; the JSON form writes the name as a string, and reads it back.
- **A reference follows its preset:** a page using a preset takes the preset's settings as the registry holds them at validation, so a change to the preset reaches every page using it at its next validation, and an inline copy stays as written.

```test:preset-explain-lazy
validating a surface of 100 cells, some through a preset and some with their own settings, builds no settings layers and reads each component's parameters once a cell for itself, at a bounded cost; explain_settings answers each cell's stack of defaults, preset and own settings as Preset.explain of Preset.layers, built when asked
```

```test:preset-stack
a cell's preset plus local overrides validates and renders as the cell with the stacked settings inline, and explain_settings names each setting's layer and what it overrode; an unknown preset and a preset of another component are faults at the cell's preset; a preset's setting the component refuses is the same fault at the same path as the setting inline
```

```test:preset-forms
a cell naming a preset round-trips through the map and JSON forms, its name read as its spelling; a cell without one writes no preset key
```

## 2. Validation time {#documents-validation-time}

Validation runs **whenever a document is loaded**, through pure functions, in two passes: the **static pass** at load (§2.1), with no I/O but each source's `describe` and no viewer, and the **request-time check** (§2.2), for legal values that come from data, with the request's viewer and through the source. In v1 the static pass runs at build or boot. A broken shipped document fails the build, and a broken fetched document is refused, keeping the last good version. (metresis.md C6; dcotek_web.md C13.)

### 2.1 The static pass {#documents-static-pass}

**The static pass checks everything a document says that needs no data:** shapes and types, closed `values`, references, the page DAG, the CSP and observation plans, and `legal_for`, whose schemas come from each source's `describe`, answered at boot and cached ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-contract)). A surface's is `Macaw.Surface.validate/3` ([06 §3.4](06-pages.md#pages-surface-validate)) and a page's `Macaw.Page.validate/3` ([06 §1.2](06-pages.md#pages-page-validate)), each answering every fault at once, by path.

- **It includes each placed component's configured declarations** ([05](05-components.md#components-declares)): `declarations(settings)` is called here, on the cell's stacked settings (§1.2), so slots, events, state writes, budget functions and observation are known before anything renders. A budget's value depends on the measured size, so it is computed at render, clamped to the host ceiling.
- **Of `values_from`, it checks what the declaration says,** never the values, which are data:
  - a page param's is a source's name and a field's joined by `.`, never beside `values` ([06 §5](06-pages.md#pages-params));
  - a state source's is the same ([03 §1.7.1](03-state.md#state-values-from)), and its source is one of the host's that describes the field, of the state's type. Each fault is at `[:state, name, :values_from]`: a source the host doesn't give, `{:unknown_source, source}`; one it gives malformed, `{:bad_source, source}`; one whose `describe` fails, `{:describe, reason}`; a field it doesn't describe, `{:unknown_field, field}`; a field of another type, `{:field_type, field, field_type, state_type}`.

```test:static-pass-values-from
a state source's values_from of the wrong form or beside values is refused as it is built; at validation a source the host doesn't give, a field it doesn't describe and a field of another type are faults at the state's values_from; it round-trips through the map and JSON forms
```

### 2.2 The request-time check {#documents-request-check}

**Legal values that come from data are checked against the source's current values, when they are used.** The values are read through the host's source, with the request's viewer, so a viewer is only ever offered, and only ever accepted, what the source shows them.

- **How the values are read:** a field whose schema declares its `values` ([macaw_data 01 §1.2](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-data)) answers them, with no fetch; any other field is fetched once, bounded as a slot's fetch is ([06 §3.5](06-pages.md#pages-surface-fetch)), and its column's distinct values are the legal ones, a category's by spelling. One field read for several params or states is read once per call, by `Macaw.Page.check/3` and `Macaw.Surface.legal/2` alike.
- **Through a source manager** (#108, #443): given `manager:`, a host's `Macaw.Surface.Reader` ([06 §3.5](06-pages.md#pages-surface-fetch)), a field without declared `values` is read as `distinct(arg, source, field, request)` instead of fetched, its `request` the check's viewer and now, once per `{source, field}` per call, in the caller's process and bounded by the reader rather than by `timeout:`. It answers a `MapSet` of the field's present values, already spelled (`Macaw.Surface.Reader.spelled/1`), taken as it is; its `{:error, reason}` is `{:unavailable, reason}`, and an answer of no form `{:unavailable, :answer}`. The source is still described, so a field it doesn't describe and a declared `values` answer as without a manager. Without `manager:`, the check reads the source as above, unchanged.
- **The env** a check takes is a keyword list: `sources:`, the host's sources by name, and `now:`, required; `viewer:`, `nil` for the anonymous viewer; `timeout:`, a non-negative integer of milliseconds, 5 seconds by default; `manager:`, `nil` (none) or a reader. Its faults, every one at once, by key: what isn't a keyword list, `{[], {:type, :keyword}}`; a missing `sources:` or `now:`, `:required`; `sources:` that aren't a map, `{:type, :map}`; a `now:` that isn't a `DateTime`, `{:type, :time}`; a bad `timeout:`, `{:type, :non_neg_integer}`; a `manager:` that is neither `nil` nor a reader, `{:type, :reader}`; a key given twice, `:duplicate`; another key, `:unknown_key`.
- **A check that can't be made is never a pass.** A source the host doesn't give is `{:unknown_source, source}`, one it gives malformed `{:bad_source, source}`, a field the source doesn't describe `{:unknown_field, field}`, and a source that can't answer now (it fails, crashes, hangs past the timeout or can't describe itself) `{:unavailable, why}`.

**A page param** is checked before anything renders, after `Macaw.Page.params/2` ([06 §5](06-pages.md#pages-params)). **`Macaw.Page.check/3`**, of a page, the params `params/2` answered and an env, checks each param `Macaw.Page.values_from/1` names whose value isn't `nil`, in name order:
- `{:ok, params}` when every one is among its source's current values;
- `{:not_found, faults}`, a `404`-class refusal as `params/2`'s is, each illegal value `{[name], {:not_allowed, value}}`: the host answers `404` and renders nothing of the page;
- `{:error, faults}` when a check can't be made, each at `[name]`, or the env's faults: a host answers it as its own fault, never as a `404`, since the URL may be good.

**A state value** is checked at each change, and an illegal one is refused while the state keeps its value ([03 §1.7.1](03-state.md#state-values-from)).
- **`Macaw.Surface.legal/2`,** of a validated surface and an env, reads the current values of every state source declaring `values_from`: `{:ok, legal}`, each such state's values by name as a `MapSet`, a category's by spelling, or `{:error, faults}`, the env's faults, and a state whose values can't be read at `[:state, name, :values_from]`. **Each value is spelled once, when it is read,** so a write's check is a membership test of each value written, at a cost that doesn't grow with the legal values (#413).
- **`Macaw.Surface.legal/3`,** of a validated surface, an env and `names:`, answers `legal/2`'s values of the named states only (#456), so a host checking one event reads only the states its actions write (`Macaw.State.writes/2`). Each named state declaring `values_from` answers its set as `legal/2` does, each `{source, field}` among them read once; a named state that doesn't declare `values_from`, a standard state ([03 §1.2](03-state.md#state-standard)) or a preference ([03 §1.7.3](03-state.md#state-preferences)) among them, answers no entry and reads nothing; the surface's other states are never looked at, so the cost is the named sources', whatever the surface's size. A name no state has is `{[:names], {:unknown_state, name}}`, names that aren't a list `{[:names], {:type, :list}}`, and another option `{[key], :unknown_key}`, with the env's faults at once. `legal/2` is it with every name.
- **`Macaw.State.apply/3`'s `legal:`** takes them ([03 §1.5](03-state.md#state-value)), `%{}` by default. A write to a `values_from` state, or each value of a `multi` one's, must be among them: one outside them is `{:not_allowed, value}` at `[:state, name]`, and with none given for the state `{:unchecked, :values_from}` there, so a change that wasn't checked is never applied. `nil` is always legal, so clearing a state needs no check. As for every fault of `apply/3`, nothing is applied. An entry is a set, as `legal/2` reads it, or a list, spelled at each call. A `legal:` that isn't a map is `{[:legal], {:type, :map}}`, and an entry that is neither a set nor a list `{[:legal, name], {:type, :list}}`.
- **What a host does:** read the legal values when it builds the state and again whenever the source changes, and give them to every `apply/3`, and to the render, whose view controls offer them ([05 §6.7](05-components.md#components-controls)). A value restored from persistence or put from an owner is judged by its type and values ([03 §3.2](03-state.md#state-persistence-restore)); the check is the change's. A URL a visitor submits is checked as a change is by `Macaw.State.restore/4` with `legal:`, so a hand-made value outside the data is refused.

```test:values-from-page
a page param among its source's current values passes check/3, one outside them is {:not_found, [{[name], {:not_allowed, value}}]} before render, an atom compared by its spelling, a nil value unchecked, and a field whose schema declares its values answered with no fetch; an unknown source, a malformed one, an unknown field and a source that can't answer are {:error, faults} at the param, and a bad env its faults by key
```

```test:values-from-state
legal/2 reads a values_from state's current values through its source; apply/3 with legal: applies a value among them and refuses one outside them at [:state, name] with the state unchanged, refuses any write it isn't given values for as {:unchecked, :values_from}, and always applies nil; a bad legal: is a fault, and a source that can't answer is legal/2's fault at the state's values_from
```

```test:values-from-manager
with a manager, check/3 and legal/2 read each {source, field} through distinct/4 once per call, two params or states of one field read once, a field whose schema declares its values read with no call, and over generated rows answer what the direct path answers; a reader's error is {:unavailable, reason}; a manager that is not a reader is a fault at [:manager]; without one, check/3 too reads one field once for several params
```

```test:values-from-names
legal/3 with names: answers, for each name, what legal/2 answers for it, a state with no values_from, a standard one or a preference no entry; it reads only the named states' sources, at a cost that doesn't grow with the surface's other values_from states; an unknown name is {[:names], {:unknown_state, name}}, and bad options are faults by key with the env's
```

```test:values-from-set
legal/2 answers a values_from state's legal values as a set; one event's check against 10,000 legal values costs the reductions it costs against 10, for a state and a multi one
```
