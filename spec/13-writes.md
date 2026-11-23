# 13 — Writes {#writes}

Editing data is a **component's** job, not Macaw's (owner, 2026-10-26; macaw_compose#9). The seams Macaw provides (§1) and the library on top (§2) are deferred to #9. What is built is one case of the owner's fourth, **edit for the session, then discard**, shaped down to a demo page's needs (#446 need 4 and need 5's data half, #453): a visitor's own rows added and removed, never written to the source (§3).

## 1. What Macaw provides: four seams {#writes-seams}

<!-- surfex: deferred #9: writes -->

1. **Reads come through sources,** so a data-editing component works over any backend ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md)).
2. **Change notification:** after a write, the writer announces that a source changed, and every reader re-fetches, on this page and on others ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-change)).
3. **The viewer reaches components,** so writes are authorized on the server against the actual viewer.
4. **Writes are declared events,** so the host can record or audit them like any other event.

## 2. What `macaw_edit` provides (not Macaw's core) {#writes-library}

<!-- surfex: deferred #9: writes -->

A component library on top, **`macaw_edit`** (`Macaw.Edit`), provides:
- drafts, with auto or manual commit;
- change sets, writable sources with declared operations, and sinks (append-only destinations);
- an Ecto adapter, with operations as changesets and a batch as one `Ecto.Multi`;
- conflict detection and display;
- the **effect discipline** after ryutronic's effect adapters:
  - describe, then perform;
  - classes: pure, local, external;
  - declared dispositions: reversible, retriable, terminal;
  - `prepare` votes, witnesses and `applied?` probes;
  - sagas with compensation across backends.

**ryutronic is a component dependency, not a Macaw one.** The library keeps the door open: its operations are effect-shaped, an operation may complete later (`{:accepted, handle}`), and a long-running process is a source.

The owner's four cases are the library's design examples (macaw_compose#9):
1. edit one record;
2. commit a group, all or nothing;
3. transform and then persist or log;
4. edit for the session, then discard.

## 3. A visitor's changes to a source's rows {#writes-overlay}

**A visitor adds a row and removes one, for that visitor only** (#453, macaw#446 need 4): an add form whose fields follow the source's schema, judged by the host's row rules with each refusal at its field, and a remove control in each row of the table, named by the row ("Remove Hyacinth"). The changes are an **overlay**: held in the visitor's state, never written to the source, so another visitor sees the source's rows as they are, and by default a reload starts from them again. The host says where an overlay is held and whether the viewer may change the rows; the document declares the controls and what they change.

```elixir
Macaw.Surface.build!("demo",
  state: %{"range" => %{type: :category, values_from: "birds.range"}},
  cells: [
    {"macaw.add_form", name: "add", kind: :control, actions: [%{on: "add", add: "birds"}]},
    {"app.button", name: "start_over", actions: [%{on: "press", reset: :all}]},
    {"macaw.table", name: "birds", source: "birds", params: %{"range" => {:state, "range"}},
     settings: %{"identity" => "name", "remove" => "Remove"},
     actions: [%{on: "remove", remove: "birds"}]}
  ]
)

# the host, as it binds the source:
Macaw.State.new(validated,
  instances: %{session: visit},
  overlays: %{"birds" => [rules: &Birds.rules/1, write: true, filters: %{"range" => "range"}]}
)
```

What this is not: it is no writable source, no draft committed to an owner, and no change set (§2, #9). Nothing reaches the source, so there is no conflict, authorization at an owner, or change notification to other readers; those stay #9's.

### 3.1 The host's policy {#writes-overlay-policy}

**Who knows:** the host. It knows the viewer, the source and its rules for a valid row, so the policy is the host's, never the document's: `Macaw.State.new/2` takes `overlays:`, a map of each changed source's name to its policy, a keyword list or a `%Macaw.Overlay.Policy{}` (`Macaw.Overlay.Policy.new/1`), given where the host builds the visit's state, as it binds the source.

- **`rules:`** (required), the host's row rules: a function of one row, a map of each field to its value, answering `:ok` or `{:error, faults}`, each `{[field | path], reason}`, a reason that is text shown at its field as it is. It is called only with a row of the schema's types, after macaw's own checks pass (§3.2).
- **`write:`** (required), whether this viewer may change the rows, a boolean the host judges once per visit. `false` offers no form and no remove control, and a change sent by hand is `:forbidden` at `[:overlay, source]`.
- **`held:`**, where the changes live: **`:visit`**, the default, in the visit's state alone, gone on reload, carried with no socket by the page's own POST forms (§3.5); or **`:session`**, also kept by the host's session persistence (`Macaw.State.Persistence.Session`, [03 §3.2](03-state.md#state-persistence-restore)), surviving reloads within the session. **A URL never carries an overlay**: `persist/3` with `Macaw.State.Persistence.Url` writes none, since a link can be handed to anyone.
- **`filters:`**, how the source's request params select rows, so the rows the visitor added answer a request as the source's own do (§3.4): each param the source declares, mapped to the field it selects by equality, or to `nil` for a param that selects no rows; `%{}` by default.
- **`max:`**, the most changes an overlay holds, its added and removed rows together, a positive integer, `100` by default, which bounds what a visit holds and carries.

**Set wrong, it fails loudly,** before any row is shown, each fault at once by path:
- `Policy.new/1`: a key none of the five, `:unknown_key`; `rules` missing `:required` or not a function of one argument `:not_a_function`; `write` missing `:required` or not a boolean `{:type, :boolean}`; `held` none of the two, `{:enum, [:visit, :session]}`; `filters` not a map `{:type, :map}`, an entry not a name to a name or `nil`, `{:type, :name}` at `[:filters, param]`; `max` not a positive integer `{:type, :pos_integer}`; opts that aren't a keyword list `{[], {:type, :keyword}}`;
- `Macaw.State.new/2`, at `[:overlays | path]`: a source the surface's actions change given no policy, `:required` at `[:overlays, source]`, so a document with an add form and no policy never renders one silently; a policy for a source no action changes, `{:unknown_source, name}`; a policy's own faults at `[:overlays, source | path]`; a param the source declares that `filters:` leaves out, `:required` at `[:overlays, source, :filters, param]`, a filter of a param it doesn't declare `{:unknown_param, param}` there, and one naming a field its schema lacks `{:unknown_field, field}` there; an `overlays:` that isn't a map, `{[:overlays], {:type, :map}}`. `Macaw.Surface.show/2` with no `state:` builds the state with no policy, so a surface with changes answers the same `:required` fault there.

```test:overlay-policy
a policy builds from its keys with held :visit and max 100 by default, and every bad key is a fault at once by key; new/2 refuses a changed source with no policy, a policy for a source nothing changes, a bad policy at its path, and filters that leave a declared param out or name an unknown param or field; show/2 with no state answers the missing policy; a viewer the policy may not write sees no form and no remove control and a change sent by hand is forbidden
```

### 3.2 The overlay and its rows {#writes-overlay-value}

**`%Macaw.Overlay{}` is one source's changes for one visitor,** a pure value: the rows added, in the order added, each held packed as a one-row table under the schema's fields in name order; and the source's rows removed, each by its identity. It needs a schema that declares an identity: `Macaw.Overlay.new/2` of one that doesn't is `{:no_identity, source}`, and so is a document whose `add` or `remove` action names such a source, at validation (§3.3).

- **`Macaw.Overlay.add/3`** judges a row, then holds it: `{:ok, overlay}` or `{:error, faults}` with nothing added, each at `[:row, field | path]`, all at once:
  - a row that isn't a map, `{[:row], {:type, :map}}`; a field the schema lacks, `:unknown_key`;
  - an identity field with no value, `:required`; a value not of its field's type, `{:type, type}`; a category value outside the field's declared values, `{:not_allowed, value}`, each judged as a state of that type and values is ([03 §1.1](03-state.md#state-declare));
  - a row whose identity the overlay has added already, `{:duplicate, identity}` at its first identity field; a row whose identity the source holds is the host's rules' to refuse, since only the host reads the source;
  - an overlay holding `max` changes, `{[:row], {:limit, :changes, max}}`;
  - then the host's rules, their faults read at `[:row | path]`; rules that answer neither `:ok` nor `{:error, faults}` are `{[:row], {:rules, :answer}}`.
  - A row whose identity a removed source row has is added: it is the visitor's new row, and the source's stays removed.
- **`Macaw.Overlay.remove/3`** of an identity, a map of each identity field to its value or, for one identity field, the value itself: an added row of that identity is dropped from the overlay, and any other is a source row, retracted from every read. Its faults: an identity field with no value `:required` at `[:identity, field]`, a value not of its type `{:type, type}` there, a full overlay `{[:identity], {:limit, :changes, max}}`; removing a row already removed changes nothing.
- **`clear/1`** takes every change back; **`empty?/1`** and **`size/1`** answer what it holds.
- **As text, at the edge** ([03 §3.2](03-state.md#state-persistence-restore)): `dump/1` writes each added row's fields and each removed identity as persistence writes a value; `read_row/2` reads a form's or a carrier's text into a row by the schema, the empty string `nil`, leading and trailing white space trimmed, text not of its type `{:type, type}` at `[:row, field]`; `load/3` reads `dump/1`'s text back into an empty overlay, judging every row again as `add/3` does, rules and all, and dropping one it can't use by path, `[:added, i | path]` or `[:removed, i | path]`; text of no such shape is `{[], {:type, :overlay}}`, and nothing is held.

```test:overlay-add
a row of the schema's types is added and held packed; a row that isn't a map, an unknown field, an identity with no value, a value not of its type and a category value outside its values are faults at their fields at once, with nothing added; a duplicate of an added identity, a full overlay and the host's rule faults are refused at their paths, a rule's text kept as it is, and rules answering anything else are a fault; the rules see only typed rows
```

```test:overlay-remove
removing an added row drops it, removing a source row holds its identity, given as a value or a map, and removing it again changes nothing; an identity with no value or of the wrong type and a full overlay are faults; an overlay round-trips through dump/1 and load/3, and over generated carried text load/3 never raises and keeps only rows add/3 accepts
```

### 3.3 Declaring and applying changes {#writes-overlay-apply}

- **Two actions,** beside `set`, `reset` and `navigate` ([03 §1.3](03-state.md#state-actions)): **`%{on: event, add: source}`**, the event's value a row added to the visitor's overlay of `source`, and **`%{on: event, remove: source}`**, the event's value the identity of a row removed. Built with the cell, every fault at once at `[:cells, cell, :actions, i | path]`: `on` and the source a name, else `{:type, :name}` or `:required`; `set`, `value`, `navigate`, `params`, `reset`, or both `add` and `remove`, beside one, `:one_effect`; any other key `:unknown_key`. The forms write them as they are held, and they round-trip through `to_map/1` and `from_map/1` and the JSON form.
- **Validated with the surface,** at `[..., i, :add]` or `[..., i, :remove]`: a source no slot of the surface reads, `{:unknown_source, name}`; one the host binds malformed, `{:bad_source, name}`; one that can't describe itself, `{:describe, reason}`; one whose schema declares no identity, `{:no_identity, name}`. The validated surface's **`changes`** holds each changed source by name, `%{description:, cells:}`: the description its slots read it by and the cells whose actions change it, in reading order.
- **Held at `:session` scope** ([03 §2.1](03-state.md#state-scopes-later)): `%Macaw.State{}` holds each changed source's overlay in `overlays` and its policy in `policies`, built empty by `new/2`. An overlay's identity is `{:session, visit, {:overlay, source}}` (`Macaw.State.identity/2`), a tuple name that no state's name can be, so two sources' overlays and any state are never one value.
- **Applied by `apply/2` and `apply/3`** with the cell's other actions, in declared order, all or nothing: an `add` through `Overlay.add/3` and a `remove` through `Overlay.remove/3`, each checked against the policy's `write:` first. **`changed` names the overlay it moved,** `{:overlay, source}`, before the changed state names, so `affected/2` answers it from the readers index as for a state: every slot reading the source fetches again, and its cells and the cells changing it render again (the validated surface's `readers`, under `{:overlay, source}`). `writes/2` lists an `add` or a `remove` as its overlay's identity, so a runtime holding `:session` elsewhere sends it there, and `apply/3` without `:session` among its `scopes:` neither judges nor applies it ([03 §1.5](03-state.md#state-value)).
- **The wire** ([03 §1.6](03-state.md#state-wire)) reads an `add`'s value field by field and a `remove`'s identity by the source's schema, a time from ISO 8601, a point from `[lon, lat]` and a color from CSS text, as it reads a value an action sets.

```test:overlay-actions
add and remove actions build and round-trip through the map and JSON forms; a bad source, set or reset beside one, both effects and an unknown key are faults at their paths; at validation a source no slot reads and one with no identity are faults at the action; the validated surface holds each changed source and its changers; the wire reads an added row's time field from ISO 8601
```

```test:overlay-visitor
a row added and a row removed through apply/2 show in that visitor's table, the change named by its overlay and affected/2 fetching the source's slot and rendering its changers; a second visitor's state over the same sources renders the source's rows, and the source holds no change; writes/2 answers the overlay's identity at :session, and apply/3 without :session leaves it unapplied
```

### 3.4 Reading through the overlay {#writes-overlay-read}

**Readers see the source's rows with the visitor's overlay applied,** packed and columnar, at fetch ([06 §3.5](06-pages.md#pages-surface-fetch)), so every reader of the source, a table or a chart, sees them alike. A source the visitor hasn't changed is fetched as it always is.

- **`Macaw.Overlay.read/4`,** of an overlay, a delivery's packed table, the policy's `filters` and the request's params, answers the table the visitor sees: each removed row retracted, then each added row the params select appended (`Macaw.Data.Table.append/2`), copying no chunk. A param `filters` maps to a field selects the added rows whose field equals its value (each of its values, for a list), `nil` selecting every row; one mapped to `nil` selects every row. An empty overlay answers the table as it is.
- **The source's rows are never decoded.** A removed row of a one-field identity held as text, binary, int64 or a dictionary is found by matching its identity's bytes in the column's buffers, as macaw_data's encoding table lays them out ([macaw_data 01 §1.1.6](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-table-packed)), and cut out by slices of the table, which copy nothing; an identity of several fields, or in another form, is retracted by `Macaw.Data.Table.apply/2`. No map is built per row of the source, and the added rows are each a chunk of their own, picked by their chunks.
- **Finished as one:** the overlaid delivery is finished as one whose source honors nothing but its params (macaw_data's finishing, [macaw_data 01 §2.4](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-finishing)), so the window, the order and the budget apply to the visitor's rows and the source's alike, and an added row sorts among the source's. The source is asked for as many more rows as the visitor removed, so a budget it cuts to still holds as many once they are retracted.
- **Its faults draw the reader `invalid`:** a table whose columns aren't the overlay's, `{[:overlay], {:columns, expected, given}}`; one of a source's chunks laid by its window (one with an origin), `{[:overlay], :origin}`, since a visitor's row belongs to no slot of the source's; a delivery that didn't pack, `{[:overlay], {:type, :table}}`.
- **The visitor's own values are legal for the visitor** ([07 §2.2](07-documents.md#documents-request-check)): a `values_from` state of a changed source also takes, and its view control also offers ([05 §6.7](05-components.md#components-controls)), the values the visitor's added rows hold in its field (`Macaw.Overlay.values/2`), so a row added with a new range can be filtered to. **They are that visitor's alone:** they come from the visitor's own overlay, on the visitor's own page, so another visitor's filter never offers them, and another visitor's write of one is `{:not_allowed, value}` as any value outside the data is.

```test:overlay-own-values
the filter offers the values of the visitor's own added rows and apply/3 takes them; another visitor's filter over the same sources never offers them and refuses one written by hand
```

```test:overlay-read
the overlaid table is the source's rows less the removed and plus the added the params select, through filters by a field, a list of values and a param selecting nothing; it is sorted, windowed and cut to the budget with the source's, the budget asked for growing by the removed rows; retracting by buffers equals retracting by Table.apply over generated tables of text, number and category identities; columns the overlay doesn't share, an origin and an unpacked delivery are faults; an added row's new value is offered by the filter and taken by apply/3
```

```test:overlay-read-cost
reading through an overlay of 100,000 rows costs under a twentieth of the reductions decoding its identity column costs and under half a reduction a row, its identities matched in the column's buffers; every chunk of the table read is one of the source's or the overlay's, so nothing is copied or rebuilt per row
```

### 3.5 With no socket: POST forms and one seam {#writes-overlay-post}

**The add form and the remove control work with no socket,** on a page's first render or with JavaScript off, as POST forms, as the view controls work through GET ([05 §6.7](05-components.md#components-controls), [03 §3.3](03-state.md#state-persistence-links)). Macaw parses and applies; the host routes.

- **The forms:** rendering `:socketless` with the host's `links:`, each cell whose actions change a source is handed `"changes"`, `%{"writable", "form"}`, its form `%{"action", "hidden"}`: the page's address with the view written into its query, as a link to it would be, so a POST keeps the visitor's sort and filter; and the fields every POST carries: the host's **`hidden:`**, a new key of `links:` mapping names to text (Plug's `_csrf_token`), and **`"mw-changes"`**, the visitor's changes held `:visit` as text, so a page with no socket keeps them from one POST to the next. A `links:` `hidden:` that isn't a map is `{[:links, :hidden], {:type, :map}}`, an entry that isn't text to text `{[:links, :hidden, name], {:type, :text}}`.
- **`Macaw.State.submit/4`,** of a state, the validated surface, the params a form sent and opts, is the one seam for every form a page sends: a POST with no socket and, live, the add form's `"mw-submit"` (`Macaw.State.submit_event/0`):
  - the carried changes, `"mw-changes"`, are read back first, each row judged again by its schema and the host's rules, since a form is anyone's to edit, and one that can't be used is left out;
  - an add form's row, `"mw-row"`, each field's text by name, is read at this edge by the source's schema (`Overlay.read_row/2`) and applied as the `add` action of the cell and event the payload `"mw"` names; a row sent to an event that adds nothing is `{["mw-row"], {:no_add, name}}`;
  - any other payload, a remove control's or a reset's, is read by `event/3` and applied by `apply/3`.
  - It answers `{:ok, state, changed}`, the cell's feedback cleared; `{:refused, state, faults}`, nothing applied but the carried changes, the state holding the cell's **feedback**, the text the visitor entered and the faults by path, which the cell's next render shows at each field ([05 §6.8](05-components.md#components-changes)); or `{:error, faults}` for params it can't read: not a map holding `"mw"`, `{[], {:type, :event_params}}`, and `event/3`'s faults. `opts`: `now:` (required) and `legal:`, as `apply/3` takes it; opts that aren't a keyword list, an unknown opt, and a `now:` missing or not a `DateTime` are faults by key.
- **The host's route** is a POST to the page's own path, read the way GET persistence is (§3.3 of 03):

  ```elixir
  def create(conn, params) do
    {:ok, state, _dropped} = Macaw.State.restore(fresh_state(conn), Url, conn.query_params, legal: legal)

    state =
      case Macaw.State.submit(state, validated, conn.body_params, now: DateTime.utc_now(), legal: legal) do
        {:ok, state, _changed} -> state
        {:refused, state, _faults} -> state
        {:error, _faults} -> state
      end

    render_page(conn, state)
  end
  ```
- **Held `:session`,** `Macaw.State.persist/3` through `Macaw.State.Persistence.Session` writes the changes under the surface's own key for them, `"<surface>:changes"`, as text, and `restore/3` reads them back, judging every row again; with `Url` neither does. **A write is never a link:** the link builder ([03 §3.3](03-state.md#state-persistence-links)) answers no `href` for an event that would change a visitor's overlay, an `add`, a `remove` or a `reset: :all` with changes to take back, so no GET anyone could follow changes server-held state. With no socket such a control is a POST form through `submit/4`, the reset's too (§3.6).
- **The cost of carrying:** the remove controls share one POST form after the table, each button naming it (`form=`) and carrying its row's event as `mw`, so the carried changes are written once per table, not once per row.

```test:overlay-post
rendered socketless with links, the add form and the table's remove controls are POST forms to the page's address with the view in its query, carrying the host's hidden fields and the visit's changes; submitting the add form as a browser does through submit/4 adds the row, a refused row comes back with its text and its faults at their fields, and a remove button's POST removes its row; with no links the live form renders; bad params, a row to an event that adds nothing and bad opts are faults; a bad hidden: in links is a fault by key
```

```test:overlay-carried
the changes carried in a POST are read back with every row judged again, a forged or malformed row dropped and the rest kept, text over 64 KiB or not JSON keeping none; a plain GET of the page carries none, so a reload starts from the source; held :session the changes persist through session persistence and restore with the session, and never through a URL
```

### 3.6 Taking the changes back: `reset: :all` {#writes-overlay-reset}

**One control takes the view and the data back to where the page started** (macaw#446 need 5): the reset action's target **`:all`** ([03 §1.3](03-state.md#state-reset)) is `:view` and every overlay of the surface, cleared. Applied by `apply/2` with the cell's other actions, its changed names are the overlays it cleared and the view's states it moved; `writes/2` lists the view's states and each overlay's identity; `Macaw.State.reset/3` of `:all` is the effect alone, the same changes. A `:session` state and a `:shared` one are still never reset ([03 §1.3](03-state.md#state-reset)): the overlay is the visitor's changes to the data, which `:all` names.

**With no socket, `reset: :all` is a POST** (macaw#446 need 5, with JavaScript off too): it clears changes the server holds, `:session` ones among them, so it is a write, never a link. A cell with a `reset: :all` action is handed the POST form's facts in `"changes"`, as an add form is (§3.5), and the built-in reset control (`"macaw.reset"`, [05 §6.9](05-components.md#components-reset)) renders it as a `<form method="post">` carrying its event as `mw`, which `Macaw.State.submit/4` applies; the host then persists the state, so a session's changes are gone and the view is the starting page's. `reset: :view` moves only URL-held state, and stays a link.

```test:overlay-reset-socketless
with no socket, after rows added and removed held :session and the view sorted, the reset control is a POST form, its event applied by submit/4 to the state restored from the session and the URL: the source's rows render, the view is the starting page's, and the session holds no change; reset: view stays a link, and an add, a remove or a reset: all with changes to take back has no link
```

```test:overlay-reset
after rows added and removed and the view sorted and filtered, a reset: all action through apply/2 gives the fresh page's state and the source's rows rendered, answering the overlays and states it moved; reset/3 of :all does the same, and writes/2 lists the view and the overlay; an overlay left as it was changes nothing
```
