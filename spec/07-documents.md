# 07 — Documents {#documents}

<!-- surfex: deferred #370: documents and the sources that wait -->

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
- **Explained the same way:** **`Macaw.Surface.explain_settings/2`**, of a validated surface and a cell's name, answers `{:ok, entries}` or `:error` for a name that is no cell. Each entry is macaw_layers' provenance of the stack (`Macaw.Layers.Fragment.explain/2`), `%{path: [param], value, layer, overrode}` in name order, `layer` one of `:defaults`, `{:preset, name}` and `:cell`, and `overrode` the layers below it that held the setting, lowest first. Each layer holds its literal settings: a setting bound to state is the state's ([03 §1.4](03-state.md#state-bindings)), named in the validated cell's `bound`, so a cell whose default bindings are written out ([03 §1.3](03-state.md#state-default-actions)) explains as it did. **`Macaw.Preset.layers/3`** and **`Macaw.Preset.explain/1`** are that stack and its provenance for any defaults, preset and settings, so what is explained is what was validated.
- **The forms.** `to_map/1` writes a cell's `preset` only when it has one, so a cell with inline settings is the value it was, byte for byte; the JSON form writes the name as a string, and reads it back.
- **A reference follows its preset:** a page using a preset takes the preset's settings as the registry holds them at validation, so a change to the preset reaches every page using it at its next validation, and an inline copy stays as written.

```test:preset-stack
a cell's preset plus local overrides validates and renders as the cell with the stacked settings inline, and explain_settings names each setting's layer and what it overrode; an unknown preset and a preset of another component are faults at the cell's preset; a preset's setting the component refuses is the same fault at the same path as the setting inline
```

```test:preset-forms
a cell naming a preset round-trips through the map and JSON forms, its name read as its spelling; a cell without one writes no preset key
```

## 2. Validation time {#documents-validation-time}

<!-- surfex: deferred #370: documents and the request-time check -->

Validation runs **whenever a document is loaded**, through pure functions, in two passes:
- **The static pass**, at load: shapes and types, closed `values`, references, the page DAG, the CSP and observation plans, and `legal_for`, whose schemas come from each source's `describe`, answered at boot and cached ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-contract)). No I/O and no viewer.
- **The request-time check**, for legal values that come from data (`values_from`): a page param against the source's current values before render, an illegal one refused as `404`; a state value at each change, an illegal one refused while the state keeps its value. It runs with the request's viewer, through the source. The static pass includes each placed component's configured declarations ([05](05-components.md#components-declares)): `declarations(settings)` is called here, so slots, events, state writes, budget functions and observation are known before anything renders. (A budget's value depends on the measured size, so it is computed at render, clamped to the host ceiling.) In v1 that is at build or boot. A broken shipped document fails the build, and a broken fetched document is refused, keeping the last good version. (metresis.md C6; dcotek_web.md C13.)
