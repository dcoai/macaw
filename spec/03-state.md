# 03 — State, exports and the page DAG {#state}

Interaction is state, and state is a source. A selection, a time window, a variable, a set of chosen skills and an open menu branch are **state sources**: typed values held by the runtime, written by events, and read like any other source. State sources and exports satisfy the source contract ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-contract)), which is how slots and derived sources ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md#derived-inputs)) read them.

## 1. State sources {#state-sources}

- **The runtime holds state, and events change it.**
  - A state source is a typed value held by the runtime, changed only by events, and read like any other source.
  - Components hold no storage and no adapter, so state can be shared, recorded and tested in one place (macaw_compose#3).
- **The two ways a state source changes:**
  - **A standard state source** (§1.2) is written by fixed name by the components that declare it in `writes` ([macaw_component 01 §1.5](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-state)). Its meaning is the component's: a brush writes `window`, and a pick writes `selection`. The runtime applies the event the component emits.
  - **Every other state source** is written by a **cell action** (§1.3): the page author maps a component's event to a `set` of it. A component never names a state source whose meaning it doesn't own.
- **`Macaw.State` holds the values** (§1.5). It is a pure value, as `Macaw.Data.Derived.Engine` is: no process, no clock, and no I/O. A host applies an event and renders again: `handle_event → Macaw.State.apply → show`. Nothing in this library starts a process for state; a live runtime around it is `macaw_live`'s.
- **With no socket, the initial values are the rendered state,** so bots and no-JS visitors get a meaningful page (dcotek_web.md C2). With no `state:` given, `Macaw.Surface.show/2` renders every state source at its initial value, exactly as `Macaw.State.new/2` would build it.

### 1.1 Declaring state on a surface {#state-declare}

**A surface gains the key `state`:** its state sources by name, a map, `%{}` by default. Each entry is `%Macaw.State.Source{type, values, initial, scope}`:

| Key | Value | Default |
|---|---|---|
| `type` | a type, as a parameter's: `:time`, `:number`, `:category`, `:text` or `:point`, macaw_data's ([macaw_data 01 §1.2](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-data)), or `:color`, macaw's own (below) | required |
| `values` | the closed list of legal values, each of the type; `nil` for any value of the type | `nil` |
| `values_from` | legal values from data, `"source.field"`, checked at each change, never beside `values` (§1.7.1) | `nil` |
| `multi`, `max` | whether it holds several values, a list of distinct values of the type, and the most it holds (§1.7.1) | `false`, `nil` |
| `initial` | the value before any event: a literal of the type and among `values`, `nil` for no value, `{:host, key}`, a value the host gives `Macaw.State.new/2` under `key`, a name, or `{:param, name}`, the page param `name` ([06 §5](06-pages.md#pages-param-initial)) | `nil` |
| `scope` | where it lives (§2): one of the seven scopes of §2.1, `:local`, `:surface`, `:page`, `:region`, `:session`, `:viewer` or `:shared` | `:surface` |
| `persist` | whether a host's persistence keeps it (§3.1): `false` keeps it out | `true` |
| `snapshot` | whether a state snapshot holds it (§4): `false` keeps it out of snapshots, even when it persists | `true` |

```elixir
Macaw.Surface.build!("status",
  state: %{
    "sort" => %{type: :text, initial: "latency"},
    "order" => %{type: :category, values: ["asc", "desc"], initial: "asc"},
    "region" => %{type: :category, values: ["eu", "us"], initial: {:host, "region"}}
  },
  cells: [...]
)
```

- **Building one:** `Macaw.Surface.new/1` builds each entry with `Macaw.State.Source.new/1`. Every fault comes at once, at `[:state, name | path]`:
  - a state name that isn't a name, nor a cell-qualified name `<cell>.<param>` (§1.3): `{:type, :name}` at `[:state, name]`;
  - a cell-qualified name whose cell is no cell of the surface: `{:unknown_cell, cell}` there;
  - an entry that isn't a map: `{:type, :map}` there;
  - an unknown key: `:unknown_key`;
  - a missing `type`: `:required`;
  - a `persist` or `snapshot` that isn't a boolean: `{:type, :boolean}` at `[..., :persist]` or `[..., :snapshot]` (§3.1, §4);
  - a type outside the six: `{:enum, types}` at `[..., :type]`;
  - a `values` that isn't a non-empty list of the type, or that names a value twice: `{:type, {:list, type}}` or `{:duplicate, value}` at `[..., :values]`;
  - an `initial` that isn't of the type: `{:type, type}` at `[..., :initial]`;
  - an `initial` not among `values`: `{:not_allowed, value}` there;
  - a `{:host, key}` or `{:param, name}` whose key isn't a name: `{:type, :name}` there;
  - a scope outside the seven: `{:enum, scopes}` at `[..., :scope]`, `scopes` being `Macaw.State.scopes/0` (§2.1).
  - A literal or a state name given as an atom is read as its spelling, and no atom is made.
- **The names `selection` and `window` are the standard state sources'** (§1.2). They exist without being declared. Declaring one is `{:standard, name}` at `[:state, name]`, since the standard source's type is fixed.
- **An undeclared name a binding or an action names** is `{:unknown_state, name}` at that binding's or action's path, at validation (§1.3, §1.4). The two standard names are known whether or not any component writes them.
- **The forms.** `to_map/1` writes `state` only when it isn't empty, each entry as its map with its defaults left out, so a surface with no state is the value it was before this key existed, byte for byte. The JSON form writes:
  - `{:host, key}` as `{"$host": key}`, and `{:param, name}` as `{"$param": name}`;
  - an entry's `type` and `scope` as `$atom` tags of the document's own words, which a reader knows without a vocabulary.
- **The version stays 1.** The key is additive: a document without it reads as before, and a reader that predates it refuses it as `:unknown_key`.
- **As a fragment type,** `state` is a `:union` by name, like `cells`, so a layer adds or replaces state sources by name.

```test:state-entries
a surface's state builds from its entries with values, initial and scope defaulted; every bad name, entry, key, type, values list, initial, host key and scope is a fault at once at [:state, name | path]; declaring selection or window is {:standard, name}; no atom is made from a name or a literal
```

```test:state-forms
a surface with state round-trips equal through its map and JSON forms, a host initial as $host; a surface with no state writes no state key, byte for byte as before; a layer adds and replaces state sources by name
```

**`:color` is macaw's own type** (#479, #481). macaw_data holds no color ([macaw_data 01 §1.7](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-colors)), so the type is macaw's, for a state source, a page param ([06 §5](06-pages.md#pages-params)) and a template param alike, and judged by macaw itself, never by macaw_data:
- a color is a **color value** a theme reads ([macaw_layers 04 §1.3](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md)): a literal, `%Macaw.Layers.Color{}`, or a theme's name or a transform of one (`{:color, "good"}`, `{:alpha, {:color, "bad"}, 0.74}`, `{:ramp, "status", 0.5}`), each name one a theme may hold. **Never a string:** CSS text is read into a literal at the edge, by the text and wire forms (§3, §6);
- to macaw_data, a `:color` parameter is a `:term` one, which takes any value, and each value of it, its default, its `values` and a given value, is judged a color here, `{:type, :color}` at its path when it isn't. A state source's values and its writes are judged the same way;
- where a color lands in a macaw_data table, it is a `:term` column, and a built-in draws such a cell as the color it is: a literal as its CSS text, a theme's color as its name.

```test:state-color-type
a :color state source, page param and template param take a literal and a theme color and refuse a string, a bad name and a number, {:type, :color} at their path, with no color code of macaw_data's; a :color parameter is a :term one to macaw_data; a built-in table draws a :term column of colors, literal and theme, and any other term without raising
```

### 1.2 The standard state sources {#state-standard}

**Two standard state sources** cover the cases with fixed schemas (visualize.md C5, C7; metresis.md C5). Their names and types are macaw_component's vocabulary, `Macaw.Component.State.standard/0`, so a component and the core agree on them by construction ([macaw_component 01 §1.5](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-state)). Both live at `:surface` scope, and both start `nil`.

- **`selection`** is a declared identity (`:identity`): a scalar, or a map of a field to a scalar, or `nil` for nothing selected.
  - **Written by an event that carries an identity:** every event a component emits that has a non-`nil` `identity` writes it, when that component declares `writes` of `selection`. A pick writes the item's declared identity ([macaw_data 01 §8](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-event)).
  - **Cleared by a `set` action** whose value is `nil` (§1.3).
  - **One selection per scope instance.** Two tables on one surface that both write `selection` share one selection (§2).
- **`window`** is a window (`:window`), with an optional `as_of` instant that reads the data as it was then ([08](08-records.md#records-requery)):
  - `nil`, everything;
  - a time window, `%{last: seconds}` (a positive number) or `%{from: t, to: t}` in UTC;
  - a numeric range, `%{from: n, to: n}` of two numbers, as a brush over a `:number` axis writes it ([macaw_frame 05 §6.1](https://github.com/dcoai/macaw_frame/blob/main/spec/05-data-and-state.md#data-brush));
  - a box, `%{box: %{west, south, east, north}}` in degrees, as a geographic pan writes it ([macaw_frame 05 §6.4](https://github.com/dcoai/macaw_frame/blob/main/spec/05-data-and-state.md#data-pan)): the request's `box` as macaw_data judges it, latitudes −90 to 90 with `south` at most `north`, longitudes −180 to 180, `west` east of `east` crossing the antimeridian.

  In each range `from` is not after `to`, and both ends are of one kind: two numbers, or two UTC times.
  - **Written by an event that carries a window and no identity:** an event a component emits with a `nil` `identity` whose `value` is `nil` or a map writes it, when that component declares `writes` of `window`. A `nil` value clears the window to everything, and a map that isn't a window is `{:type, :window}` at `[:state, "window"]`, the state unchanged.
  - **Applies only where its kind of field is.** A slot reads the window only when its source's schema has a window field the window is of ([macaw_data 01 §1.5](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-window)): a time window a `:time` field, a numeric range a `:number` field, a box a `:point` field. Any other slot reads no window: its request is unchanged by it, and a slot with no window field is never re-fetched for it.
  - **How a slot reads it:** a time window or a numeric range is its request's `window`, `[from, to]`, and a box its request's `box` ([macaw_data 01 §2.3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-request)). `%{from, to}` gives the range directly. `%{last: seconds}` is `[now - seconds, now]`, against the surface's now as `fetch/2` takes it. `nil` gives no window. `as_of` goes in the request's `as_of` where the window reaches, for a source that supports `:as_of`.
- **A scene's playhead** is the window plus `as_of`.

The other standard sources, the preferences among them, are §1.7's.

```test:state-standard-writes
selection and window exist undeclared at :surface scope starting nil; an event with an identity writes selection only from a component declaring writes of it; an event with no identity and a window value writes window, nil clearing it, only from a component declaring writes of it; two components writing selection share one value; a value of the wrong type is refused and the state unchanged
```

```test:state-window-time
a window change reaches the requests of slots whose source has a :time window field, a last window resolved against the surface's now, and leaves slots without one unfetched and unchanged
```

```test:state-window-shapes
window takes a time window, a numeric range and a box, each with an optional as_of, through apply/2, the wire and persistence; an inverted or mixed range, a box out of range or with a missing or extra bound, an unknown key and a value of no window shape are {:type, :window} or the key's fault, the state unchanged; over generated windows apply/2 never raises
```

### 1.3 Writing state: events and actions {#state-actions}

**A component emits events and never decides what they mean.** Its **placement** decides, by declaring **actions**: a cell gains the key `actions`, a list; with no key, its component's default actions apply (below), and `[]` is none. Each action maps one of the component's declared events to an effect (macaw_compose#22, R9). This section specifies the `set` effect and the `reset` effect (below). `navigate` is pages' ([06 §5](06-pages.md#pages-actions), #165).

```elixir
cells: [
  {"macaw.table",
   source: "services",
   settings: %{"sort" => {:state, "sort"}},
   actions: [%{on: "sort", set: "sort", value: {:event, :value}}]}
]
```

- **An action** is `%{on: event, set: state, value: {:event, path}}`. Its keys:
  - `on`: an event the cell's component declares;
  - `set`: a state source's name, declared on the surface or standard;
  - `value`: the field of the event that becomes the state's value.
- **The event paths** are the five fields of an event an action may read, `Macaw.State.event_paths/0`. It is macaw_component's own list, `Macaw.Component.Declarations.event_paths/0`, the one its default actions take (macaw_component#22), `"key"` and `"field"` standing for any name:

  | Path | Reads |
  |---|---|
  | `{:event, :value}` | the event's own value |
  | `{:event, [:value, key]}` | the entry `key` of a map value |
  | `{:event, :identity}` | the event's identity |
  | `{:event, [:identity, field]}` | one field of a map identity |
  | `{:event, [:row, field]}` | one field of the event's row |

  `key` and `field` are names. Only the named field is read: the row itself is never held, recorded or compared. A path whose field the event doesn't carry (a `nil` value, a missing key) reads `nil`.
- **Several actions on one event run in their declared order,** after the standard writes of §1.2. One event may set several state sources. Two actions that set one state leave it at the later one's value.
- **Validated with the surface** (§1.4's pass), every fault at once, at `[:cells, cell, :actions, i | path]`:
  - an action that isn't a map: `{:type, :action}` at `[..., i]`, and the actions not a list `{:type, :list}` at `[:cells, cell, :actions]`;
  - a missing `on`, `set` or `value`: `:required` at its key, and any other key `:unknown_key`;
  - an `on` the component doesn't declare (`Declarations.emits?/2`): `{:undeclared, event}` at `[..., :on]`;
  - a `set` naming no state source: `{:unknown_state, name}` at `[..., :set]`;
  - a `value` that isn't one of the five paths: `{:type, :event_path}` at `[..., :value]`.
  - A cell whose component is unknown, or whose settings fail, has `{:unchecked, :component}` or `{:unchecked, :settings}` at `[:cells, cell, :actions]`, as its slots do ([06 §3.4](06-pages.md#pages-surface-validate)).
- **The value's type is judged when the event arrives** (§1.5). An event's value is known only then, so an action that would write a wrong type is refused at `apply/2`, and the state is left unchanged.
- **The forms.** An event path is written `{"$event": "value"}` or `{"$event": ["value", "sort"]}`. Its first word reads back as the atom it was, and a key or field as the name it is.

```test:state-cell-actions
a cell's actions build and round-trip through the map and JSON forms; an action on an undeclared event, setting an unknown state, with a path outside the five, or not of an action's shape, is a fault at its path, all at once; a cell whose component or settings fail has its actions unchecked; event_paths/0 is the five paths
```

#### Resetting state: the `reset` action {#state-reset}

**A `reset` action takes the view back to where the page started** (#448): the sort, the filters, the selection and the window, with no host code. With URL persistence a reload brings a change back, so a reset is the visitor's only way back without editing the URL.

```elixir
cells: [
  {"macaw.table", source: "services"},
  {"app.button", name: "reset", actions: [%{on: "press", reset: :view}]}
]
```

- **A reset action** is `%{on: event, reset: target}`, beside `set` and `navigate`. Its target is one of:
  - **`:view`**, every `:surface` state: the declared ones, the variables, each cell's per-cell state (its sort, its order, its range) and the standard `selection` and `window`;
  - **`:page`**, a page-level reset: every `:surface` state and every `:page` one;
  - **`:all`**, the view and the data: every state `:view` takes back, and every overlay of the surface cleared, the visitor's rows added and removed ([13 §3.6](13-writes.md#writes-overlay-reset), #453);
  - **a list of names**, the named states, at least one and each once. It may name a state of any scope a view holds, `:region` and `:viewer` among them, and a preference such as `theme` (§1.7.3).
- **What a reset never takes back:**
  - a **preference** unless it is named: `:view` and `:page` leave the viewer's theme, zone, units and shortcuts as they are;
  - a **`:session` or `:shared` state**, even when named: they are the visit's and every viewer's, never one view's;
  - a **mirror** (§5.2), whose value is its export's, put by the page.
- **Each state goes back to its value in the state `new/2` built** (`initial`), never to a snapshot of what a value resolves against: a window of `last` resets to a window of `last`, resolved against each fetch's now ([06 §3.5](06-pages.md#pages-surface-fetch)), not against the page's load time.
- **Initials are judged against current data.** Given the current legal values of a `values_from` state (§1.7.1), `apply/3`'s and `reset/3`'s `legal:`, its initial is judged against them as a change is ([07 §2.2](07-documents.md#documents-request-check)), the rule `restore/3` applies to a URL. An initial no longer among them falls back to `nil`, which is always legal: a state's declared default is its literal `initial`, the very value judged, and a `{:host, key}` or `{:param, name}` initial declares none. The drop is reported by `reset/3`, `{:not_allowed, initial}` at `[:state, name]` (below). An illegal value is never written. A state the host gives no legal values for resets to its initial as the fresh page holds it, since the page started there.
- **Built** with the cell, every fault at once at `[:cells, cell, :actions, i | path]`: `on` and `reset` as an action's (§1.3); a target none of the four, or an empty list, `{:type, :reset}` at `[..., :reset]`; a name that isn't one `{:type, :name}` at `[..., :reset, j]`, and one given twice `{:duplicate, name}` there; `set`, `value`, `navigate` or `params` beside `reset` `:one_effect` at `[..., :reset]`, since an action has one effect; any other key `:unknown_key`.
- **Validated with the surface** (§1.4's pass), each name at `[..., :reset, j]`: a name of no state source, `{:unknown_state, name}`; a `:local` one, `{:local_state, name}`; a mirror, `{:mirrored, name}`; a `:session` or `:shared` one, `{:reset_scope, scope}`. An own reset action on an event turns off the component's default actions on it, as any own action does.
- **Applied by `apply/2`,** in the cell's declared order with its other actions, so a later `set` on the same event writes over the reset. Its answer is the names whose values changed, so `affected/2` fetches and renders exactly the readers of the states the reset moved: a state already at its initial value isn't among them, and a request param left as it was fetches nothing. `apply/3`'s `scopes:` leave a reset of another scope's state to its holder, and `writes/2` lists every state a reset action takes back, by identity, in the actions' declared order and each once, so a view's reset sends nothing to the visit's process, and a runtime that gives `legal:` for the names `writes/2` answers judges every reset initial. With `legal:` a fallback is applied as `reset/3` applies it and `apply/3` answers its changed names as for any event; it reports no drop. A host reads the drops from `reset/3`, which answers them.
- **`Macaw.State.reset/3`,** of a state, a target and opts, is the effect alone, pure, for a host's reset of its own: `{:ok, state, changed, dropped}`, `changed` in name order, `dropped` the fallbacks above, or `{:error, faults}` with nothing reset. `reset/2` is it with no opts.
  - **Its opts:** `legal:`, as `apply/3` takes it. Opts that aren't a keyword list are `{[], {:type, :keyword}}`, an unknown opt `{[key], :unknown_key}`, and a `legal:` `apply/3` refuses its faults.
  - **Its faults:** a target none of the four, `{[:reset], {:type, :reset}}`; and at `[:reset, i]`, a name of no held state `{:unknown_state, name}`, a `:local` one `{:local_state, name}`, a mirror `{:mirrored, name}`, a `:session` or `:shared` one `{:reset_scope, scope}`, and a name given twice `{:duplicate, name}`.
  - **It costs the states it resets, never a pass over every state the surface holds:** `new/2` lists, once, the names a `:view` and a `:page` reset take back, and a named reset looks each name up. Resetting a view of a few states costs the same on a surface that also holds 10 other states and 1,000.
- **Persistence** follows from the values: `persist/3` writes only values that differ from their initial ones (§3.2), so after a reset the carrier holds none of the reset states. After a URL reset a shared link is the plain page.
- **With no socket,** the reset control renders as a link, as the table's sort headers do (§3.3): the link builder applies the event as a click would, so its `href` is the page's URL with the reset states' parameters removed and the visit's other params kept. A `reset: :all` that would clear a visitor's changes to a source's rows is a write held on the server, so it has no link and is a POST through `Macaw.State.submit/4` ([13 §3.6](13-writes.md#writes-overlay-reset)).
- **Data:** a reset never touches a source. `:all` takes back the visitor's changes to a source's rows, which are the visitor's overlay, never the source's ([13 §3.6](13-writes.md#writes-overlay-reset)).
- **The forms** write the action as it is held, `:view` and `:page` as the document's words and a list as its names; it round-trips through `to_map/1` and `from_map/1`, and through `to_json/1` and `from_json/2`.

```test:state-reset-action
a reset action of view, page or names builds and round-trips through the map and JSON forms; a target none of the four, an empty or bad name list, a name given twice, set or navigate beside reset and an unknown key are faults at their paths; at validation an unknown, local, mirrored, session or shared name is a fault at its index, all at once, and an own reset action turns off the component's defaults on its event
```

```test:state-reset-pure
reset/3 takes a view's surface states back, a page's surface and page states, and named states, a viewer preference only when named; session and shared state are refused even when named, with unknown, local, mirrored and duplicate names and a bad target or opts, nothing reset; it answers the changed names in name order
```

```test:state-reset-fresh
over generated sequences of view changes, reset: view through apply/2 gives the state of the fresh page, viewer, session and shared state untouched, and the persisted URL is the plain page's
```

```test:state-reset-live
a reset action through apply/2 answers the changed names, so affected/2 fetches and renders exactly their readers; a state already at its initial value changes nothing; writes/2 lists every state it takes back, a view's all of :surface scope, so nothing is sent to the visit; a later set on the same event writes over it
```

```test:state-reset-links
rendered socketless with links, a reset control is a link to the page's URL with the reset states' params removed and the visit's other params kept, and following it renders the starting page
```

```test:state-reset-legal
given legal values, an initial no longer among them falls back to nil, reported by reset/3 by path, and an illegal value is never written; a live runtime giving apply/3 legal: for the names writes/2 answers judges a reset's initials, and apply/3 answers validly; a relative window resets to a window resolved against each fetch's now, not the page's load time
```

```test:state-reset-cost
resetting a view costs the same reductions on a surface holding 10 other states and 1,000, and a named reset of one state the same on 10 states and 1,000
```

#### Default actions: per-cell state {#state-default-actions}

**A sortable table takes one line:** `{"macaw.table", source: "services"}` sorts, with no state, binding or action written (#263). The component declares its **default actions** ([macaw_component 01 §1.6](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-events), its `actions` declaration), each an event setting one of its own bindable parameters from one of the five paths, and validation resolves them for each cell that doesn't override them.

- **What a default action gives the cell,** for each default action `%{on: event, set: param, value: path}` that applies:
  - a state source **`<cell>.<param>`**, the cell's own (§2), of the parameter's type and legal values, at `:surface` scope, its initial value the cell's literal setting of the parameter, else the parameter's default;
  - the parameter **bound** to it, as `settings: %{param => {:state, "<cell>.<param>"}}` would;
  - the **action** `%{on: event, set: "<cell>.<param>", value: path}`.
- **What overrides it,** for that parameter or that event alone:
  - the cell's own binding of the parameter, `{:state, name}`: the default actions setting it don't apply, and no state is made for it;
  - any action of the cell's own on the event: the default actions on that event don't apply;
  - `actions: []`: none apply. A cell with no `actions` key takes its component's defaults; `[]` is written in every form, so it round-trips.
  - A literal setting overrides nothing: it is the state's initial value.
- **Applied in order:** a cell's own actions run first, then the defaults that apply, each in its declared order.
- **Validation resolves them,** like the source shorthand ([06 §3.2](06-pages.md#pages-cells)), since only the component knows its defaults. `Validated` holds the explicit wiring: its `state` is every state source, the declared and the per-cell, and each cell's bindings and actions include the defaults'. `Macaw.State.new/2` builds every one, `get/2` reads one by its name (`"table_services.sort"`), and `event/3`, `apply/2` and `affected/2` treat it as any declared state. The stored document keeps the short form.
- **`Macaw.Surface.expand/2`,** of a surface and the host's registry, answers the surface with every default written out: each per-cell state declared under its name, each parameter bound, and each cell's actions listed in full, so nothing is hidden and an author can see or copy it. It validates to the same cells and state as the short form, and expanding again changes nothing. A cell whose component the registry lacks, or whose declarations fail, is left as written, for validation to report.
- **A cell-qualified name** `<cell>.<param>` may also be declared by hand: it is how `expand/2` writes the state. Its cell must be a cell of the surface (§1.1).
- **Per-cell state depends on the cell's name,** so a name that can change under the author is refused. A cell named from its component and its source (`table_services`) keeps its name: reordering the list changes nothing, and binding another source makes it another cell, which is right. A **numbered** name (`table_services_2`) is the second such cell, and swaps with the first when the list is reordered, silently moving the state to the other cell. So a cell with per-cell state whose name is its derived base numbered is `{:name_required, :implicit_state}` at `[:cells, name]`. The rule reads the name's spelling, since a document holds the same name however it was written: naming the cells otherwise, or turning the defaults off, answers it.

```test:state-defaults
a cell takes its component's default actions as per-cell state named <cell>.<param>, of the parameter's type and values, initial its literal setting else the default, bound and set by the action; a binding of the parameter, an action of the cell's own on the event and actions: [] each turn off what they cover; a numbered derived name with per-cell state is {:name_required, :implicit_state}; two tables over two sources sort independently; a component with no defaults is unchanged
```

```test:state-expand
expand/2 writes each cell's per-cell state, bindings and actions out, validating to the same cells and state as the short form; expanding twice changes nothing; a cell whose component is unknown is left as written; actions: [] round-trips through the map and JSON forms; a cell-qualified state name must name a cell
```

### 1.4 Reading state: bindings {#state-bindings}

**A component reads a state source it doesn't write** in one of three ways, and never by asking another component:
- **a setting bound to it:** `settings: %{"sort" => {:state, "sort"}}`, on a parameter the component declares `bindable` ([macaw_component 01 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-parameters));
- **a slot's request param bound to it:** `slots: %{"series" => %{source: "cpu", params: %{"aggregation" => {:state, "agg"}}}}`, so a control changes what is fetched;
- **a slot bound to it:** `source: {:state, "agg"}`, read like any other source: a delivery of one row, `%{name => value}`, and no rows while the value is `nil`. Only a declared state source can be bound as a slot. A standard one has no table shape, and is read through a request param or, for `window`, through the time field (§1.2).

**Validated by `Macaw.Surface.validate/3`,** every fault at once, beside the faults [06 §3.4](06-pages.md#pages-surface-validate) lists:
- **On a setting:**
  - an unknown state: `{:unknown_state, name}` at `[:cells, cell, :settings, param]`;
  - a parameter the component doesn't declare `bindable`: `{:not_bindable, param}` there;
  - a state whose type isn't the parameter's: `{:state_type, name, state_type, param_type}` there;
  - a parameter with `values` and a state with no `values`, or with values not all among the parameter's: `{:state_values, name}` there.
  - Declarations read a bindable parameter at its default whatever the settings say ([macaw_component 01 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-parameters)). So validation hands `Macaw.Component.declarations/2` the settings with each bound parameter at its default, and the binding can never change the page's shape.
- **On a request param:**
  - an unknown state: `{:unknown_state, name}` at `[:cells, cell, :slots, slot, :params, param]`.
  - A literal initial value is judged against the source's declared param by `Macaw.Data.Parameter.validate/2`, its faults at that path: an initial value the source refuses is a fault at validation, not at fetch. A `{:host, key}` initial is judged the same way by `Macaw.State.new/2`, once the host has given it (§1.5).
- **On a slot bound to a state:**
  - an unknown state: `{:unknown_state, name}` at `[..., slot, :source]`;
  - a standard one: `{:standard, name}` there.
  - The slot's schema is one field named as the state, of its type, and the slot's fields are checked against it as any binding's are.
- **The forms.** A binding is written `{"$state": name}`, a name.
- **`Validated` holds each binding,** so fetching, rendering and `Macaw.State.affected/2` read where each state is bound without walking the document again.

**Bound values are resolved before anything else runs:**
- **A setting's bound value** replaces the binding in the settings a component renders with, and in the settings its budget and order are asked for, so a sort bound to a state fetches its rows in that order. A `:pure` component renders again at the new value. A `:contained` one receives it through its `bound/3` transition and then renders ([macaw_component 02 §7](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-contained)).
- **A request param's bound value** is resolved and judged before `Macaw.Surface.fetch/2` pools ([06 §3.5](06-pages.md#pages-surface-fetch)), so pooling compares the params actually sent and their orders. A value the source's declared param refuses (its type or legal values) is a fault from `Macaw.State.apply/2`, which leaves the state unchanged (§1.5).

```test:state-bound
a setting, a request param and a slot bound to a state validate; an unknown state, a parameter that isn't bindable, a state of another type or with values outside the parameter's, an initial value the source's param refuses and a slot binding's fields the state's schema lacks are faults at their paths, all at once; declarations see each bound parameter at its default; bindings round-trip through the map and JSON forms as $state
```

```test:state-render
with no state a surface renders its bound settings and params at their initial values, the same as show/2 given Macaw.State.new/2's state; given a state, a pure cell renders at its values and a contained cell receives them through bound/3; a bound request param is resolved before pooling, so slots pool only on equal resolved params; a surface with no state renders byte for byte as before
```

### 1.5 `Macaw.State`: the value {#state-value}

**`%Macaw.State{}` is the state of one validated surface:**
- the value of each state source, its declared ones and the two standard ones;
- what applying an event needs, copied from the validated surface: each source's type and legal values, each cell's declared events, its `writes` and its actions, and where each state is bound.

It holds no process, no clock and no reference to a host, so two states built from equal inputs are equal. Equal states give equal results from every function here.

- **`Macaw.State.new/2`**, of a validated surface and opts, answers `{:ok, state}` at every source's initial value, or `{:error, faults}`. Its opts:
  - `host:` is the host's values for the `{:host, key}` initials, a map of name to value, `%{}` by default.
  - `params:` is the page's params for the `{:param, name}` initials, as `Macaw.Page.params/2` reads them, `%{}` by default ([06 §5](06-pages.md#pages-param-initial)).
  - Its faults, every one at once, each at `[:state, name, :initial]`:
    - a key the host doesn't give: `{:missing_host, key}`;
    - a param the page doesn't give: `{:missing_param, name}`;
    - a value not of the type: `{:type, type}`;
    - a value not among `values`: `{:not_allowed, value}`;
    - an initial value bound into a request param that the source's declared param refuses: the param's faults at `[:cells, cell, :slots, slot, :params | path]`, a source shorthand's at `[:cells, cell, :params | path]`, as validation gives them.
  - Opts that aren't a keyword list: `{[], {:type, :keyword}}`; an unknown opt `{[key], :unknown_key}`; a `host:` or `params:` that isn't a map `{[key], {:type, :map}}`. A first argument that isn't a `%Macaw.Surface.Validated{}` is a wrong call ([00 §4.3](00-overview.md#core-errors)).
- **`Macaw.State.get/2`**, of a state and a name, answers `{:ok, value}`, or `:error` for a name the surface has no state source by. **`values/1`** answers every state source's value, by name.
- **`Macaw.State.apply/2`**, of a state and an event, applies one `%Macaw.Data.Event{}` and answers `{:ok, state, changed}`, or `{:error, faults}` with nothing applied.
  - **`changed`** is the names whose values changed, in name order. An event that changes nothing answers `[]`. An event that changes a visitor's overlay of a source names it first, `{:overlay, source}` ([13 §3.3](13-writes.md#writes-overlay-apply)).
  - **What runs, in order:**
    - the event's standard writes (§1.2), from the cell whose instance id is the event's `instance`;
    - then that cell's actions on the event's `name`, in their declared order (§1.3).
  - **All or nothing:** every write is judged, and if any fails, none is applied.
  - **Its faults,** every one at once:
    - an event whose instance is no cell of the surface: `{:unknown_instance, instance}` at `[:instance]`;
    - a name the cell's component doesn't declare: `{:undeclared, name}` at `[:name]`;
    - a value not of the state's type: `{:type, type}` at `[:state, name]`;
    - a value not among its `values`: `{:not_allowed, value}` there;
    - a value bound into a request param that the source's declared param refuses: the param's faults at `[:cells, cell, :slots, slot, :params | path]`, judged at every change.
  - **No clock is read:** the event's `time` is its own, and the now a `window` of `last` resolves against is the surface's, given to `fetch/2` ([06 §3.5](06-pages.md#pages-surface-fetch)).
  - **Only the paths an action names are read** from the event, so the row is never held in the state.
- **`Macaw.State.apply/3`**, of a state, an event and opts, applies the event's writes to the states of the named scopes only (§2.1), answering as `apply/2` does. `apply/2` is `apply/3` with every scope.
  - **`scopes:`** is a list of the scopes a server holds, `Macaw.State.held_scopes/0` (§2.1), every one by default. A standard state and a per-cell one are `:surface`.
  - **A write to a state of a scope not named** is neither judged nor applied: it is left to the process that holds that scope. The event's cell and name, and every write to a named scope, are judged as `apply/2` judges them, all or nothing.
  - **Its opts' faults,** with nothing applied: opts that aren't a keyword list, `{[], {:type, :keyword}}`; an unknown opt, `{[key], :unknown_key}`; a `scopes:` that isn't a list, `{[:scopes], {:type, :list}}`; an entry that is no held scope, `:local` among them, `{[:scopes, i], {:enum, held}}`, `held` being `held_scopes/0`.
- **`Macaw.State.writes/2`**, of a state and an event, answers `{:ok, [{scope, instance, name}]}`: the states the event's actions would write, without applying them, so a runtime holding some scopes knows which writes are another's (§2.1).
  - **Each state an action sets,** of the event's cell on its `name`, a per-cell state among them (§1.3), by its identity (`identity/2`, §2), in the actions' declared order and each once. An event that sets nothing answers `[]`.
  - **Only the actions are read:** never the event's values, so the answer is the same whatever they hold. The standard writes (§1.2) aren't actions and aren't in it.
  - **Its faults** are `apply/2`'s for an event no cell declares: `{:unknown_instance, instance}` at `[:instance]`, `{:undeclared, name}` at `[:name]`.
  - **It costs the event's cell,** read by its instance id as `apply/2` reads it, never a walk of every cell.
- **`Macaw.State.put/2`**, of a state and values carried from an owner (§2.1), a map of name to value, answers `{:ok, state, changed, dropped}`: `changed` the names whose values changed, in name order, and `dropped` the faults of the values it left out.
  - **Each value is judged as `restore/3` judges a stored one** ([§3.2](#state-persistence-restore)), though it is already a term, never text: one that can't be used is dropped and named in `dropped`, never raised, and every other is put, in name order.
  - **Its faults,** at `[:state, name]`: a name the surface has no source by, `{:unknown_state, name}`; a value not of the type, `{:type, type}`; one outside its values, `{:not_allowed, value}`; one a bound request param refuses, the param's faults at its path. Values that aren't a map are `{[:state], {:type, :map}}`, and nothing is put.
  - **It costs the values it's given, never a pass over every state the surface holds** (#436): each given value is judged by a direct lookup of its source, put by its name, and the changed names are the given ones put at a value other than the one held. A mirror's put on every carried change ([macaw_live 04 §1](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-protocol)) so costs the change, the same on a surface of 5 states and of 500.
- **`Macaw.State.affected/2`**, of a state and the changed names, answers `%{fetch: [{cell, slot}], render: [cell]}`. Both lists are in the surface's reading order. It lists what a change of the named states makes stale, so a host fetches and renders only those:
  - **`fetch`:** the slots whose request params are bound to a changed state; the slots of a cell with a setting bound to a changed state that the slot's request reads, since the order and budget its component asks for read its settings: every setting, unless the component names the parameters a slot's request reads (`Macaw.RequestReads`, macaw's behavior as `Macaw.Container` is, `request_reads(slot)`: those its `order/2` and `budget/3` read), when a setting outside them changes its cell's markup and never its request, and renders the cell with no fetch (#441; the built-in table's are `sort` and `order`); the slots bound to a changed state, delivered again from it rather than fetched; and, when `window` changed, the slots whose source has a window field, of any kind, since a change from one kind to another takes the window off the slots of the kind it held (§1.2);
  - **`render`:** the cells with a setting bound to a changed state, every cell with a slot in `fetch`, when `selection` changed, every cell it is handed to (§1.7), and every control choosing a changed state, whose current choice it is ([05 §6.7](05-components.md#components-controls), #463).
  - A name the state has no source by is ignored, and so `affected(state, [])` is `%{fetch: [], render: []}`.
  - **It costs the readers of the changed names, never a walk of every reader.** Validation builds, once, each state name's readers: the slots and cells above, in reading order. `affected/2` reads the changed names' entries only, so a host's per-event work doesn't grow with the cells a change leaves alone ([macaw_live 07 §6](https://github.com/dcoai/macaw_live/blob/main/spec/07-performance.md#live-perf-event-cost)).
- **Rendering at the state:** `Macaw.Surface.show/2`, `fetch/2` and `render/3` take `state:`, a `%Macaw.State{}` built from the same validated surface ([06 §3.7](06-pages.md#pages-surface-show)). One built from another surface is `{:surface_mismatch, name}` at `[:state]`.

```test:state-new
new/2 builds every source at its initial value, host values given by key; a missing host key, a host value of the wrong type or outside the values, and an initial a bound request param refuses are faults at once by path; opts that aren't a keyword list are a fault; equal inputs give equal states; it starts no process and reads no clock
```

```test:state-apply
apply/2 applies the standard writes and then the cell's set actions in order, several on one event and the later of two on one state winning, answering the changed names; an unknown instance, an undeclared event, a value of the wrong type or outside the values, and a bound request param the source refuses are faults with the state unchanged; equal states and events give equal results, and no clock is read; the row is never held
```

```test:state-affected
affected/2 lists the slots to fetch and the cells to render for the changed names in reading order: params and slots bound to them, window to slots with a window field only, and a fetched slot's cell rendered; an unknown name and no change give empty lists
```

```test:state-request-reads
a setting bound to a changed state that the component names its slot's request as not reading renders the cell and fetches nothing, one it names fetches the slot, and a component naming nothing fetches on every bound setting; the table's order and budget are the same over generated settings that differ only outside the parameters it names
```

```test:state-affected-indexed
affected/2 answers as the walk of every reader over generated surfaces and changes; one changed name costs the same reductions on a surface of 10 cells and of 1,000, the larger at most 1.1 times the smaller
```

```test:state-writes
writes/2 answers the identities of the states an event's actions set, in declared order and each once: a set, a per-cell sort and several actions on one event; an event setting nothing answers []; an unknown instance and an undeclared event are faults by path; over generated states and events, the names apply/3 changes beyond the standard writes are among them, each of a scope apply/3 was given, and the answer is the same whatever the event's values
```

```test:state-writes-indexed
writes/2 of one event costs the same reductions on a surface of 10 cells and of 1,000, the larger at most 1.1 times the smaller
```

```test:state-put
put/2 puts values carried from an owner, answering the changed names in name order, and a mirror putting what the owner changed holds what apply/2 gives; an unknown name, a value of the wrong type or outside its values and one a bound request param refuses are dropped by path and the rest put; values that aren't a map put nothing; over generated values it never raises and keeps only values apply/2 accepts
```

```test:state-put-given
put/2 answers as the walk of every held state did, over generated states and owner values: its state, changed names and dropped faults; one value put costs the same reductions on a surface of 5 states and of 500, within a constant
```

### 1.6 How an event reaches the host {#state-wire}

**A click in a connected LiveView** reaches the host as one LiveView event, the same for every component, so a host writes one `handle_event/3` for a whole surface:

```elixir
def handle_event("mw-event", params, socket) do
  with {:ok, event} <- Macaw.State.event(socket.assigns.validated, params, now()),
       {:ok, state, changed} <- Macaw.State.apply(socket.assigns.state, event) do
    {:noreply, show(socket, state, Macaw.State.affected(state, changed))}
  else
    {:error, _faults} -> {:noreply, socket}
  end
end
```

- **The wire is macaw_component's** client protocol, so a component renders it the same on a Macaw page and off one. It is macaw_component's (macaw_component#39, #44), whose `Client.event/3` writes the terms a component hands it by the rule `event/3` reads them back by.
  - **The element:** an element that emits an event carries `phx-click="mw-event"` and one attribute `phx-value-mw`, rendered by `Macaw.Component.Client.event/3` from the context and the event.
  - **The payload:** the attribute's value is JSON, `{"instance": id, "name": event, "value": v, "identity": {...}}`. JSON is its encoding at the edge, as for `data-mw-announces`.
  - **The modes:** the helper renders these attributes in `:live` and in `:socketless`, the first render of a live page, where they do nothing until the socket connects, as hooks do. In `:neutral` and `:print` it renders none, and the kit checks that no `phx-click` or `phx-value-` attribute appears there.
- **`Macaw.State.event/3`**, of a validated surface, the params and the now, reads the payload into an event: `{:ok, %Macaw.Data.Event{}}` with `initiator: :visitor` and `time: now`, or `{:error, faults}`. Every fault comes at once. The payload is the viewer's, so each of these is a value, never a raise:
  - **The params:** params that aren't a map holding `"mw"`: `{[], {:type, :event_params}}`.
  - **The payload itself:**
    - a payload longer than 8 KiB: `{[:mw], {:limit, :bytes, 8192, size}}`, the payload left unread;
    - text that isn't JSON: `{[:mw], :json}`;
    - a JSON value that isn't an object of those keys: `{:type, :map}` at `[:mw]` or `:unknown_key` at its key;
    - a missing `instance` or `name`: `:required` at `[:instance]` or `[:name]`.
  - **Its keys:**
    - an instance that is no cell of the surface: `{:unknown_instance, id}` at `[:instance]`;
    - a name the cell's component doesn't declare: `{:undeclared, name}` at `[:name]`;
    - an identity that isn't `null` or an object of names to scalars: `{:type, :identity}` at `[:identity]`.
- **`Macaw.State.instance/1`**, of the params, answers the instance the payload names, `{:ok, instance}`, or `:error`. A runtime holding several surfaces routes an `"mw-event"` by it, reading no JSON itself, and `event/3` then reads the payload for the surface it names ([macaw_live 01 §5](https://github.com/dcoai/macaw_live/blob/main/spec/01-processes.md#live-proc-events)).
  - **Anything else is `:error`,** never a raise: params that aren't a map holding `"mw"`, a payload over 8 KiB (left unread), text that isn't JSON, a JSON value that isn't an object, and an `instance` missing or not a string.
  - **Whether the instance is a cell** of a surface is `event/3`'s to judge, so an instance no surface holds is still named.
- **`Macaw.State.read/1`** routes as `instance/1` does and decodes the payload once: of the params `instance/1` answers `{:ok, instance}` for, it answers `{:ok, instance, read}`, and `:error` for the rest. `event/3` takes `read` in place of the params and answers as it answers for them, so a runtime routing among surfaces decodes each event's JSON once, never once to route and again to read.
- **The wire is the edge, both ways** (macaw#292). JSON is the wire's representation, written only by macaw_component's `Client.event/3` and its client module's `emit` ([macaw_component 02 §8.3](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-client-events)) and read only by `event/3`, `instance/1` and `read/1`. An event `event/3` builds holds terms, never JSON spelling, so `apply/2` and everything after it see what they would see from Elixir.
  - **What arrives as it is:** a string, a number, a boolean and `null` (`nil`), and lists and objects of them; an object's keys are names, so no atom is made from them.
  - **What is read by where it goes,** one spelling for each type whose term JSON can't hold, the counterpart of macaw_component's encoding rule:

    | Type | Wire form | Term |
    |---|---|---|
    | `:time` | ISO 8601 text with an offset | a `DateTime` in UTC |
    | `:point` | `[lon, lat]`, two numbers | `{lon, lat}` |
    | `:color` | CSS color text (`Macaw.Layers.Color.parse/1`) | a `%Macaw.Layers.Color{}` |
    | `window` | `null`, or an object of `"last"`, `"from"`, `"to"`, `"as_of"` and `"box"`, a box an object of `"west"`, `"south"`, `"east"` and `"north"` | `nil`, or the map of §1.2 with atom keys, its times read as `:time`, a number `from` or `to`, `last` and a box's bounds as they arrived |

  - **Where a value goes is the surface's to say:**
    - **a standard write** (§1.2): whether the event writes `window` or `selection` is decided as `apply/2` decides it, by one rule both share: an identity writes `selection`, and no identity with an object or `null` value writes `window`, each only from a component declaring it in `writes`. A `window` value is read as the table's `window` row: an object key that is none of the five is `:unknown_key` at `[:value, key]`, and a box's key none of its four at `[:value, "box", key]`, and whether the keys make a window (one shape, `from` not after `to`, `last` positive) is `apply/2`'s to judge;
    - **an identity's field** is read by the field's type in the schemas of the sources the cell's slots read, when they agree; a field none of them has, or that two give different types, is left as it arrived;
    - **the value an action sets,** at `:value`, `[:value, key]` or `[:identity, field]` (an identity field no schema typed), is read by the type of the state it sets. Where actions of one event set states of different such types from one place, it is read by the first in type order, and `apply/2` refuses the other.
  - **A value that isn't its wire form** is a fault at its path, at once with every other: `{:type, type}` at `[:value | keys]` or `[:identity, field]`. No event is built then.
- **Reading an event costs its cell,** never the surface's others: the static pass builds each cell's entry once, by its instance id, into the validated surface (its declared events, the standard states it writes, its actions and its slots' field types), and `event/3` reads the one the payload names. One event costs the same on 10 cells as on 400, and a runtime hands `event/3` the whole validated surface, routing nothing itself.
- **A socketless visit** has no wire: a click with no socket does nothing, and the page shows the initial values (§1). Controls that work with no socket, through a URL, are persistence's (§3.3).

```test:state-event
event/3 reads a payload into a visitor event at the given now; params without mw, a payload over 8 KiB, text that isn't JSON, a payload of another shape or with an unknown key, an unknown instance, an undeclared name and a malformed identity are faults at once by path, never a raise, over generated payloads; a time an action sets is read from ISO 8601 and refused otherwise
```

```test:state-wire-terms
event/3 reads every value into its term at the edge: a window write's keys through a fixed table and its times as UTC, an identity field by its schema type, an action's value by its state's type (a time from ISO 8601, a point from [lon, lat], a color from CSS text), null as nil; an unknown window key and a value not in its wire form are faults at their paths at once; whether the keys make a window is apply/2's; one place read for two such types is read by the first in type order
```

```test:state-instance
instance/1 reads the instance a payload names, the one event/3 reads; params without mw, a payload over 8 KiB, text that isn't JSON, a value that isn't an object and an instance missing or not a string are :error, never a raise, over generated payloads
```

```test:state-read
read/1 answers the instance instance/1 answers and :error where it answers :error, and event/3 of the read answers as event/3 of the params, over generated payloads; routing and reading an event through read/1 decodes its JSON once
```

```test:state-event-indexed
event/3 answers as on a surface of the event's cell alone, over generated surfaces and events, and one event costs the same reductions on 10 cells as on 400 and as its cell alone, through the public event/3 on the whole validated surface
```

```test:state-live
a test LiveView, driven by Phoenix.LiveViewTest through a read-only test endpoint, renders a table whose sort is bound to a state, a click on a header's sort button sent as the browser sends it reaches handle_event as mw-event, event/3 and apply/2 change the state, and the rows render re-ordered; the same surface socketless renders its initial order
```

### 1.7 State sources past the first slice {#state-later}

These are part of state, built beside the first slice's (§1.1–§1.6), each in its own section below:

```elixir
Macaw.Surface.build!("projects",
  state: %{
    "skills" => %{type: :category, values_from: "projects.tags", multi: true, max: 3, scope: :session}
  },
  variables: %{"bins" => %{type: :number, default: 20, doc: "histogram bins"}},
  cells: [...]
)
```

- **Legal values from data** (`values_from`), checked against the source's current values at each change ([07 §2.2](07-documents.md#documents-request-check)), and **several values** (`multi`, `max`) (§1.7.1).
- **The other standard sources:**
  - **variables:** one state source per declared variable, typed like a parameter ([macaw_component 01 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-parameters)). A control writes it, and a component reads it through a bound parameter (§1.7.2).
  - **preferences:** **`theme`**, **`zone`** (a time zone name), **`units`** (a unit system) and **`shortcuts`** (which page shortcuts are on, and their keys; the page-shortcut registry, [10](10-web.md#web-a11y)), at `:viewer` scope when the host knows the viewer and `:session` otherwise. They reach every component in its context, so one person's unit system follows them across every component on every page they visit (macaw_compose#22, R10) (§1.7.3).
  - a scene's **`camera`** and **`breakpoints`**, written by the scene's component, which come with the Scene (§1.7.6, [05 §5.10](05-components.md#components-scene)).
- **`window`'s reset to its initial value,** as an event of its own (§1.7.4).
- **`record:`**, the lowest capture level at which a state may be recorded, which comes with records (§1.7.5, [08](08-records.md#records-stores)).
- **Drawing the selection:** components holding no selection draw unchanged, and components sharing the identity draw `:selected` and `:muted`. A `:contained` component is handed the selection in its own fields (below), and a `:pure` one finds it in its context (§1.7.7).
- **A page param's value** starts a state in any held scope (§1.7.8).

**The selection in a cell's fields** is built (macaw_frame 01 §9, #340): the core hands the standard `selection` to each cell that reads it, in the cell's own fields, so a Frame draws it without reading a `links` declaration ([macaw_frame 05 §7.1](https://github.com/dcoai/macaw_frame/blob/main/spec/05-data-and-state.md#data-selection)).
- **Which cells read it:** each cell whose slots' sources declare identity fields, `:contained` or `:pure` ([macaw_data 01 §1.4](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-identity)). Validation indexes them once with their identity fields, each grouped under its canonical name through the surface's `links` (§7).
- **How it is handed:** to a `:contained` cell through its `bound/3` transition, `bound(value, "selection", selection)`, after its bound settings and before its size. With nothing selected no transition runs, so a cell is built byte for byte as it was. A `:pure` cell finds it in its context (§1.7.7). `affected/2` renders every cell it is handed to again when `selection` changes (§1.5).
- **Its shape** is macaw_frame's, `nil | [%{fields: [field], value: value}]`:
  - **One entry per field of the identity,** in name order, each with the cell's identity fields that are that field through the links, the field itself among them, and the value. A single field's selection is one entry, and a composite identity is one entry per field.
  - **`nil`** when nothing is selected, and for a cell with no field for some field of the identity, since none of its rows can hold it.
  - **A scalar selection** names no field. It is one entry over the cell's fields of its one identity, and `nil` for a cell whose fields make several.
- **`Macaw.State.selection/2`,** of a state and a cell's name, answers the selection that cell is handed, `{:ok, selection}`, or `:error` for a cell it isn't handed to. A live runtime hands it to each cell `affected/2` renders.

```test:state-selection-fields
a contained cell over a source with an identity is handed the selection in its fields, one entry per identity field in name order, through bound/3; a linked field holds it as the canonical one does; a composite selection the cell has no field for, a scalar one over several identities and no selection hand nil, and nothing selected runs no transition; a pure cell over an identity is handed it too, and one without identity fields none; affected/2 renders the handed cells, pure and contained, when selection changes
```

#### 1.7.1 Legal values from data and several values {#state-values-from}

**A state source may take its legal values from data,** `values_from: "source.field"`: the current values of a field of one of the host's sources, as a page param's are ([06 §5](06-pages.md#pages-params)).
- **Built** with the source (§1.1): one that isn't a source's name and a field's joined by `.` is `{:type, :values_from}` at `[..., :values_from]`, and one beside `values` `:values_and_values_from` there, since the two would say different things.
- **Judged at load** by the static pass ([07 §2.1](07-documents.md#documents-static-pass)): its source is one of the host's and describes the field, of the state's type.
- **Checked at each change** by the request-time check ([07 §2.2](07-documents.md#documents-request-check)): `Macaw.Surface.legal/2` reads the field's current values through the source, and `apply/3`'s `legal:` refuses a write outside them at `[:state, name]`, the state keeping its value, and any write to the state it isn't given values for.
- `Macaw.State.Source.judge/2` judges a value by its type and `values` only, so a restored or put value is judged as any other (§3.2).

**A state source may hold several values,** `multi: true`: its value is a list of distinct values of its type, in the order given, or `nil` for none. `max`, a positive integer, is the most it holds, `nil` for no bound.
- **Built** with the source: a `multi` that isn't a boolean is `{:type, :boolean}` at `[..., :multi]`; a `max` that isn't a positive integer `{:type, :pos_integer}` at `[..., :max]`, and one without `multi: true` `{:requires, :multi}` there; an `initial`, a list, is judged as a value is (below), its fault at `[..., :initial]`.
- **Judged value by value** (`Macaw.State.Source.judge/2`): `[]` is `nil`; a term that isn't a list, or a list holding a value not of the type, is `{:type, {:list, type}}`; a value outside `values` `{:not_allowed, value}`; a value given twice `{:duplicate, value}`; more than `max` values `{:limit, :max, max, count}`. A `values_from` check checks each value.
- **Through the wire** ([§1.6](#state-wire)), a value an action sets is read element by element by the state's type, a list that isn't one `{:type, {:list, type}}` at its path.
- **Through persistence** (§3.2) it is written as a map of each value's position to its text, `"0"` first, and read back only when every position from `"0"` is there once, each value's text read by the type; anything else is dropped as `{:type, {:list, type}}`.
- **Read by a slot bound to it** (§1.4), it is delivered one row per value, in its order.
- **It binds no parameter:** a parameter holds one value, so a setting or a request param bound to a `multi` state is `{:multi_state, name}` at the binding's path, at validation.
- **The forms** write `values_from`, `multi` and `max` only when they aren't their defaults.

```test:state-multi
a multi state builds with max, its faults at their keys; apply/2 holds distinct values of the type in order, [] as nil, and refuses more than max, a duplicate, a value outside values and a value that isn't a list at [:state, name]; each value of a multi values_from state is checked; it round-trips through the map and JSON forms, persistence by position and the wire by type; a slot bound to it is delivered one row per value; a setting or request param bound to it is {:multi_state, name}
```

#### 1.7.2 Variables {#state-variables}

**A surface declares its variables** with the key `variables`: a map of a name to a **parameter**, `%{type, default, values, values_from, doc}`, each key as a page param's ([06 §5](06-pages.md#pages-params)): one of the six data-model types, required; `default`, its value before any event; `values`, its closed legal values; `values_from`, its legal values from data (§1.7.1); `doc`, a string.
- **Each variable is a state source of its name,** at `:surface` scope, its type, `values` and `values_from` the parameter's, and its initial value its `default`, `nil` with none. It is in the validated surface's `state` and every `%Macaw.State{}` of it, so a control writes it through a cell action (§1.3), a component reads it through a bound parameter (§1.4), and it persists, snapshots and is identified as any declared source.
- **Its faults,** every one at once, at `[:variables, name | path]`: a name that isn't one, `{:type, :name}`; a parameter's own faults as a page param's, a component's keys (`bindable`, `legal_for`) `:unknown_key`; a name a state source declares, `{:duplicate_state, name}`; a standard name, the preferences' among them, `{:standard, name}`. Variables that aren't a map are `{[:variables], {:type, :map}}`.
- **The forms** write `variables` only when it isn't empty, each parameter's type a `$atom` tag of the document's own words; as a fragment type it is a `:union` by name, as `state` is.

```test:variables-held
a surface's variables build as parameters and validate as state sources of their names, typed as the parameter with its default the initial value; a control's action writes one, judged by its values, and a setting binds it; they round-trip through the map and JSON forms, written only when not empty; a bad parameter, a component's key, a name a state declares and a standard name are faults at [:variables, name]
```

#### 1.7.3 Preferences {#state-preferences}

**Every surface holds four preferences,** standard state sources the viewer chooses (`Macaw.State.Preferences`, `Macaw.State.preferences/0`):

| Name | Value | Default |
|---|---|---|
| `theme` | the name of the theme the page renders in: a name | `nil`, the host's |
| `zone` | a time zone name, `"Europe/Paris"` | `"Etc/UTC"` |
| `units` | a unit system, one of `Macaw.Format.Quantity.systems/0` ([macaw_format 02 §3](https://github.com/dcoai/macaw_format/blob/main/spec/02-presentation.md#quantities-systems)), given as the atom or its spelling | `:as_posted` |
| `shortcuts` | the page shortcuts the viewer remapped or turned off: a map of an action's name to its key, or `false` for off ([10](10-web.md#web-a11y)) | `%{}` |

- **Their scope** is `:viewer` when the host gives `Macaw.State.new/2` the viewer's instance (§2.1), and `:session` otherwise, so an anonymous visitor's preferences last the visit. `identity/2` and `values/2` answer them there, and `follow/3` keeps them with that scope.
- **They exist undeclared** and start at their defaults. Declaring one is `{:standard, name}` at `[:state, name]`, as `selection` and `window` are; a slot bound to one is `{:standard, name}` at its source. A setting may bind `theme` or `zone` as `:text` and `units` as a `:category` of the unit systems; `shortcuts` binds nothing.
- **Written as any state:** a theme chooser is a control whose cell action sets `theme` ([11](11-themes.md#themes-runtime)), and an owner's value is put with `put/2`. Each is judged by its kind: a theme that isn't a name `{:type, :name}`, a zone that isn't a zone's name `{:type, :zone}`, units no system `{:enum, systems}`, shortcuts that aren't a map of names to a key or `false` `{:type, :shortcuts}`, each at `[:state, name]`; `nil` is the default.
- **Persisted, never snapshotted:** `persist/3` writes a changed preference as text (shortcuts as a map of each action to its key, `""` for off) and `restore/3` reads it back, under the carrier the host gives for their scope (§3.2); a snapshot holds none, since it restores for whoever restores it (§4).
- **They reach every component in its context:** each cell's context carries `preferences: %{zone, units, shortcuts}` from the state it renders at, beside macaw_component's `locale`, English until macaw holds a locale preference, and `affected/2` renders every cell again when one changes. **`Macaw.State.preferences/1`** answers them, `%{theme, zone, units, shortcuts}`.
- **Rendering applies `theme` by itself** (#450): set, a render resolves the theme of its name in the host's registry ([12 §1.1](12-registry.md#registry-host)), and every cell's context carries it, whatever `theme:` the env gives; the surface's `div` carries its class, `mw-theme-<name>`, so its custom properties scope every cell; and `Macaw.Surface.theme/2` answers it with its stylesheet, which the page links ([06 §3.6](06-pages.md#pages-surface-render), [11](11-themes.md#themes-runtime)). The host reads nothing back. A change renders every cell again in the new theme, live, and with no socket a theme restored from the URL renders as one put. Unset, a render is byte for byte what it was. A name the registry doesn't hold is a fault, and the render falls back as if it were unset.

```test:preferences-held
the four preferences exist undeclared at their defaults, at :viewer scope with a viewer and :session without; each round-trips through put/2, persist/3 and restore/3 and is never in a snapshot; a cell action sets the theme; a bad value of each is refused by its kind; declaring one is {:standard, name}; every cell's context carries zone, units and shortcuts, and a change renders every cell
```

```test:theme-preference-applied
a theme set to a name the registry holds, built in or the host's, reaches every cell's context and the surface's class, whatever theme: the env gives, and theme/2 answers it with its stylesheet at its address; a live change renders every cell again in the new theme, and a theme restored from the URL renders with no socket
```

#### 1.7.4 `window`'s reset {#state-window-reset}

**A reset is its own event:** a `"reset"` event with no identity, from a component declaring `writes` of `window`, takes `window` back to its initial value, whatever value it carries (macaw_frame's double-click, [macaw_frame 05 §6.1](https://github.com/dcoai/macaw_frame/blob/main/spec/05-data-and-state.md#data-brush)). It is the one-state case of the `reset` action ([§1.3](#state-reset)), `reset: ["window"]`, written by the component rather than the page: the window goes back to its value in `initial` by the same mechanism. It runs as the standard writes do (§1.2), before the cell's actions; a window already at its initial value changes nothing. A page control resets the window by a cell action of its own, `%{on: event, reset: ["window"]}` (§1.3), or a `set` of `window` to `nil`.

```test:window-reset-event
a reset event from a component writing window takes the window back to its initial value whatever it carries, through apply/2 and the wire, and changes nothing when the window is already there
```

#### 1.7.5 Recording a state {#state-record}

<!-- surfex: deferred #166: recording, with records -->

**`record:`** is the lowest capture level at which a state may be recorded, and omitted means never ([08](08-records.md#records-stores)). It comes with records (#166).

#### 1.7.6 A scene's camera {#state-camera}

<!-- surfex: deferred #394: the Scene, its camera and breakpoints -->

A scene's **`camera`** and **`breakpoints`** are standard state sources its component writes (`Macaw.Component.State.standard/0`). They come with the Scene ([05 §5.10](05-components.md#components-scene), #394).

#### 1.7.7 The selection in a pure component's context {#state-selection-pure}

**A `:pure` component draws the selection from its context** (#419, macaw_component#83): the context's `selection` field ([macaw_component 02 §2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-context)), `nil` by default, where the core puts what it hands a contained cell (§1.7).
- **Which cells carry it:** each `:pure` cell whose slots' sources declare identity fields, from the one index validation builds for contained cells (§1.7), so `Macaw.State.selection/2` answers it for a pure cell as for a contained one.
- **Its shape** is the one a contained cell is handed: `nil` with nothing selected, else one entry per field of the identity, in name order, each with the cell's identity fields that are that field through the surface's `links` (§7) and the value.
- **Every other cell's context is built without the field,** so it is the value it was, and a pure cell with nothing selected renders byte for byte as before. A budget is asked in a context with none: a selection is drawn, never fetched.
- **A change re-renders those cells:** `affected/2` names every cell the selection is handed to, pure and contained, and no other (§1.5); nothing is fetched again.
- **The built-ins draw it** through `Context.selected?/2`, so none re-implements the match: the table (each `<tr>`), the status grid (each tile), the feed (each item) and the record (its one row) ([05 §6.1](05-components.md#components-table), [§6.2](05-components.md#components-status-grid), [§6.6](05-components.md#components-feed), [§6.5](05-components.md#components-record)) draw the row holding the selection with the class `mw-selected` and `aria-current="true"`, so it is never told by its look alone, and every other row `mw-muted`; their stylesheets outline the one and fade the others. A row is matched on its selection's fields alone, each value as an event's identity carries it (an atom as its spelling, #292), read once per render from the delivery's packed table (#381), and with nothing selected no column more is read and no attribute written. The stat, the meter and the reading draw one value, not rows, and draw no selection.

```test:pure-selection-context
a pure table sharing a chart's identity is handed the selection in its context in its own fields, through the links, and marks the selected row and mutes the rest; a pure cell with no identity field keeps nil and renders unchanged; a selection change re-renders exactly the cells that read it; with nothing selected every context is the one built without the field, the renders carry no mark, and each row-reading built-in handed nil renders as with no selection
```

#### 1.7.8 A page param's value in every held scope {#state-param-scopes}

**`initial: {:param, name}` starts a state at a page param's value in any held scope** ([06 §5](06-pages.md#pages-param-initial)): `Macaw.State.new/2` reads it from `params:` for a source of each of the six held scopes, `:surface`, `:page`, `:region`, `:session`, `:viewer` and `:shared`, and the state holds it under its scope's identity. A param it isn't given is `{:missing_param, name}`. A `:local` source is never held (§2.1), so its param is never asked.

```test:param-initial-scopes
a state with initial {:param, name} resolves to the page's param in each of the six held scopes, identified at its scope, and a missing param is {:missing_param, name}; a :local one is never asked and never held
```

## 2. Scopes {#state-scopes}

**State is identified by its scope, the scope's instance and its name: `{scope, instance, name}`.** It is never identified by the component or the cell that wrote it.
- **At `:surface` scope, the instance is the surface's name.** On one surface, the table's `selection` and the chart's `selection` are one value, `{:surface, "status", "selection"}`. That sharing is the point of a state source.
- **A component instance's own state** is a cell's, keyed by the cell's name: the per-cell state of §1.3, `{:surface, "status", "table_services.sort"}`, its name `<cell>.<param>`. It is still identified by scope, never by whichever component a region currently shows.
- **When an instance is replaced** (a layer fills a persistent region differently), its state follows its scope: `:region` state is gone, and `:session` state returns when the instance does (macaw_compose#8, question 1).

`%Macaw.State{}` is one surface instance's state (§1.5), whatever the scopes of its sources (§2.1). `:surface` is the default (macaw_compose#3). The default stays open until the example app's experiment ([14](14-open.md)) settles it.

```test:state-scope-identity
two cells on one surface writing selection share one value identified by the surface's name and the state's name, never by cell; a state source's scope defaults to :surface and a scope outside the seven is refused
```

### 2.1 The other scopes {#state-scopes-later}

| Scope | Lives for | Its instance | Example |
|---|---|---|---|
| `:local` | the page in the browser; never on the server | the browser's page, never named on the server: `nil` | a hover position; a brush band while it is drawn |
| `:surface` (the default, §2) | one surface instance | the surface's name | a dashboard's window and selection; the picker's choices |
| `:page` | the page | the page's path | a page-wide filter; sidebar open |
| `:region` | a persistent region's content, across live navigation | the region's name | a table of contents' scroll position |
| `:session` | the visit, on screen or not | the visit | the site menu's open branches; an anonymous visitor's preferences; a visitor's changes to a source's rows ([13 §3](13-writes.md#writes-overlay)) |
| `:viewer` | across visits (the host must know the viewer) | the viewer | a preferred unit system |
| `:shared` | every viewer of that surface | the surface's name | a wall display's selection |

**Every scope is declared the same way,** as a state source's `scope` (§1.1), and one `%Macaw.State{}` holds a surface's sources of every scope but `:local`. Which process holds which scope's values at run time is macaw_live's ([macaw_live 04 §5](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-scopes)): the core gives the pure functions, and macaw_live holds the processes.

- **`Macaw.State.scopes/0`** answers the seven, `[:local, :surface, :page, :region, :session, :viewer, :shared]`. **`Macaw.State.held_scopes/0`** answers the six a server holds, every one but `:local`: the scopes `apply/3`'s `scopes:` may name (§1.5).
- **The instance keys** are the host's, given to `Macaw.State.new/2` as **`instances:`**, a map of `:page`, `:region`, `:session` and `:viewer` to a non-empty string each, `%{}` by default: the page's path (`"/p/exio"`), the name of the region the surface fills, the visit (macaw_live's per-transport key) and the viewer (the host's id for them). The surface's name is the instance of `:surface` and `:shared`, and the state knows it.
  - **An instance not given is `nil`.** The state still holds the scope's values at their initial ones, and its identities name no instance. A runtime gives the instance of every scope it holds, so no two owners' values meet under `nil`.
  - **Its faults,** beside `new/2`'s others: an `instances:` that isn't a map, `{[:instances], {:type, :map}}`; a key none of the four, `{[:instances, key], :unknown_key}`; a value that isn't a non-empty string, `{[:instances, key], {:type, :string}}`, and a `:region` that isn't a name, `{[:instances, :region], {:type, :name}}`.
- **`Macaw.State.identity/2`,** of a state and a name, answers `{:ok, {scope, instance, name}}`, the state's identity (§2), or `:error` for a name the surface has no source by. A standard source and a per-cell one are `{:surface, surface, name}`; a `:local` one `{:local, nil, name}`.
  - **Two scopes with one name are two values.** `{:page, "/p", "filter"}` and `{:surface, "status", "filter"}` are different states, and so are `{:session, v1, "menu"}` and `{:session, v2, "menu"}`: a runtime keys every owner's values by identity, never by name alone.
  - **A visitor's changes to a source's rows are held at `:session`** ([13 §3.3](13-writes.md#writes-overlay-apply), #453): the state's overlay of each source a cell's `add` or `remove` action changes, identified `{:session, visit, {:overlay, source}}`, a tuple name no state's name can be. `identity/2` answers it for `{:overlay, source}`, `writes/2` lists it, `apply/3` leaves it to the visit's holder when `:session` isn't among its `scopes:`, and `affected/2` answers its readers, every slot reading the source.
  - **Two surfaces with one name in one instance are one value.** Two surfaces of one page that both declare `filter` at `:page` hold the same identity, so a write to it on one is a write to it on both: the page applies it to the one the event's cell is on, and puts the change into the other with `put/2`.
- **`Macaw.State.values/2`,** of a state and a scope, answers that scope's values by name, `%{}` for `:local` and for a scope the surface declares nothing at. An owner publishes from it when a mirror joins, and a mirror takes it whole. A term that is no scope is a wrong call ([00 §4.3](00-overview.md#core-errors)).
- **Across the scopes, every function judges a value the same way,** by its source's type and values and by any request param it is bound into, whatever the source's scope:
  - **`apply/3`** applies an event's writes to the named held scopes only, and leaves a write to another to the process that holds it (§1.5). A process applies with `scopes:` the scopes it holds and forwards a write of another's to its owner: `:shared` to its owner, `:session` to the visit, and `:page` from a region to the page.
  - **`put/2`** puts the values an owner publishes, of any held scope (§1.5).
  - **`restore/3` and `persist/3`** read and write every held scope's persisted values, under the surface's name as §3.2 says. Which carrier a host gives for which scope is the host's: the visit's for `:session`, one that knows the viewer for `:viewer`. A snapshot holds the same held values (§4).
  - **`affected/2`** answers for changed names of any scope from the one index by name (§1.5), so a value put from an owner costs its readers only, as an event's does.
- **A process holding its scopes and putting the others' publications holds what `apply/2` gives:** for any split of the held scopes between processes, applying each process's own scopes and putting what the others changed gives every process `apply/2`'s state.

**The `:local` scope holds fast interaction state** that would cost a round trip per pointer move.
- **It lives in the browser only:** it is **never recorded, persisted or exported**, and it never reaches the server. (Entering or leaving an item is a different thing: a `hover_item` observation, an event emitted only when the host enables it, [10](10-web.md#web-observation).)
- **How components share it:** only through the **client bus** ([10](10-web.md#web-bus)), keyed by scope name. Each component declares the keys it reads and writes, and the domain type each carries (`local: [hover: :x_domain]`, [macaw_component 01 §1.5](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-state)).
- **Values are domain values** (a time, an identity), never pixels, so a map and a chart share a hover.
- **It is not a back door,** because it is declared ([00](00-overview.md#overview-goals)). When a local value must count (a finished brush), the component emits an event that writes a real state source.
- visualize's sync groups are local scope keys (macaw_compose#22, decision 6). A Frame's are `<group>`, `<group>.brush`, `<group>.item` and `<group>.view`, named by its cell's `sync` setting ([macaw_frame 01](https://github.com/dcoai/macaw_frame/blob/main/spec/01-components.md#components-surface)).
- **What the core does with a `:local` source:** declares it, and never holds it.
  - It builds, validates and round-trips through the map and JSON forms like any state source (§1.1), so a page declares the keys its components share in the browser.
  - It is not in a `%Macaw.State{}`: `values/1` and `values/2` hold no `:local` name, `get/2` answers `:error`, and `identity/2` answers `{:ok, {:local, nil, name}}`, so a caller can tell a local name from an unknown one. `new/2` reads no host value for it: a `{:host, key}` initial of a `:local` source is the browser's to have, never asked of the host.
  - **Nothing on the server reads or writes it,** each refusal at its path, at once with every other fault: a setting, a request param or a slot bound to it, and an action's `set` of it, are `{:local_state, name}` at validation (§1.3, §1.4); `put/2`, `restore/3` and `restore_snapshot/2` drop it as `{:local_state, name}` at `[:state, name]`; `persist/3` and `snapshot/1` never write it; and `:local` is no scope `apply/3` names.

```test:state-scopes-local
a :local source declares and round-trips through the map and JSON forms but is never held: not among values, get/2 :error, identity/2 {:local, nil, name}, no host value asked; a setting, a request param or a slot bound to it and a set of it are {:local_state, name} at their paths; put/2, restore/3 and restore_snapshot/2 drop it and persist/3 and snapshot/1 never write it; :local is no scope apply/3 names; over generated states and events no :local name is ever held
```

**`:shared` state has one owner per surface,** across every viewer's process.
- **The owner** is a process `macaw_live` registers and supervises. It applies events in arrival order and pushes each change through the notification behavior ([00](00-overview.md#overview-goals) goal 3). No viewer applies a `:shared` write itself; the owner's order is everyone's ([macaw_live 04](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-shared)).
- **Viewers' pages read it** like any source.
- **The machinery is shared:** it is the same cross-process machinery as cross-page pooling and persistent regions ([macaw_live 04](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-protocol)).
- **What the core gives it:** a state source declares `scope: :shared` (§1.1), and the owner and each viewer hold a `%Macaw.State{}` of the one validated surface.
  - **A viewer** applies an event with `Macaw.State.apply/3` and `scopes:` every scope but `:shared` (§1.5), and sends the event to the owner.
  - **The owner** applies each event in arrival order with `scopes: [:shared]`, so a write to its `:shared` states is judged there and only there, and publishes the values that changed.
  - **Each viewer's mirror** puts the published values into its state with `Macaw.State.put/2` (§1.5), and takes the owner's `:shared` values whole when it joins. A viewer that applied its own scopes and put what the owner changed holds what `apply/2` gives.

```test:state-apply-scopes
a state source declares scope :shared and round-trips through the map and JSON forms; apply/3 with scopes: [:shared] applies only an event's writes to :shared states and scopes: [:surface] only the others, the two in turn giving apply/2's state; a write to a scope not named is neither judged nor applied; bad opts are faults with nothing applied; over generated events and opts it answers a value, changing only states of the named scopes
```

```test:state-scopes-declare
a state source declares each of the seven scopes and round-trips through the map and JSON forms; a scope outside them is {:enum, scopes} at [:state, name, :scope]; scopes/0 lists the seven and held_scopes/0 every one but :local
```

```test:state-scopes-identity
each state is identified as {scope, instance, name}, its instance the surface's name, or the page's path, the region's name, the visit or the viewer given to new/2 in instances:, nil when not given; two scopes with one name are two identities and two values; two surfaces declaring one name at :page in one page hold one identity; an instances: that isn't a map, an unknown key and a value that isn't a non-empty string or a region that isn't a name are faults by key
```

```test:state-scopes-held
each held scope's source applies through apply/3 with scopes:, puts through put/2, persists and restores through persist/3 and restore/3 and reaches affected/2, and values/2 answers one scope's values; over generated events and splits of the held scopes between processes, each applying its own scopes and putting what the others changed holds apply/2's state
```

## 3. Persistence and recording {#state-persistence}

Each has one owner:

| Layer | Owner | Default |
|---|---|---|
| live value | the Macaw runtime | — |
| **persistence:** survives a reload, a new page, a later visit | a host behavior: URL, session, token, database | **none** |
| **recording:** what it was over time, for replay | a host behavior, capped by capture level | **none** (closed by default) |

Persistence is for **interaction** state only. It is never how domain data is saved; that is `macaw_edit`'s job ([13](13-writes.md)). metresis persists in the URL; Collpa must not use the URL for visitor-specific state, and uses the session and token instead. (metresis.md C5; dcotek_web.md C1.)

### 3.1 The persistence behavior {#state-persistence-behavior}

**`Macaw.State.Persistence` is a host behavior** (#264): which one a page uses is the host developer's choice, a privacy and deployment decision, made in the host's code and never in a document. It moves text, so it holds no state of its own and knows no state's type:
- **`load(carrier, key)`** answers the values stored for the surface `key` (its name), any term, which `restore/3` reads as untrusted;
- **`store(carrier, key, values)`** answers the carrier with the surface's values written, replacing what it held; `values` maps each state's name to its text, or to a map of names to text.

**Three ship:**
- **`Macaw.State.Persistence.None`,** the default: nothing is stored and nothing loads, so a reload starts every state at its initial value and nothing reaches a URL. A wrong default loses convenience, never privacy.
- **`Macaw.State.Persistence.Url`:** the carrier is a params map as Phoenix decodes a query string and encodes one (`handle_params/3`'s params; a verified route's query, or `Plug.Conn.Query.encode/1`), each surface's values nested under its name: `?status[table_services.sort]=host&status[table_services.order]=desc`. A link then carries the view, so a reload or a shared link restores it. A store with nothing to write removes the surface's key, leaving the rest of the params as they were. macaw takes no dependency for it.
- **`Macaw.State.Persistence.Session`:** the carrier is a session map, as a host reads it (`get_session/1`, or a LiveView `mount/3`'s session), each surface's values under its name, as text, the same codec. It is for state that must not go in a URL: visitor-specific state stays with the visitor and is never in a link someone could share, which is how Collpa persists. `store/3` answers the session map, and the host writes the surface's key back (`put_session/3`, in a controller or a plug), since a LiveView's session is read-only. A store with nothing to write removes the surface's key, leaving the session's other keys as they were.

**Per state source,** the document's author decides what may persist: a declared source's **`persist`** key, `true` by default, set `false` for a typed search or anything personal, keeps it out of every persistence. The standard sources and the per-cell ones persist. The JSON form writes `persist` only when `false`, so a surface that never says it is the document it was.

```test:state-persist-session
every type round-trips through a session map as text under the surface's name, the session's other keys kept and only changed values written; a store with nothing to write removes the key; what loads that isn't a map restores nothing
```

### 3.2 Writing and restoring {#state-persistence-restore}

- **`Macaw.State.persist(state, persistence, carrier)`** answers `persistence.store/3` of the carrier, under the surface's name, of every persisted source **whose value isn't its initial one**, so an untouched page writes nothing. Each value is written as text by its type, the edge's counterpart of the wire's forms (§1.6):

  | Type | Text |
  |---|---|
  | `:text`, `:category` | as it is (a category atom by its spelling) |
  | `:number` | its decimal spelling (`3`, `0.25`) |
  | `:time` | ISO 8601 in UTC, its precision kept |
  | `:point` | `lon,lat` |
  | `:color` | CSS hex (`Macaw.Layers.Color.to_css/1`) |
  | `selection` | a scalar as text, or a map of each field to its text |
  | `window` | a map of `last`, `from`, `to`, `as_of` and `box` to their text: `from` and `to` a time's or a number's, and a box `west,south,east,north` |
  | `nil` | the empty string |

  A theme color (`{:color, name}` and the like) has no text form, as it has no wire form, so it isn't written, and a reload starts it at its initial value. The empty string reads back as `nil` for every type, so for `:text` and `:category` an empty string and no value are one value across persistence.
- **`Macaw.State.restore(state, persistence, carrier)`** answers `{:ok, state, dropped}`: the state with each value the persistence holds for the surface, and the faults of those it left out. **A carrier is untrusted input** (#280, rule 2): a URL is anyone's to edit, so every value is refused or taken at the boundary, one by one, and nothing raises:
  - each is read by its source's type, a `selection`'s fields by the types the cells writing it agree on in their slots' schemas, as the wire reads an identity (§1.6), and a scalar `selection` as text;
  - then judged as `apply/2` judges an event's value (§1.5), its window shape included, and judged by any request param it is bound into.
  - **Each one that can't be used is dropped,** and named in `dropped` at `[:state, name]`: a name the surface has no source by, `{:unknown_state, name}`; a source declared `persist: false`, `:not_persisted`; text not of the type, `{:type, type}` (`:identity` for `selection`, `:window` for `window`); a value outside its values, `{:not_allowed, value}`; one a bound request param refuses, the param's faults at its path. A dropped state keeps its value, and every other value is restored.
  - What loads that isn't a map is `{[:state], {:type, :map}}`, and nothing is restored.
- **`Macaw.State.restore(state, persistence, carrier, opts)`** restores as `restore/3` does, each value also checked against the current legal values as a change is ([07 §2.2](07-documents.md#documents-request-check), #452): a URL is anyone's to edit, so a value no control would offer (a filter value the data doesn't hold, a theme the registry lacks) is dropped as a value outside its values is, and the state keeps its value. Its opts: `legal:`, as `apply/3` takes it, `%{}` by default. A `values_from` state's value outside its entry is `{:not_allowed, value}` at `[:state, name]`, and with no entry `{:unchecked, :values_from}` there, so a value that wasn't checked is never restored; a state of any other kind given an entry (the `theme` preference, given the registry's themes) is checked against it too; `nil` is always legal. Opts that aren't a keyword list are `{:error, [{[], {:type, :keyword}}]}`, an unknown opt `{[key], :unknown_key}`, and a `legal:` `apply/3` refuses its faults, with nothing restored. A host restoring the GET of a page's view controls ([05 §6.7](05-components.md#components-controls)) restores with it.
- **A host restores at mount and writes after each change:**

  ```elixir
  def handle_params(params, _uri, socket) do
    {:ok, state, _dropped} = Macaw.State.restore(socket.assigns.state, Macaw.State.Persistence.Url, params)
    {:noreply, show(socket, state)}
  end

  # after Macaw.State.apply/2:
  {:noreply, push_patch(socket, to: ~p"/status?#{Macaw.State.persist(state, Macaw.State.Persistence.Url, %{})}")}
  ```

```test:state-persist-url
every type round-trips through the URL's params as text, a time's precision kept, and only values that differ from their initial ones are written, a theme color not at all; a source declared persist: false is never written and is dropped when given; None writes and loads nothing; persist round-trips through the forms, written only when false; a sort survives a reload in a LiveView, and a shared link restores the view
```

```test:state-persist-restore
restore/3 drops each value it can't use by path, an unknown name, text not of its type, a value outside its values, a window that isn't one and a value a bound request param refuses, and restores the rest; what loads that isn't a map restores nothing; over generated params it never raises and keeps only values apply/2 accepts
```

### 3.3 Links with no socket {#state-persistence-links}

**A control works with no socket when its event's result is a URL** (#264, #301). A visit with no socket, a bot's or a reader's without JavaScript, or the first render before LiveView connects, has no one to send an event to; with the state in the URL, the view a click would give has an address, and a link to it does what the click does.

- **`links:`,** a key of `render/3`'s and `show/2`'s `env` ([06 §3.6](06-pages.md#pages-surface-render)), is the host's: `nil`, the default, or a keyword list of
  - `params:`, the params the visit arrived with (`%{}` unless given), as `Macaw.State.Persistence.Url` takes its carrier, and
  - `to:`, required, the host's function from params to an `href`, such as `&~p"/status?#{&1}"`, since only the host knows its routes;
  - `hidden:`, the fields every POST form of the page carries, names to text, such as Plug's `_csrf_token` ([13 §3.5](13-writes.md#writes-overlay-post)), `%{}` unless given.
- **Rendering `:socketless` with `links:`,** each cell's context carries a link builder ([macaw_component 02 §8.4](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-client-links)): for an event, the state rendered at with the event applied as `apply/2` applies a click, `persist/3` into `params` through `Url`, and `to` of the result. The visit's other params are kept, and only what differs from its initial value is written, as for any URL. An event the state would refuse has no link (`nil`), so its control stays the one `Client.event/3` makes, as a click on it would change nothing; nor has one that would change a visitor's overlay, a write held on the server, which goes as a POST ([13 §3.5](13-writes.md#writes-overlay-post)). In `:live`, `:neutral` and `:print`, and with no `links:`, nothing changes.
- **A control of choices renders a GET form** ([05 §6.7](05-components.md#components-controls)): a link names one value, a select many, so the sort, the filter and the theme switch render, socketless with `links:`, a `<form method="get">` to the page's path, its selects named by their states' URL parameters (`<surface>[<state>]`) and the visit's other params as hidden inputs. Submitting it is the URL a link to the view chosen would be, read back by `restore/4` with the legal values.
- **A component renders the link** where it would render its control, from `Client.link/3`: the table's sort headers become `<a href>` to the sorted view ([05 §6.1](05-components.md#components-table)). A link carries no event wire, so once the socket connects the page renders `:live` and the headers are buttons again.
- `show/2` answers a `links:` it can't use, every fault by key: `{[:links], {:type, :keyword}}`, `{[:links, key], :unknown_key}`, `{[:links, :params], {:type, :map}}`, `{[:links, :to], :required}`, `{[:links, :to], :not_a_function}`, `{[:links, :hidden], {:type, :map}}` and `{[:links, :hidden, name], {:type, :text}}`; `render/3` takes it as a wrong call.

```test:state-persist-links
with links and no socket, the table's sort headers are links carrying no event wire, the visit's other params kept, and following one renders the sorted view, the sorted column's link flipping its order; connected, the headers are buttons, and with no links, or in live, neutral or print, there are no links; an event the state would refuse has no link and keeps its button; a links: that can't be used is every fault by key from show/2 and a wrong call to render/2
```

### 3.4 Recording {#state-recording}

<!-- surfex: deferred #166: recording, with records -->

**Recording** is what a state was over time, for replay: a host behavior capped by the capture level, closed by default. It is records' ([08](08-records.md#records-stores), #166).

## 4. State snapshots {#state-snapshots}

A **state snapshot** is a surface's interaction state as a value, to save and restore, alone or inside a bundle ([macaw_layers 03](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md#stores-portable)): restored on another machine or by another person, the view comes back (#264). It holds the surface state's held scopes, every one but `:local` (§2.1).

- **`Macaw.State.snapshot(state)`** answers `%Macaw.State.Snapshot{surface, states}`: **what persistence holds** of the state, less each source declared `snapshot: false`. That is each persisted source whose value isn't its initial one, in name order, a value with no text form (a theme color) left out, as `persist/3` leaves it out (§3.2). A value never changed restores at its source's initial value then.
- **Its shape is a record's state events'** ([08](08-records.md)): each entry is `%{state: name, value: text}`, the state and its value, with no instance, time, initiator or identity. Each value is its text as persistence writes it (§3.2), so a snapshot is plain data, strings and maps of strings, that a host saves as it likes.
- **It carries no identity:** neither the viewer's who took it nor anyone's, so it restores for whoever restores it. A source whose initial value is the host's (`{:host, key}`, such as the viewer) is in a snapshot only when it was changed, and then as a plain value; the restorer's own host values are theirs.
- **A snapshot holds what persistence holds, not what recording allows:** a source that persists is in it, and one declared `persist: false` never is. A source can opt out with **`snapshot: false`** (a typed search, a draft, anything personal), and it is then left out of snapshots even when it persists. The JSON form writes `snapshot` only when `false`. Recording rules are separate ([08](08-records.md#records-stores)).
- **`Macaw.State.restore_snapshot(state, snapshot)`** answers `{:ok, state, dropped}`. A snapshot is untrusted, and may have been saved under another version of the surface, so each value is read and judged **against its source's current declaration** as `restore/3` judges a stored value (§3.2), one by one, and nothing raises:
  - each one that can't be used is dropped and named in `dropped` at `[:state, name]`, with `restore/3`'s reasons: `{:unknown_state, name}` for a source that is gone, `{:type, type}`, `{:not_allowed, value}`, a bound request param's faults at its path; and `:not_snapshotted` for a source that no longer persists or is now declared `snapshot: false`;
  - an entry that isn't a state and its value is `{:type, :entry}` at `[:snapshot, :states, i]`;
  - a dropped state keeps the restorer's value, and every other value is restored;
  - a snapshot of another surface is `{[:snapshot, :surface], {:surface_mismatch, name}}`, one whose states aren't a list `{[:snapshot, :states], {:type, :list}}`, and what isn't a snapshot `{[:snapshot], {:type, :snapshot}}`: nothing is restored.

```test:state-snapshot
a snapshot holds each changed value of a source that persists as its text, in name order, none declared persist: false or snapshot: false, no theme color and no identity; it restores for a different viewer, whose own host values stay theirs, every value back as the term it was; snapshot round-trips through the forms, written only when false, and a snapshot that isn't a boolean is a fault
```

```test:state-snapshot-restore
restore_snapshot/2 drops by path each value the current declaration refuses, a source gone, one no longer snapshotted, text not of its type, a value outside its values, one a bound request param refuses, and an entry that isn't one, and restores the rest; a snapshot of another surface, states that aren't a list and what isn't a snapshot restore nothing; over generated snapshots it never raises and keeps only values apply/2 accepts
```

## 5. Exports {#state-exports}

Surfaces, containers and cells publish **exports**: named state others may bind to. Exports are declared by the **placement document** (the surface, the container's settings, the cell), naming paths to state; a component never declares them, since what a placement makes public is the page author's choice.

```yaml
surface: service_health
exports:
  selected_service: selection
  window: window
```

**Others bind only to exports, never to internals.** Encapsulation keeps a surface reusable: it can be rearranged inside without breaking anything that depends on it. An aggregate over several exports is a derived source at the scope where it is defined ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)), the page's (§6). (macaw_compose#2.)

### 5.1 Declaring exports {#state-exports-declare}

- **A surface's `exports`** is a map of an export's name to a path to its state: the name of a state source the surface holds, a declared one, a standard one (`selection`, `window`) or a cell's own (`<cell>.<param>`, §1.3). `%{}` by default, and written only when not empty, so a surface without exports is the document it was. Like `state`, it round-trips through the map and JSON forms (a name map), and as a fragment it is a `:union` by name ([06 §3.1](06-pages.md#pages-surface-document)).
- **A cell's `exports`** is a map of an export's name to one of its own parameters: the cell's state for it, `<cell>.<param>`, is exported under that name. It is the surface's export as if the surface had declared `name: "<cell>.<param>"`, so a reader can't tell which declared it, and the cell's placement, never its component, makes its state public. Written only when not empty.
- **Containers' exports** are their placement's ([05 §5.5](05-components.md#components-container-exports)): a container cell's own state, its `open` among it, is exported as any cell's, and each pane is a surface the page holds under its own name, whose exports are its own.
- **`Macaw.Surface.new/1` refuses,** every fault at once: `exports` that aren't a map, `{:type, :map}` at `[:exports]`; a name that is no name or a path that is no state's name, `{:type, :name}` at `[:exports, name]`; a cell's `exports` not a map, `{:type, :map}` at `[:cells, cell, :exports]`, a name or a parameter that is no name `{:type, :name}` at `[:cells, cell, :exports, name]`; and one name exported by the surface and a cell, or by two cells, `{:duplicate, name}` at the later cell's `[:cells, cell, :exports, name]`, cells in name order.
- **`Macaw.Surface.validate/3`** judges each path against the surface's state, beside its other faults: a state the surface doesn't hold, `{:unknown_state, name}` at `[:exports, export]` (at `[:cells, cell, :exports, export]` for a cell's); a `:local` one, `{:local_state, name}` there, since it never reaches the server (§2.1). **`%Macaw.Surface.Validated{}` gains `exports`,** every export of the surface and its cells, `%{export => state}`.

```test:exports-declare
a surface's and a cell's exports build, validate and round-trip through the map and JSON forms, written only when not empty, a cell's export naming its own state; exports that aren't a map, a name or a path that is no name, a name exported twice, an unknown state and a :local one are faults at their paths, all at once; Validated holds every export by name
```

### 5.2 Binding to an export: mirrors {#state-exports-mirror}

**A surface reads another's export through a mirror:** a state source it declares with **`from: {:export, surface, name}`**, written `{"$export": [surface, name]}`. Its own cells then bind to it as to any state source (§1.4), a setting, a request param or a slot, so the surface validates alone, its types its own, and the page checks that the mirror and the export agree. The mirror is the reader's end of the binding: [macaw_live 04 §6](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-exports)'s reader binds to its mirror as to any source.

```yaml
surface: notes
state:
  service: {type: category, from: {$export: [service_health, selected_service]}}
cells:
  - component: macaw.table
    source: notes
    params: {service: {$state: service}}
```

- **A mirror changes only with its export.** Its value is the export's, put by the page (§6.3) with `Macaw.State.put/2`, so:
  - it starts `nil`, and declares no `initial`: one given is `:mirrored` at `[:initial]`;
  - it lives at `:surface` scope, the reading surface's, so another `scope` is `:mirrored` at `[:scope]`;
  - it is never persisted or snapshotted, its value its export's: `persist` and `snapshot` are `false`, and either given `true` is `:mirrored` at its key;
  - no action sets it: a `set` of a mirror is `{:mirrored, name}` at `[:cells, cell, :actions, i, :set]` from `Macaw.Surface.validate/3`, so `Macaw.State.apply/2` never writes it.
- **`Macaw.State.Source.new/1` refuses** a `from` that isn't `{:export, surface, name}` of two names, `{:type, :export}` at `[:from]`, beside the faults above.
- **`Macaw.Page.validate/3` resolves each mirror** against the page's surfaces, its containers' panes among them ([05 §5.1](05-components.md#components-panes)), every fault at `[:regions, region, i, :state, name, :from]`, a pane's at its own path, `[…, :cells, cell, :panes, j, :state, name, :from]`:
  - a surface the page doesn't hold, `{:unknown_surface, surface}`;
  - **binding to an internal is a fault:** a name the surface holds as state but doesn't export, `{:not_exported, surface, name}`; one it holds no state by, `{:unknown_export, surface, name}`;
  - an export whose state's type isn't the mirror's, `{:export_type, surface, name, export_type, type}`. `selection` is a scalar or a map of fields, so a mirror of any type may read it, and a value its type refuses is dropped where it lands (§6.3); `window` has no state source's type, so no mirror reads it;
  - a mirror with `values` and an export with none, or with values not all among the mirror's, `{:export_values, surface, name}`.
  - A surface's mirror of its own export is a binding like any other.

```test:exports-mirror
a mirror declares from: {:export, surface, name}, round-trips as $export, starts nil and is bound by its own surface's cells as any state; an initial, a scope, a persist or snapshot true and a from that isn't an export are faults; a set of a mirror is {:mirrored, name}; page validation refuses an unknown surface, an internal state as {:not_exported, surface, name}, an unknown export, an export of another type and one with values outside the mirror's, each at the mirror's from
```

## 6. The page DAG {#state-dag}

Every source on a page is a node: feeds, derived sources, state sources and exports. Bindings are edges: slot bindings, parameter bindings and request bindings ([01](01-vocabulary.md#vocab-data)).

- **The graph is acyclic.** A cycle is refused at validation and named in full ("`notes.summary` → `health.filter` → `notes.summary`").
- **Recomputation runs in ranked pulses** (visualize's engine, extended to the page):
  - a change marks its readers;
  - a pulse comes after a debounce;
  - each node runs at most once per pulse, in rank order;
  - an unchanged result stops propagating, so there are no glitches.

  (visualize.md C2.)
- **State changes only at events (visitor or system), never during recomputation.** A component cannot write state *because* state changed. This keeps the graph a DAG however surfaces are combined, and makes event loops impossible. A mirror's change is its export's carried (§5.2), never a write of its own.
- **Computing is separate from rendering.** A hidden surface (a closed tab, an unopened drawer) still computes whatever others depend on; only its rendering waits.
- **Provenance:** any value traces back through the graph ("why this number?").
- **Validation time, not build time.** The graph is built by pure library functions whenever a page document is loaded. In v1 that is at build or boot, and a runtime builder could call the same functions ([06](06-pages.md#pages-runtime)).
- **Across processes:** a persistent region runs in its own LiveView process, so edges into or out of it cross processes. `macaw_live` carries marked changes between them ([macaw_live 04](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-regions)).

### 6.1 The page's derived sources {#state-dag-derived}

**A page's derived sources are given to `Macaw.Page.validate/3` as `derived:`,** a map of a name to a `%Macaw.Data.Derived{}` ([macaw_data 02](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md)), `%{}` by default. They are the page's own, at the binding site: an aggregate over several surfaces' exports is one of them.

- **One engine defines them all:** validation builds one `Macaw.Data.Derived.Engine` over them, every derived source at path `[name]`, the engine whose ranked pulse the page runs (§6.3). A second engine is never written for the page.
- **An input names** a feed, by its name in `sources:`; another derived source, by its name; or an export, as `"<surface>.<export>"` (`{:source, "health.window"}`), read as a delivery of one row, `%{export => value}`, as a slot bound to a state reads it (§1.4).
- **A slot binds one by name,** as any source: validation gives each surface the host's `sources:` with every derived source's output (`Macaw.Data.Derived.Engine.source/3`) beside them.
- **Its faults,** every one at once with the page's others: `derived:` not a map, `{[:derived], {:type, :map}}`; an entry that isn't a `%Macaw.Data.Derived{}`, `{[:derived, name], {:type, :derived}}`; a name that is no name, `{:type, :name}` there; a name a source in `sources:` already has, `{:duplicate, name}` there; and every fault the engine gives, at `[:derived, name | at]`, a cycle among them its `{:cycle, members}`. **An input naming a surface's state it doesn't export** is `{:not_exported, surface, name}` at `[:derived, name, :from, i]`, as a mirror's is (§5.2); another unknown input `{:unknown_input, input}`.

```test:dag-derived
a page's derived source over two surfaces' exports and a feed is defined by one engine and bound by a slot by name; derived: that isn't a map, an entry that isn't a derived source, a name already a source's, an input naming an internal state as {:not_exported, surface, name} and an unknown input are faults at their paths from validate/3
```

### 6.2 The graph {#state-dag-graph}

**`Macaw.Page.validate/3` builds `%Macaw.Page.Graph{}`,** held in `%Macaw.Page.Validated{}`'s `graph`, by pure functions over the validated surfaces: no process, no clock, no I/O.

- **Its nodes:**
  - `{:feed, name}`, each host source a slot or a derived source reads;
  - `{:derived, name}`, each of the page's derived sources (§6.1);
  - `{:state, surface, name}`, each state source a surface holds, declared, per-cell, standard and mirrors alike, never a `:local` one (§2.1);
  - `{:export, surface, name}`, each export (§5.1).
- **Where bindings end:** a cell, `{:cell, surface, cell}`, which reads and is read by nothing.
- **Its edges,** each `%{from, to, via, crosses}`, one per binding:
  - `:export`, a state to the export that names it; `:mirror`, an export to the mirror that reads it (§5);
  - `{:input, i}`, a derived source's `i`th input;
  - `{:slot, slot}`, a slot bound to a feed, a derived source or a state;
  - `{:request, slot, param}`, a slot's request param bound to a state;
  - `{:param, param}`, a setting bound to a state;
  - `{:window, slot}`, `window` read by a slot whose source has a window field, and `:selection`, `selection` handed to a cell (§1.2, §1.7).
- **Ranks:** a node nothing reads into is rank 0, and any other one more than its greatest input. `order` holds every node by rank and then by node.
- **The graph is acyclic.** A cycle can close only through mirrors, since nothing else writes a state: a mirror reads an export of a state that is itself a mirror of an export of the first. Each cycle is refused once, **named in full,** `{:cycle, nodes}`, its nodes in order from its least and back to it (`[{:export, "health", "filter"}, {:state, "notes", "service"}, {:export, "notes", "summary"}, {:state, "health", "filter"}, {:export, "health", "filter"}]`), at `[:regions, region, i, :state, name, :from]` of the first mirror in it, a pane's mirror at its own path. A cycle among derived sources is the engine's, at `[:derived, …]` (§6.1).
- **`Macaw.Page.Graph.new/3`,** of each surface the page holds as `{region, at, validated}`, its region and its path from the page (`[:regions, region, i]`, a pane's under its container's, [05 §5.1](05-components.md#components-panes)), so a pane's state and exports are nodes whether it is shown or not, the names of the persistent regions and the engine, is the function validation calls, the persistent regions read from the stack ([06 §4](06-pages.md#pages-persistent)). It answers `{:ok, graph}` or `{:error, faults}`.
- **`Macaw.Page.Graph.readers/2`,** of a graph and a node, answers the edges out of it, `[]` for one nothing reads.
- **Its shared identities,** `shared`: each `:page` identity two or more of its surfaces declare, `{:page, name}`, to those surfaces in name order (§2.1). **The graph holds the sharing as an index, not as one node:** each surface's `{:state, surface, name}` stays its own node, since each surface judges the value by its own declaration and its readers' edges leave its own node, and the index says which nodes hold one value. **`Macaw.Page.Graph.sharing/2`,** of a graph and a state node, answers the other surfaces' nodes holding its value, in surface name order, `[]` for a node no other shares.

```test:dag-graph-shared
a page of surfaces declaring one name at :page, and one at :surface, builds a graph whose shared index names the :page ones; sharing/2 answers the others' nodes for each of them and none for the :surface one
```

```test:dag-graph
a page of two surfaces, an export, a mirror and a derived source builds a graph whose nodes are its feeds, derived sources, states and exports and whose edges are its slot, request, parameter, export, mirror and input bindings, ranked; a cycle of mirrors across surfaces is refused at the first mirror's from, named in full from its least node; readers/2 answers a node's edges out
```

### 6.3 Ranked pulses {#state-dag-pulses}

**`Macaw.Page.Pulse` runs the graph:** a page's surfaces' states and its derived sources' engine as one pure value, no process, no clock, `now` the owner's monotonic milliseconds, as the engine's is. It is visualize's engine extended to the page: the derived sources run through the page's one `Macaw.Data.Derived.Engine` and its own ranked pulse (§6.1), and the pulse adds the states, exports and mirrors around it.

- **`Macaw.Page.Pulse.new(validated, states, opts)`,** of a validated page and each surface's `%Macaw.State{}` by its name (`Macaw.State.new/2`), every surface `Macaw.Page.surfaces/1` answers, a container's panes among them, answers `{:ok, pulse}`, a pulse that **has run once at `now`**, as a page runs at mount: each mirror holds its export's value, and each derived source has run over what it reads. `opts`: `debounce:`, the milliseconds from a pulse's first mark to it, `250`; `now:`, `0`. Its faults, every one at once: `states` not a map, `{[:states], {:type, :map}}`; a surface of the page with none, `{[:states, surface], :required}`; one that isn't that surface's state, `{[:states, surface], {:type, :state}}`; a surface the page doesn't hold, `{:unknown_surface, surface}` there; opts not a keyword list, `{[], {:type, :keyword}}`, an unknown one `:unknown_key`, a `debounce:` that isn't a non-negative integer `{:type, :non_neg_integer}`, and a `now:` that isn't an integer `{:type, :integer}`.
- **A change marks its readers:**
  - **`apply(pulse, surface, event, now)`** applies an event to the surface's state with `Macaw.State.apply/2`, answering `{:ok, pulse, changed}` with each changed state marked, or the event's faults with nothing changed. **A changed `:page` state reaches every surface sharing it** (§2.1): its value is put into each other surface the graph's index names (`Graph.sharing/2`) with `Macaw.State.put/2`, judged by that surface's declaration, each change marked and each value refused in the next run's `dropped`, at `[:states, surface, :state, name]`. The others are read from the index, so the write costs the surfaces that share it, the same on a page of 5 surfaces and of 50;
  - **`put(pulse, surface, values, now)`** puts what an owner publishes with `Macaw.State.put/2` ([macaw_live 04 §1](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-protocol)), `{:ok, pulse, changed, dropped}`, each changed state marked as an event's is;
  - **`deliver(pulse, deliveries, schemas, now)`** shows the engine its feeds' latest deliveries, by name, as `Macaw.Data.Derived.Engine.push/4` does, a new delivery marking the derived sources reading it.
  - A surface the page doesn't hold is `{[:surface], {:unknown_surface, surface}}`.
- **A pulse comes after a debounce:** the first mark makes it due `debounce` later, **`due/1`** answering the millisecond, or `nil` with nothing marked.
- **`run(pulse, now)`** runs a due pulse, answering `{pulse, changed}`; one not yet due changes nothing. **Each marked node runs at most once, in rank order:**
  - a state marks the exports that name it;
  - an export reads its state, and only **when its value changed** marks its mirrors and gives the derived sources that read it a new delivery, so **an unchanged result stops propagating**;
  - a mirror takes its export's value with `Macaw.State.put/2`, judged by its own declaration (§5.2): a value it refuses is dropped and named, and only a changed value marks its readers;
  - then the engine runs its marked derived sources in its own rank order, each once, an unchanged answer marking nothing (macaw_data spec/02 §8.2). Nothing a derived source answers is read by a state or an export, so states and exports first, then the engine, is one rank order of the whole page.
  - `changed` is `%{states: %{surface => names}, derived: names, dropped: faults}`: each surface's changed names since the last pulse, in name order, what `Macaw.State.affected/2` takes to say what to fetch and render again; the derived sources whose answers changed, whose readers fetch again; and each mirror value refused, at `[:states, surface, :state, name]`.
- **A derived source reads an export** as a delivery of one row, `%{export => value}`, no rows while it is `nil`, of the type of the state it names. The standard states have no such type, so an input naming an export of `selection` or `window` is `{:standard_export, surface, export}` at `[:derived, name, :from, i]` from validation.
- **Computing is separate from rendering.** A pulse takes no visibility: a hidden surface's mirrors and the derived sources it feeds compute as any others, a closed pane's among them ([05 §5.2](05-components.md#components-panes-render)), and only its rendering, the host's, waits.
- **What it costs is what changed.** A pulse runs the marked nodes and their changed readers only, so an event whose result reaches one mirror costs the same on a page of two surfaces and one of two hundred. The engine's run, when a derived input changed, is the engine's (macaw_data spec/02 §8.2). **Its bookkeeping is what it runs** (#415): each export's schema, and which exports a derived source reads, are built once in `new/3`; the engine is shown only the deliveries that changed since the last pulse, and its pulse's answer (`Engine.pulse/2`) says which derived sources ran and which answers changed, so no pulse reads every source's runs or outputs; and each changed source's `Macaw.Data.Derived.Output` is kept, so `sources/2` serves them with no engine read.
- **Reading it:** **`states/1`** each surface's state by name; **`sources(pulse, sources)`** the host's sources with each derived source's current answer beside them, what a surface fetches and renders with; **`last/1`** the nodes the last pulse ran, in the order it ran them; **`runs/1`** how many times each node has run; and **`provenance(pulse, node)`** the graph's provenance (§6.5), each edge with `value`, the value at its `from` now.

```test:dag-page-shared
a write applied on one surface's :page state reaches exactly the other surfaces declaring that name at :page, through the graph's index, and not a surface declaring it at :surface; sharing/2 names them; the write costs the same reductions on a page of 5 surfaces and one of 50
```

```test:dag-pulse
a pulse runs each marked node once in rank order: an event on one surface reaches its export, the mirror on another surface and the derived source reading the export, each once, and changed names each surface's changed states; a value that doesn't change the export stops there, its mirror and derived source not run; the pulse is due a debounce after the first mark; bad states and opts are faults by path
```

```test:dag-pulse-hidden
a surface no host renders still computes: its mirror takes the export's value and the derived source reading it answers, whatever is drawn
```

```test:dag-pulse-cost
a pulse whose event reaches one mirror costs the same reductions on a page of two surfaces and of two hundred, within a bound, per changed node
```

```test:dag-pulse-bookkeeping
a pulse of one changed export costs the same reductions on a page of 5 exports and derived sources and one of 50, and sources/2 over 50 derived sources costs a merge; over generated pages and changes, every pulse's ran, changed, runs and answers are those read from the engine's runs and outputs around a push of every delivery
```

```test:dag-pulse-provenance
provenance/2 of a pulse traces a cell's value back with each edge's value now: the mirror's, the export's and the state's it names
```

### 6.4 Across processes {#state-dag-processes}

**The graph says which edges cross processes,** for `macaw_live` ([macaw_live 04 §2](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-where)). Each node and cell has a **holder**, the process that changes or reads it:

| End | Holder |
|---|---|
| a surface's `:surface` and `:region` state, its exports and its cells | its region's process when the region is persistent, `{:region, name}`; else the page's, `:page` |
| `:page` and `:viewer` state | `:page` |
| `:session` state | the visit, `:visit` |
| `:shared` state | its owner, `{:shared, surface}` |
| a derived source | `:page` |
| a feed | none: each reader fetches its own |

- **An edge's `crosses`** is `nil` when one holder holds both its ends, else `{from, to}`, the two holders. A feed's edges never cross.
- **`Macaw.Page.Graph.crossing/1`** answers every edge that crosses, in the graph's order: exactly the bindings a live runtime carries between processes, and no other. A region's surface reading a page surface's export through a mirror is one crossing edge, `:mirror`; a mirror and its export on one holder are none.

```test:dag-crossing
with a persistent region, a mirror in it of a page surface's export, the page's mirror of the region's export and a region cell reading page state each cross, marked with their two holders, and every in-process binding is not; without a persistent region only scope-held state crosses
```

### 6.5 Provenance {#state-dag-provenance}

**`Macaw.Page.Graph.provenance/2`,** of a graph and a node or a cell, answers `{:ok, edges}`: every edge on a path into it, each once, sources first (by the rank of the node each leaves). So "why this number?" is the edges from a cell back to the feeds and the events' states its value comes from. What the graph doesn't hold is `:error`.

```test:dag-provenance
a cell reading a mirror traces back through the mirror and the export to the state it names, and a derived source's reader through its inputs to the feed and the exports; each edge once, sources first; an unknown node is :error
```

## 7. Links: identity equivalence {#state-links}

Sources written by different authors name the same identity differently (`name` in one feed, `svc` in another, `service` in a third). A surface declares their equivalence **once, where the components meet**, instead of a derived source per mismatch:

```yaml
surface: service_health
links:
  name: service
  svc: service
```

- **Each link is one step:** a field maps to a canonical name, never through a chain.
- **The `selection` state source applies links on write and on read.** A pick on `svc = "api"` writes `service = "api"`, and every component whose identity field links to `service` reads it.
- **Schemas still declare identity** ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-data)); links only say which differently named identity fields are the same.
- **The key:** a surface gains `links`, a map of a field to its canonical name, both names, `%{}` by default. Like `state`, it is written only when not empty, round-trips through the map and JSON forms, and as a fragment is a `:union` by name ([06 §3.1](06-pages.md#pages-surface-document)). `Macaw.Surface.new/1` refuses, every fault at once: links that aren't a map, `{:type, :map}` at `[:links]`; a key or a canonical name that is no name, `{:type, :name}` at `[:links, key]`; and a chain, a canonical name that is itself a linked field, `{:chain, canonical}` at `[:links, field]`.
- Links are validated: each linked field (the left side) must be a declared identity field of a source on the surface; the canonical name (the right side) is any name; and every field linked to one name must have the same type. `Macaw.Surface.validate/3` reports, beside its other faults: a linked field that is no source's identity field, `{:not_identity, field}` at `[:links, field]`; and fields of one canonical name of different types, the canonical name's own where it is an identity field among them, `{:link_type, canonical}` at each linked field of it.
- **On write,** a `selection` is held in canonical names: each field of an identity through its link, by `apply/2`, `put/2` and `restore/3` alike. Two fields of one canonical name with different values are no identity, `{:type, :identity}` at `[:state, "selection"]`, the state unchanged. A scalar is as it is.
- **On read,** each cell is handed the selection in its own fields (§1.7).

```test:state-links-selection
links build, validate and round-trip through the map and JSON forms; links that aren't a map, a name that isn't one, a chain, a linked field that is no identity field and linked fields of different types are faults at their paths, all at once; a pick on a linked field writes the canonical name, two linked fields disagreeing are refused with the state unchanged, and a cell whose identity field links to it is handed it
```

Standalone, an adopter's own holder plays the surface's role. visualize's `Visualize.Interaction` is not carried into Macaw: a `macaw_frame` Frame writes `Macaw.State` like any component ([macaw_frame 05](https://github.com/dcoai/macaw_frame/blob/main/spec/05-data-and-state.md)). (macaw_compose#22, R8; #334.)
