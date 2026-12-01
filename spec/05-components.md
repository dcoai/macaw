# 05 — Components, cells and containers {#components}

<!-- surfex: class architecture -->

A **component** is a registered implementation of one public contract. Built-in and third-party components use the same contract ([00](00-overview.md) goal 8). A **cell** places a component in a surface.

**Two libraries** (#137): the contract is `macaw_component`'s, specified in [its own repository](https://github.com/dcoai/macaw_component/blob/main/spec/README.md), so a component package implements it without the core; §5 and §6's built-in components are the core's, `macaw`. §7 settles where the contract names something the core runs. §1–4 moved to `macaw_component` with their anchors (#141); each keeps its heading here and points to where it is now.

## 1. What a component declares {#components-declares}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §1.2](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-declares), with the behavior and its static declarations ([§1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-behavior)), slots ([§1.3](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-slots)), events, announcements, observation and shortcuts ([§1.6](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-events)), assets, hooks and proxy routes ([§1.8](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-assets)), and isolation and access ([§1.9](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-isolation)).

### 1.1 Parameters {#components-parameters}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-parameters).

### 1.2 Budget per slot {#components-budget}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §1.4](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-budget).

### 1.3 State a component writes and reads {#components-state}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §1.5](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-state).

### 1.4 Reading load {#components-reading}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §1.7](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-reading).

## 2. Kinds {#components-kinds}

<!-- surfex: class moved -->

Moved: [macaw_component 01 §2](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-kinds), with each kind's output rules in [02 §4](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-kind-rules).

Which kind a cell takes is the page's: [06 §2](06-pages.md#pages-templates).

## 3. Rendering rules {#components-rendering}

<!-- surfex: class moved -->

Moved: [macaw_component 02 §5](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-rendering), with the assigns ([§1](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-assigns)), the context ([§2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-context)) and the client protocols ([§8](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-client)).

## 4. Drawn states, the runtime value and isolation {#components-states}

<!-- surfex: class moved -->

Moved: [macaw_component 02 §6](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-states) and [§7](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-contained). The contained cell that holds a value, heap-limited and restarted by its surface with a backoff (100 ms doubling to 10 s, reset after 30 s alive) and shown as `crashed` meanwhile, is `macaw_live`'s, so a component's crash never takes down the page that carries the visitor's observation (visualize.md C13; dcotek_web.md C13). **Embedded applications** (macaw#9's demos) are a container pattern running a nested LiveView with its own limits.

## 5. Containers {#components-containers}

A **container** is a component of kind `:container` whose content is surfaces, its **panes**: tabs, drawer, accordion, split. The contract's half is `macaw_component`'s ([02 §4](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-kind-rules)): the kind, its patterns, and rendering the panes it is handed in `@settings["panes"]`. This section is the core's half (§7): panes as surfaces, rendering them lazily and computing them eagerly, opening one as a step, nesting, exports and the built-in containers.
- Each pane is a surface, with its own state (§5.1).
- Panes **render** lazily, but **compute** whatever other nodes depend on ([03](03-state.md#state-dag), §5.2).
- **Opening a pane is a view change** (a step), never navigation (§5.3).
- Each container type follows its accessibility pattern ([10](10-web.md#web-a11y), §5.6–5.9).
- **A container may position its panes by its own coordinate model:** the Scene (§5.10).
- **Nesting** is only through containers, to a **depth of 3** (surface → container → surface …). A surface's grid never directly contains a grid (§5.4).

| Container | Registered as | Pattern | Panes | `open` |
|---|---|---|---|---|
| tabs (§5.6) | `"macaw.tabs"` | a tab list with roving focus | one or more | the pane shown, the first for `""` or a name of no pane |
| drawer (§5.7) | `"macaw.drawer"` | a disclosure, or a non-modal dialog | one | the pane when open, `""` when closed |
| accordion (§5.8) | `"macaw.accordion"` | a heading and a disclosure button per pane, one open at a time | one or more | the pane open, `""` for none |
| split (§5.9) | `"macaw.split"` | two regions with a separator between, a disclosure collapsing the second | two | `"both"`, or `"first"` with the second collapsed |

**`Macaw.Container`** is the core's side of a container, a behavior its built-ins implement beside `Macaw.Component`, with two optional callbacks a third-party container may also give: **`panes/0`**, `{min, max}`, the panes it takes (`max` a positive integer or `:infinity`), one or more without it; and **`shown/2`**, of its resolved settings and its panes' names in order, the names it shows, without it the pane its `open` setting names, else the first.

### 5.1 Panes {#components-panes}

**A container cell lists its panes** under `panes`, in order, each `%{name:, label:, surface:}`: the pane's name, unique among the cell's panes, the value of `open` that shows it; its label, the text of its tab, button or heading; and the surface it shows, by name. The surface is reusable: the same surface may be a pane on one page and a region's on another (06 §3).

```yaml
cells:
  views:
    component: macaw.tabs
    settings: {label: "Service views"}
    panes:
      - {name: overview, label: "Overview", surface: service_overview}
      - {name: logs, label: "Logs", surface: service_logs}
```

- **`Macaw.Surface.Cell.new/2` builds them,** every fault at once: panes that aren't a non-empty list, `{:type, {:list, :map}}` at `[:panes]`; an entry that isn't a map, `{:type, :map}` at `[:panes, i]`; a key it doesn't take, `:unknown_key`; a missing `name`, `label` or `surface`, `:required` at its key; a name or surface that is no name, `{:type, :name}`; a label that isn't non-empty text, `{:type, :string}`; a name given twice, `{:duplicate, name}` at the later's `[:panes, i, :name]`. A cell without panes holds `nil`. Panes round-trip through the map and JSON forms, written only when given, and a layer replacing the cell replaces them with it.
- **Which kind:** a cell with panes takes `:container` when it names no kind ([06 §2.6](06-pages.md#pages-stack-validate)), and the place it sits in must allow it, as for any kind.
- **`Macaw.Surface.validate/4` judges the container cell** beside its other faults: a cell of kind `:container` without panes, `:required` at `[:cells, cell, :panes]`; panes on a cell of another kind, `{:panes_kind, kind}` there; a count the container doesn't take, `{:pane_count, min, max}` there. **`%Macaw.Surface.Validated{}`'s cell holds `panes`**, the list as built, `nil` for a cell that isn't a container. A surface validated alone holds its panes by name: their surfaces are the page's to resolve.
- **`Macaw.Page.validate/3` resolves each pane** against its `surfaces:`, validating the pane's surface placed as the container's pane, `[kind: :content, kinds: kinds]`, a cell naming no kind taking `:content` and the kinds allowed being the container's own place's. Each fault of a pane is at the pane's path, `[:regions, region, i, :cells, cell, :panes, j | path]`, and a pane's pane under its own; a surface the page doesn't hold is `{:unknown_surface, name}` at `[…, :panes, j, :surface]`, and **one the page already holds** (in a region or another pane) is `{:duplicate, name}` there: a surface appears once on a page, since its state and its exports are named by it ([03 §5](03-state.md#state-exports)).
- **Each pane is a surface with its own state,** `Macaw.State.new/2` of its validated surface, as any surface's: an event on a pane's cell changes that pane's state alone.
- **`Macaw.Page.surfaces/1`,** of a validated page, answers **every surface it holds**, panes included, in page order: the regions by name, each region's surfaces in flow order, each followed depth first by its panes, its container cells in reading order and each one's panes in order. Each is `%{surface: name, validated: validated, at: path, depth: depth, container: container}`: `at` its path from the page (`[:regions, region, i]`, a pane's its container's `at` and `[:cells, cell, :panes, j]`), `depth` 1 for a region's and one more for each pane, and `container` `nil` for a region's, else `%{surface: s, cell: c, pane: p}`. **`%Macaw.Page.Validated{}` holds it as `surfaces`.** What a page owns over its surfaces reads them all: its plan, its navigations and the page params state reads (06 §1.2, §5), so a pane's components are planned and its navigate actions are steps.

```test:containers-panes
a cell's panes build, round-trip through the map and JSON forms written only when given, and take :container when no kind is named; panes that aren't a non-empty list, an entry that isn't a map, an unknown key, a missing name, label or surface, a name or surface that is no name, an empty label and a name given twice are faults at their paths, all at once; at validation a container without panes, panes on another kind and a count the container refuses are faults at its panes, and Validated holds them
```

```test:containers-page
the page validates each pane's surface placed as the container's pane, its faults under the pane's path, a cell naming no kind taking :content and a kind the container's place refuses being a fault; an unknown surface and one the page already holds are faults at the pane's surface; surfaces/1 answers every surface in page order with its path, depth and container, and the plan and navigations read the panes
```

```test:containers-own-state
each pane is a surface with its own state: an event on a pane's cell changes the pane's state and no other surface's
```

### 5.2 Rendering lazily, computing eagerly {#components-panes-render}

- **Every pane computes.** A pane is in `Macaw.Page.surfaces/1` whether it is shown or not: its state is held, and its state and exports are nodes of the page DAG ([03 §6](03-state.md#state-dag)): `Macaw.Page.Graph` is built over every surface `surfaces/1` answers, and `Macaw.Page.Pulse` takes and runs each one's state, so a closed tab's export still reaches the mirrors and derived sources that read it. Only rendering waits.
- **A pane renders only when shown.** **`Macaw.Container.shown(validated, cell, opts)`,** of a validated surface and a container cell's name, answers `{:ok, names}`, the panes shown, in pane order: what the container's `shown/2` answers for its settings at `state:`, the surface's `%Macaw.State{}` (each state at its initial value when not given), every bound setting resolved as rendering resolves it. In `mode:` `:print` and `:neutral`, where nothing can open a pane, **every pane is shown**, as print opens disclosures ([06 §2.7](06-pages.md#pages-print)). `opts` is a keyword list of `state:` and `mode:` (`:socketless`). Its faults: a name no cell has, `{[:cell], {:unknown_cell, name}}`; a cell that isn't a container, `{[:cell], {:not_a_container, name}}`; a mode that is none, `{[:mode], {:enum, modes}}`; a state of another surface, `{[:state], {:surface_mismatch, name}}`, or one that is no state, `{[:state], {:type, :state}}`; opts that aren't a keyword list `{[], {:type, :keyword}}`, an unknown one `:unknown_key`.
- **The host hands the shown panes' markup.** `Macaw.Surface.cells/3`, `cell/4` and `render/3` take **`panes:`**, `%{cell => %{pane => markup}}`, each markup the pane's surface rendered, a safe value. **A container cell's `settings["panes"]`** is then its panes in order, each `%{"name" => name, "label" => label, "open" => shown?, "html" => html}`: a shown pane's markup as handed (empty when none is), and `nil` for one not shown, whose panel the container draws empty and `hidden`, so every `aria-controls` names an element. A component never declares `"panes"`: the core hands it ([macaw_component 02 §4](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-kind-rules)). `cells/3`'s faults gain `panes:` that isn't a map, `{[:panes], {:type, :map}}`; a cell that isn't a container, `{[:panes, cell], {:not_a_container, cell}}`; a pane it doesn't have, `{[:panes, cell, pane], {:unknown_pane, pane}}`; markup that isn't a safe value, `{[:panes, cell, pane], {:type, :safe}}`.
- **Handed no panes** (a host that holds no surfaces, the kit), a built-in container draws its pattern around one empty pane named `pane`, labeled by its `label`, so its pattern is checked alone.
- **`Macaw.Container.render(validated, name, env)`,** of a validated page and one of its surfaces' names, renders it with its shown panes, depth first: `{:ok, markup}`. For each container cell it fetches and renders each shown pane, **and no other,** with the pane's own state, its heading level the container's cells' level and its width the container cell's declared width, then hands them to the container. `env` is `Macaw.Surface.fetch/2`'s and `render/3`'s, the same for every surface, with **`states:`**, `%{surface => %Macaw.State{}}`, each surface's state, at its initial values when not given. Its faults: a surface the page doesn't hold, `{[:name], {:unknown_surface, name}}`; `states:` that isn't a map, `{[:states], {:type, :map}}`; a surface's state its surface refuses, at `[:states, surface | path]`; and an env `Macaw.Surface.readers/2` or `cells/3` refuses, at `[:surfaces, surface | path]`. A fault never raises. **It costs the surfaces it renders, never a search of the page's:** each surface and each shown pane is found through the index `Macaw.Page.validate/3` built (`Macaw.Page.Validated`'s `index`), a surface rendered with no state given renders at the initial state built there once, each surface's env is judged once for its fetch, its chrome and its cells, its faults read from that one judgment with no readers built, and whether a container's module chooses its panes (`shown/2`) is read when its cell is validated, never on a render (#414).

```test:containers-render-indexed
Macaw.Container.render/3 of a page of 20 surfaces and 5 containers (tabs, accordion, split, drawer) finds no surface or pane by search, reads no container's exports, builds no readers and no initial state, and judges each surface's env once, at a bounded cost; its markup in every mode is the markup it rendered before
```

```test:containers-lazy
a closed pane computes but doesn't render: shown/3 answers the open pane only, and every pane in print and neutral; cells/3 hands a shown pane's markup and nil for the rest, every panel present; Macaw.Container.render/3 fetches and renders only the shown panes while surfaces/1 lists every pane, and a closed pane's export reaches a mirror through the page's pulse; bad panes, opts and env are faults by path, never a raise
```

### 5.3 Opening a pane is a step {#components-panes-open}

- **Every built-in container has `open`,** a bindable parameter, and declares the event `"open"` with the default action `%{on: "open", set: "open", value: {:event, [:value, "open"]}}`, so a container cell holds the per-cell state `<cell>.open` ([03 §1.3](03-state.md#state-default-actions)), at `:surface` scope, its initial value the cell's literal `open`, else the default.
- **The control that opens a pane emits `open`,** its value `%{"open" => value}` the value it gives, through `Macaw.Component.Client.event/3`; in `:socketless` with the host's `links:`, it is an `<a href>` to the view with that value written in ([03 §3.3](03-state.md#state-persistence-links)), so a pane opens with no socket.
- **Applying it is a view change:** `Macaw.State.apply/2` changes `<cell>.open`, `Macaw.State.affected/2` names the container's cell to render again, and `Macaw.Page.steps/2` answers no navigation for it ([06 §5](06-pages.md#pages-steps)). The page and its URL's path never change; only the state does, recorded and shareable as any state.
- **A value naming no pane** shows what the container shows by default, never a fault: state changes at events, and a stale or hand-edited value must still render.

```test:containers-open-step
opening a pane applies the container's open event as a view change of <cell>.open, which affected/2 renders again and steps/2 takes no navigation for; the next render shows the opened pane; socketless with links, the control is a link to the view with it open
```

### 5.4 Nesting {#components-nesting}

- **Only through containers.** A cell holds a component, never a surface (a `surface` key on a cell is `:unknown_key`), and a surface holds another only as a container's pane, so a surface's grid never directly contains a grid.
- **To a depth of 3.** A region's surface is at depth 1, and a pane of a container on a surface at depth `n` at `n + 1`. **`Macaw.Container.max_depth/0`** is `3`. A pane that would be at depth 4 is `{:too_deep, 4, 3}` at its `[…, :panes, j, :surface]`, and its surface is not validated.
- **No cycle.** A pane whose surface is one it sits in is `{:cycle, names}` at its surface, `names` the surfaces from its region's to it and back to the first, before any other judgment of it.

```test:containers-nesting
nesting to depth 3 validates and a pane at depth 4 is {:too_deep, 4, 3}; a pane showing a surface it sits in is a cycle naming the chain; a cell can't hold a surface
```

### 5.5 Containers' exports {#components-container-exports}

A container publishes only what its placement declares ([03 §5](03-state.md#state-exports)):
- **Its own state** is its cell's: `<cell>.open` is a state the surface holds, exported as any cell's own parameter, `exports: %{"view" => "open"}` on the cell ([03 §5.1](03-state.md#state-exports-declare)).
- **Each pane's exports are its surface's,** bound by the pane's surface's name, since a pane is a surface the page holds once, under its own name (§5.1). Nothing inside a pane is reachable but through them, and a container adds no export of its own.

```test:containers-exports
a container's open is the surface state <cell>.open, which its cell exports; each pane is a page surface under its own name in surfaces/1, so a mirror binds its exports by that name, and a mirror of a pane's internal state is not_exported at the mirror's path
```

### 5.6 The tabs {#components-tabs}

`Macaw.Builtin.Tabs`, registered as `"macaw.tabs"` in the package `Macaw.Builtin`, of kind `:container`, `:pure`, a `Macaw.Container`: the [WAI-ARIA tabs pattern](https://www.w3.org/WAI/ARIA/apg/patterns/tabs/).
- **Parameters:** `label` (text, `"Views"`), the tab list's name; `open` (text, `""`, bindable), the pane shown, the first for `""` or a name of no pane.
- **Declarations:** no slots; the event `"open"` and its default action (§5.3); `observes: [:activate]`; reading load `:glance`. **Panes:** one or more; it shows the one `open` names, else the first.
- **Markup:** a `<div class="mw-tabs">`; a `<div role="tablist" class="mw-tabs-list">` named by `aria-label`, holding a tab per pane, `<button type="button" role="tab">` of its label, with its id `Context.id/2` of `tab-<pane>`, `aria-controls` its panel's id, `aria-selected` `"true"` on the shown pane and `"false"` on the others, and the event `open` with `%{"open" => pane}`, or, given a link for it, `<a role="tab" href>` with the same attributes and no event wire; then a `<div role="tabpanel" class="mw-tabs-panel">` per pane, its id `panel-<pane>`, `aria-labelledby` its tab, `tabindex="0"`, holding the pane's markup when shown and empty and `hidden` when not.
- **Roving focus:** the tab list is one tab stop. The selected tab has `tabindex="0"` and every other `"-1"`, so Tab enters the list at the selected tab and leaves it to the panel; the arrow, Home and End keys moving focus among the tabs, and Enter or Space opening the focused one, are the client's ([10 §4](10-web.md#web-a11y)). In `:print` and `:neutral` every panel shows, none `hidden`.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Tabs.stylesheet/0`, at `stylesheet_path/0`, its content address, as the table's (§6.1): every color a theme property with its fallback, no `url(` and no `@import`.
- **It passes `macaw_component`'s kit.**

```test:tabs-declares
the tabs' parameters, event, default action, observations, reading load and pane count are as declared, and shown/2 answers the pane open names, else the first
```

```test:tabs-markup
the tabs render a named tab list of buttons, the shown one selected and its only tab stop, each controlling its panel; the shown panel holds its pane and the others are empty and hidden; socketless with links each tab is a link; print shows every panel; handed no panes it draws one; it passes the component kit
```

```test:tabs-stylesheet
the tabs' stylesheet has a rule for every class they emit, every color a theme property, no url( and no @import, and its path is its content's address
```

### 5.7 The drawer {#components-drawer}

`Macaw.Builtin.Drawer`, registered as `"macaw.drawer"` in `Macaw.Builtin`, of kind `:container`, `:pure`, a `Macaw.Container`: one pane behind a toggle, as a [disclosure](https://www.w3.org/WAI/ARIA/apg/patterns/disclosure/) or a non-modal [dialog](https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/).
- **Parameters:** `label` (text, `"Details"`), the drawer's name, the toggle's text; `open` (text, `""`, bindable), the pane's name when open, `""` when closed; `as` (category `"disclosure"` or `"dialog"`, `"disclosure"`), its pattern.
- **Declarations:** no slots; the event `"open"` and its default action (§5.3); `observes: [:activate]`. **Panes:** exactly one; it shows it when `open` names it.
- **Markup:** a `<div class="mw-drawer">`; a `<button type="button" class="mw-drawer-toggle">` of its label, its id `Context.id/2` of `toggle`, `aria-expanded` whether the pane shows, `aria-controls` the panel's id, and the event `open` with `%{"open" => pane}` when closed and `%{"open" => ""}` when open, or a link for it; then the panel, its id `panel-<pane>`: as a disclosure a `<div class="mw-drawer-panel" role="region">` named by `aria-labelledby` the toggle; as a dialog a `<dialog class="mw-drawer-panel">` named by `aria-labelledby` the toggle, with the `open` attribute when shown and a close `<button type="button">` emitting `open` with `""` first in it. The panel holds the pane's markup when shown, and is empty and `hidden` when not. Escape closing the dialog is the client's.
- **Stylesheet:** `Macaw.Builtin.Drawer.stylesheet/0` at `stylesheet_path/0`, as the tabs'. **It passes the kit.**

```test:drawer-markup
the drawer renders a toggle that expands and controls its panel, emitting open with the pane when closed and empty when open; open, the panel holds the pane, closed it is empty and hidden; as a dialog the panel is a dialog named by the toggle with a close button; a count other than one pane is a fault; socketless with links the toggle is a link; it passes the component kit
```

### 5.8 The accordion {#components-accordion}

`Macaw.Builtin.Accordion`, registered as `"macaw.accordion"` in `Macaw.Builtin`, of kind `:container`, `:pure`, a `Macaw.Container`: the [WAI-ARIA accordion pattern](https://www.w3.org/WAI/ARIA/apg/patterns/accordion/), one pane open at a time.
- **Parameters:** `label` (text, `"Sections"`), its name; `open` (text, `""`, bindable), the pane open, `""` for none.
- **Declarations:** no slots; the event `"open"` and its default action (§5.3); `observes: [:activate]`. **Panes:** one or more; it shows the one `open` names, else none.
- **Markup:** a `<div class="mw-accordion" role="group">` named by `aria-label`; per pane, a heading at the context's level (`Context.heading/2`) of class `mw-accordion-heading` holding a `<button type="button">` of its label, its id `head-<pane>`, `aria-expanded` whether it shows and `aria-controls` its panel, emitting `open` with `%{"open" => pane}` when closed and `""` when open, or a link for it; then its panel, a `<div role="region" class="mw-accordion-panel">`, its id `panel-<pane>`, named by `aria-labelledby` its button, holding the pane's markup when shown and empty and `hidden` when not. Buttons, not `<details>`: the server must know which pane opens, since a closed one isn't rendered (§5.2). In `:print` and `:neutral` every panel shows.
- **Stylesheet:** `Macaw.Builtin.Accordion.stylesheet/0` at `stylesheet_path/0`, as the tabs'. **It passes the kit.**

```test:accordion-markup
the accordion renders a named group of headings at the context's level, each a button expanding and controlling its panel; the open pane's panel holds it and the others are empty and hidden; opening one closes the other; print shows every panel; it passes the component kit
```

### 5.9 The split {#components-split}

`Macaw.Builtin.Split`, registered as `"macaw.split"` in `Macaw.Builtin`, of kind `:container`, `:pure`, a `Macaw.Container`: two panes side by side or stacked, with a [separator](https://www.w3.org/WAI/ARIA/apg/patterns/windowsplitter/) between them and a disclosure collapsing the second.
- **Parameters:** `label` (text, `"Split view"`), its name; `orientation` (category `"horizontal"` or `"vertical"`, `"horizontal"`), side by side or stacked; `position` (number, `50`, bindable), the first pane's share in percent, drawn at the nearest step of 10 from 10 to 90 (`Macaw.Builtin.Split.step/1`); `open` (category `"both"` or `"first"`, `"both"`, bindable), whether the second pane shows.
- **Declarations:** no slots; the event `"open"` and its default action (§5.3); `observes: [:activate]`. **Panes:** exactly two; it shows both for `"both"` and the first for `"first"`.
- **Markup:** a `<div class="mw-split mw-split-<orientation> mw-split-<step>" role="group">` named by `aria-label`, `<step>` the drawn position (`mw-split-50`), placed by classes and never inline style; the first pane's `<div role="region" class="mw-split-pane">`, its id `panel-<first>`, named by `aria-label` its label; a `<div role="separator" class="mw-split-separator">` with `aria-orientation` the separator's own (`vertical` between panes side by side), `aria-valuenow` the drawn position, `aria-valuemin="10"`, `aria-valuemax="90"`, `aria-controls` the first pane, a name and `tabindex="0"`, focusable as a window splitter is; a `<button type="button" class="mw-split-toggle">` naming the second pane, `aria-expanded` whether it shows and `aria-controls` its panel, emitting `open` with `"first"` when both show and `"both"` when collapsed, or a link for it; then the second pane's region, its id `panel-<second>`, empty and `hidden` when collapsed. Moving the separator by key or pointer, emitting a change of `position`, is the client's.
- **Stylesheet:** `Macaw.Builtin.Split.stylesheet/0` at `stylesheet_path/0`, with a rule per orientation and step. **It passes the kit.**

```test:split-markup
the split renders its two panes as named regions with a separator between, valued at the drawn position in steps of 10 and placed by class; its toggle expands and controls the second pane, collapsing it to empty and hidden; a count other than two is a fault; it passes the component kit
```

### 5.10 The Scene {#components-scene}

<!-- surfex: deferred #394: the Scene, its camera and breakpoints -->

**A container may position its panes by its own coordinate model.** The Scene is such a container, and belongs to the core or `macaw_live`, since its panes need the core's cell machinery; it draws its own furniture through `Macaw.Draw` ([macaw_frame 01 §8](https://github.com/dcoai/macaw_frame/blob/main/spec/01-components.md#components-scene), #334). A scene is one visual; the live elements embedded in it (a terminal, a chart) are its panes, placed in scene coordinates. Its camera and breakpoints are state sources, and its playhead is the `window` with `as_of` ([03](03-state.md#state-sources)), so they are recorded and shareable like any other state. (macaw_compose#22, R20.)
- **Its panes are §5.1's,** each a surface with its own state, rendered lazily and computed eagerly (§5.2), nested as §5.4 says, with a `box` beside its name, label and surface: its rectangle in scene coordinates.
- **What it draws through `Macaw.Draw`:** its **camera**, the transform from scene coordinates to the container's CSS pixels; its **furniture** (backgrounds, grids, connectors between panes and labels) as scene IR, under a Frame's CSP rules; and each pane's box mapped through the camera to the CSS box its surface lays out at, so a pane's components lay out at the size they are shown.
- **Its state:** `camera` and `breakpoints`, standard state sources its component writes ([03 §1.7](03-state.md#state-later)); the playhead is `window` with `as_of`.

It is its own proposal (#394), split out of #369 because it needs `macaw_frame` as a dependency, released with `Macaw.Draw`'s camera, and the two standard sources with their own value types.

## 6. Packaging {#components-packaging}

<!-- surfex: deferred #168: the built-in prose and cards -->

Components ship in packages, which bring their own dependencies (Macaw never imports them) and register through the registry ([12](12-registry.md)).

**Built in,** in `macaw`'s package `Macaw.Builtin`: content components using the same contract as any package:
- **prose** (Markdown) and **cards**;
- **the table:** an HTML `<table>` of kind `:content`, with a caption, header cells with scope, sortable columns as real buttons, a budget per slot, reading load `:scan`, and rows that write `selection` by identity. Dashboards (metresis#452, visualize#755) and `macaw_edit` share it (macaw_compose#22, decision 10).
- **the status grid** (§6.2): one tile per thing, its state's words and its role's color, reading load `:glance`;
- **the stat** (§6.3) and **the meter** (§6.4): one number from a slot's rows, alone or against its range, reading load `:glance`;
- **the record** (§6.5): one row as a definition list, reading load `:scan`;
- **the feed** (§6.6): time-ordered rows, newest first, reading load `:scan`;
- **the view controls** (§6.7): the sort, a filter on one field and the theme switch, of kind `:control`, each offered the data's values and working with no socket;
- **the row changes** (§6.8): the add form, of kind `:control`, and the table's remove control in each row, changing the visitor's overlay of a source ([13 §3](13-writes.md#writes-overlay));
- **the reset control** (§6.9): one button taking the page back to where it started, a link or, for `reset: :all`, a POST with no socket.

**The built-ins read columns, never rows** (#381): data stays columnar from the source to the markup. A delivery comes to a built-in packed into its table, once, at fetch ([06 §3.5](06-pages.md#pages-surface-fetch)), and each built-in that reads rows (the table, the status grid, the stat, the meter, the record and the feed) reads the columns it needs from it with macaw_data's packed reads (`Macaw.Data.Table.fold_column/4`, each value read from its chunk's buffers with no list of the column built), never packing it again and never building a map per row: the record reads its one row alone (`Table.rows_at/2`), and the status grid orders the rows' indexes, not the rows (`Macaw.Data.Source.Order.sort_with/4`). A delivery handed over unpacked, as a component kit hands one, is packed once by the render that reads it. What each draws is unchanged.

```test:builtins-packed-reads
the table, status grid, stat, meter, record and feed render 1,000 packed rows building no row map and packing nothing, the record reading its one row; every built-in's render is byte-identical to the one that read row maps, pinned by digest over deliveries as maps, tuples and a packed table, the rows newest first or a sample, every schema, mode and drawn state, 1,000 rows, and whole surfaces fetched under every source capability and ceiling
```

**The status grid and the feed do once per render what every tile and item shares** (#408), as the table does for its rows (§6.1): the grid's tile id prefix is checked once by `Context.id/2` (`"<instance>-s"`, then `-` and the base64url spelling, which needs no check of its own), its detail's unit is resolved once (`Macaw.Builtin.Text.unit/3`), and a status's roles and display names are read from the schema and judged once (`Macaw.Builtin.Text.roles/2` and `words/2`, the functions of a state that `role/3` and `words/3` ask), never once a tile or an item; each value's text is escaped as iodata and spliced into the markup, never flattened to a binary of its own, here and in the record. **The grid sorts only names out of their order:** names delivered in the order its sort gives (as a source keeping its rows by name delivers them) are drawn as delivered, since a stable sort of them is their order. What each draws is unchanged.

```test:builtins-per-render
a 1,000-tile status grid and a 1,000-item feed run no regex, build no id, resolve no unit and read no display names per tile or item, flatten no value to a binary, and cost a bounded number of reductions; the grid sorts no names delivered in its order; their renders are byte-identical, pinned by digest, with a schema of roles and display names, a word that spells no class, a unit, and names in their order and out of it
```

**Expected packages:**
- **`macaw_frame`:** the Frame (every chart, map and diagram, `:contained`), the Sparkline and the shared Legend, with registered layer kinds and catalogs ([macaw_frame's spec](https://github.com/dcoai/macaw_frame/blob/main/spec/README.md), #334). It supersedes the earlier plan of `Visualize.Macaw.*` inside visualize (visualize#946);
- **metresis:** dashboard and panel components, plus its shaping functions, so remote hosts can draw them (metresis#556);
- **`macaw_edit`:** data-editing components ([13](13-writes.md));
- **components built on ryutronic:** wizards, durable jobs, an assistant.

### 6.1 The table {#components-table}

`Macaw.Builtin.Table`, registered as `"macaw.table"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`:
- **Parameters:** `caption` (text, `"Table"`), the table's name; `identity` (text, `""`), the field naming each row, `""` for rows that can't be selected; `sort` (text, `""`, bindable), the field rows are sorted by, `""` for the delivered order; `order` (category `"asc"` or `"desc"`, `"asc"`, bindable); `first` (number, `0`, bindable), the first row a live table's range shows (#440); `remove` (text, `""`), the words of each row's remove control, `""` for none (§6.8).
- **Declarations:** one slot, `rows`, of whole rows, with one optional role, `columns` (`many`, any type): the fields shown, in the order bound (`fields: %{"columns" => ["host", "p50"]}`). Being a role, each field is checked against the source's schema at validation ([06 §3.4](06-pages.md#pages-surface-validate)), so a field the source lacks is a fault at its path before any data flows; unbound, every column of the delivered table shows. Events `"sort"`, `"select"`, `"range"` and `"remove"` (§6.8); **default actions** ([03 §1.3](03-state.md#state-default-actions)): `sort` sets `sort` from `{:event, [:value, "sort"]}` and `order` from `{:event, [:value, "order"]}`, so a table sorts with no declarations, and `range` sets `first` from `{:event, [:value, "first"]}`, so a live table's range moves with none; `writes: %{"selection" => :identity}`; `observes: [:activate, :select]`; reading load `:scan`. **Its order** (`order/2`, [macaw_component 01 §1.4](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-budget)): with `sort` naming a field, the rows slot asks for `[{sort, :asc | :desc}]` in its `order` direction, and `[]` without one, so a delivery capped at its budget holds the first rows in that order (spec/06 §3.5). **Its request reads `sort` and `order` alone** (`request_reads("rows")`, [03 §1.5](03-state.md#state-value), #441), so a change of `first` or any other setting renders it with no fetch.
- **Budget:** the rows its declared height shows at `2rem` (32 px) a row, times four for scrolling, at least 10.
- **Markup:** a `<table class="mw-table">` with its `<caption>`; a header row of `<th scope="col">`, one per column shown (the `columns` bound, else the delivered table's columns in its column order: name order for rows given as maps), each a real `<button type="button">` emitting `sort`, its `value` attribute the field and its event's value the sort a click gives, `%{"sort" => field, "order" => next}`: `"desc"` on the column sorted ascending, else `"asc"`, computed at render from the current settings so two plain `set`s flip the order with no conditional (the event through `Macaw.Component.Client.event/3`, [03 §1.6](03-state.md#state-wire), so it emits in `:live` and `:socketless` and not in `:neutral` or `:print`), or, where `Client.link/3` answers an `href` for the event (`:socketless` with the host's `links:`, [03 §3.3](03-state.md#state-persistence-links)), an `<a href>` to the sorted view in its place, carrying no event wire; its text the field's label from the source's schema, with its unit after it in parentheses when it has one, written as its display symbol with its annotations rather than its UCUM code (`Temperature (°C)` for `Cel`, `Request rate (request/s)` for `{request}/s`, the code itself only where it has no symbol; `Macaw.Builtin.Text.heading/3`, over `Context.label/3`, `Context.unit/3` and macaw_units' [display symbol](https://github.com/dcoai/macaw_units/blob/main/spec/01-units.md#units-symbol), `Macaw.Units.Unit.symbol/2`, the field's name when the schema gives no label), and the sorted column's `<th>` carrying `aria-sort` (`ascending` or `descending`); a row per delivered row, sorted when `sort` names a column (nil last, ties in delivered order), each `<td>` the value as text, `nil` empty; with an `identity` field, each row's first shown cell holds a `<button type="button">` named `Select` and the identity, emitting `select` with the row's identity as the term it is (`%{identity => value}`: a string, a number, a boolean or a `DateTime` as it is, an atom as its spelling, as a `:category` reads it, and a value no state type holds, such as a `Date`, as its spelling), and the same term as the value, which `Client.event/3` writes for the wire and `State.event/3` reads back (#292), so a selection equals the row's identity; and the row's id is `Context.id/2` of `r-` and the identity's spelling, base64url-encoded so any identity makes an id, so ids are stable; a `capped` or `stale` table draws its notice above its rows, and any other non-live state its notice alone.
- **The selection** ([03 §1.7.7](03-state.md#state-selection-pure)): handed one in its context, the `<tr>` of the row holding it (`Context.selected?/2`) gains the class `mw-selected` and `aria-current="true"`, and every other row's `mw-muted`; its stylesheet outlines the one and fades the others. With none, nothing is read or written for it; with one, its fields' columns are read once from the packed table and each row is matched on a map of those fields alone, never built whole.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Table.stylesheet/0`, served from `'self'` at `stylesheet_path/0`, its content address, as the grid's is ([06 §3.3](06-pages.md#pages-grid)): rules for the table, its caption, cells, header and select buttons, header links, and the sorted column's mark (`aria-sort`'s ▲ or ▼). Every color is a theme custom property with the default theme's value as its fallback ([macaw_layers 04 §6](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md#themes-delivery)); it has no `url(` and no `@import`.
- **It passes `macaw_component`'s kit**, the core being the contract's first implementer ([macaw_component 00 §3](https://github.com/dcoai/macaw_component/blob/main/spec/00-overview.md#component-order)).
- **Its rows cost the row's own work** (#382): a table draws every row of every render, so what is the same for every row is built once per render. The select event's instance and name are encoded once (`Macaw.Component.Client.events/2`) and each row's event attributes come from its value and identity alone (`Client.row_event/2`, [macaw_component 02 §8.3](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-client-events)), the same bytes as `Client.event/3`'s; the row id's prefix is checked once by `Context.id/2`, the base64url spelling after it needing no check; each cell's escaped text is spliced into the markup as iodata, never flattened to a binary of its own; and a row's cells are walked once, with no index list. Each column is read once from the delivery's packed table, its cells' text escaped as it is read (§6). **Its sort is the delivery's order when that is the table's:** a delivery whose rows a source or the runtime put in the slot's order (`served.ordered`, the table's `order/2`), by a field whose order's keys are the table's (a `:time`'s instant, a `:number`'s value, a `:text`'s string, or a `:category`'s spelling where its schema declares no order of its values), is drawn in its order with no sort; any other is sorted in one pass over its sort column's values, by row index, never by row. **A capped delivery is sorted once per fetch, never per render** (#410): a source that stopped short (`served.capped`) serves its rows in the order (`:source`), or finishing orders the rows it cut (`:sample`), at fetch, so every render of that fetch draws them in that order. **A row's identity is encoded once** (#410): written for the wire once, `Client.row_scalar/1` ([macaw_component 02 §8.3](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-client-events)), and spliced as both its select event's value and its identity, where events work; in `:neutral` and `:print`, where the event is inert, nothing is encoded. The rendered bytes are the same as when each row was built whole and every render sorted.

**Its rows are keyed parts** (#434): its render of a table is a `Macaw.Builtin.Table.Rows`, safe HTML (`Phoenix.HTML.Safe`) of three parts: its head (a capped or stale table's notice, the caption, the header and the opening `<tbody>`), its rows in the order drawn, each `{key, version, markup}`, its tail, and its scope, with a live range's gaps (below) as parts of their own, `gap_before` and `gap_after`, and the `range` drawn. Flattened, it is the head, the gap before, each row's markup, the gap after and the tail: the bytes above, in every mode, so a runtime that places a render whole places it as it did ([06 §3.6](06-pages.md#pages-surface-render)), and the byte digests are of it flattened. A runtime that places rows by key (macaw_live's keyed comprehension) sends only the rows whose markup changed, and a re-sort or a moved window moves rows rather than drawing them again. **A row's key is unique within the render:** its identity's spelling, what its id spells, or, for a row with no identity field, no identity, or an identity a row drawn before it already has, its position in the delivery. macaw itself renders no HEEx: `phoenix_live_view` is only its tests' dependency.

**A row's version is what its markup reads beyond the table's scope** (#439), so a runtime can keep a row's markup and reuse it (macaw_live's row memo): its version is `{chunk version, place, mark}`, the version of the delivery's chunk holding the row (`Macaw.Data.Table.Chunk.version/1`, its content digest or its derivation digest, macaw_data's [spec/01 §1.1.3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-table-chunk-identity)), the row's place in that chunk and its selection mark (`:selected`, `:muted` or `nil`), and `nil` where the chunk has no version, whose rows are never reused; the scope, `{instance, events?, columns, identity field, remove}`, is what every row's markup reads besides: the instance its select event and id name, whether events work in the mode, the columns shown, the identity field, and its remove control's words and POST form, `nil` with none (§6.8). **Two rows with equal versions in renders with equal scopes have equal markup.** A chunk's version covers all its rows, so a change to one row changes the versions of every row its chunk holds (up to 8,192), while the rows of a chunk left as it was, the earlier chunks of an append or the same rows fetched again, keep theirs.

```test:table-row-versions
over generated tables, each also with rows appended and with one row changed, rendered in several settings, modes and selections, rows of equal scope and version have equal markup; in a 1,000-row table a one-row change moves every row's version, an append keeps the earlier chunk's rows' versions and gives the new row the new chunk's, and the same rows fetched again keep theirs; a version carries the row's place and mark, and the scope changes with the instance, the mode's events, the columns and the identity field
```

**It takes the rows its runtime already holds** (#465): handed macaw_component's `held` assign ([its spec/02 §1.2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-held)), a map from `{scope, version}` to markup, it still reads every row's key, version and place in the order drawn, which read only the packed columns, and for a row whose `{scope, version}` is in it, its own scope and a version other than `nil`, it answers the held markup and draws nothing of the row; every other row it draws. An entry under another scope, or for no version, it ignores, so a row of a chunk with no version is always drawn. Given held rows, it reads the shown columns only if some row isn't held. Flattened, the render is the bytes it draws given `held: nil`, which rests on equal scope and version meaning equal markup (above). A render with every row held spends a small part of one that draws them: for a 1,000-row packed table with an identity, measured 2026-11-23, 30,464 reductions against 275,511.

```test:table-held-rows
over generated deliveries as maps, packed and with chunks of no version, settings, modes, heights that draw a range or every row, bound columns and selections, the table given the rows another render placed (every one or a subset, beside entries under another scope and for no version) answers the bytes it draws with held nil, the same keys and versions, each held row the held markup undrawn and no other; a 1,000-row table with every row held costs under a fifth of drawing them
```

**A live table draws a range of its rows** (#435, #440)
: in `:live`, the rows its height shows at 32 px a row (as its budget counts them, at least 1) and an overscan of half as many on each side (at least 5), a window that starts the overscan before its `first` row, kept whole at the end of the rows and never before the first (`first` read whole; a non-number reads as 0). Its `range` is `{from, count, total}` in drawn order, and the rows not drawn are counted, not drawn: the head ends at `</thead>`, and the rows' `<tbody>` stands between an empty `<tbody class="mw-gap" data-mw-gap="N" aria-hidden="true">` before it and one after it, each `N` the rows it stands for, for a client to size (it carries no inline style, which a strict CSP refuses), outside the rows' `<tbody>`, so their striping is their own. A live table whose rows the window holds draws them all, as every other mode always does, and so draws today's bytes: `range` `nil`, no gaps, the rows' `<tbody>` in the head and the tail. `:print`, `:neutral` and `:socketless` read no `first`. Placed keyed, moving the range sends the rows entering and the gaps, never the head. The scroll hook that sizes the gaps and emits `range`, with `%{"first" => row}` as its value, is the live runtime's (macaw_live's).

```test:table-row-range
over generated deliveries, first rows, heights and settings, a live range draws exactly the rows of the whole render from its start, count of them, with gaps counting the rows before and after, its head the whole's without the rows' tbody, and draws the whole when the window holds every row; a 1,000-row live table at 320 px draws 20 rows from first 500, the window kept whole at the end and from the start for a first past either, and socketless, neutral and print draw every row whatever first is; placed keyed, moving the range by 10 sends 10 rows and the gaps and never the head
```

```test:table-keyed-rows
the table's keyed parts flatten to its render before them, over generated deliveries as maps and packed tables, served in an order or none, capped or not, with identities that repeat and are missing, every sort, order, bound columns, links, selections, every mode and the drawn states with rows; each row's key is unique, its identity's spelling or its position, the same in every mode; placed as a keyed comprehension, a one-row change and an append to a 1,000-row table each send that row alone, and a re-sort sends none
```

```test:table-render-bytes
the table's render is byte-identical to the one each row built whole, pinned by digest over deliveries as maps, tuples and a packed table, rows of every value kind, identities of every type, sorts in either order, every mode, links, bound columns, labeled schemas, every drawn state and a 1,000-row table; each row's select payload decodes to its row's event
```

```test:table-render-cost
rendering a 1,000-row table costs a bounded count of reductions and of allocated heap words, under what building each row's event whole cost
```

```test:table-identity-once
a 1,000-row table whose rows are named by a time encodes each row's identity once, splicing it as its event's value and identity, the bytes and payloads it drew encoding both, at a bounded cost in reductions under what encoding both cost; neutral and print encode none
```

```test:table-selection
handed a selection, the table's row holding it is mw-selected with aria-current and every other mw-muted, its id kept, in a table with an identity and one without; a row matches as Context.selected?/2 matches it, an atom as its spelling and a composite by every field; its stylesheet carries both rules
```

```test:table-selection-cost
a selection over a 1,000-row table marks one row and mutes the rest at a bounded count of reductions over the render with none, and bounded reductions and heap words in all
```

```test:table-ordered-delivery
a fetched 1,000-row table whose rows are already in its sort order renders them with no sort and at a bounded cost in reductions and heap words, under what sorting row maps cost; a delivery in no order or by a category the schema orders is sorted, and either draws the same bytes
```

```test:table-capped-sort-once
a capped fetch, from a source that orders and caps, one that caps alone and one that does neither, is in the table's order once fetched, and two renders of it sort nothing, drawing the bytes sorting it again draws, at a bounded cost in reductions under what sorting on each render cost; a capped delivery in no order is still sorted
```

```test:table-declares
the table's parameters, slot, events, selection write, observations, reading load and budget are as declared
```

```test:table-order
the table's order is its sort column in its direction, none without a sort; a capped table holds the first rows in it from a source that orders and from one the runtime orders, and one cut by a capping source says it is a sample; slots pool only on equal orders, and a sort the schema can't answer draws the cell invalid
```

```test:table-headers
each column's header is its field's label, its unit's display symbol with annotations after it in parentheses when the schema gives one (the code where it has no symbol), the field's name when it gives no label; the sort button's value is the field, whatever the label
```

```test:table-columns
the columns role chooses the columns shown and their order, and the select button sits in the first shown cell; sorting by a field not shown still sorts; unbound, every column shows; a field the source lacks, or one listed twice, is a validation fault at its path
```

```test:table-stylesheet
the table's stylesheet has a rule for every class and element the table emits, every color a theme property, no url( and no @import, and its path is its content's address
```

```test:table-markup
the table renders a caption, scoped header buttons that sort, each carrying the next sort and order (desc on the column sorted ascending, else asc), rows sorted by a field in either order with nil last, selection buttons and stable ids with an identity, and its notice when not live; it passes the component kit; it declares default actions on sort setting sort and order
```

### 6.2 The status grid {#components-status-grid}

`Macaw.Builtin.StatusGrid`, registered as `"macaw.status_grid"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`: one tile per thing, showing its state (#256).
- **Parameters:** `label` (text, `""`), the grid's heading, none when empty.
- **Declarations:** one slot, `rows`, with three roles, each checked against the source's schema at validation ([06 §3.4](06-pages.md#pages-surface-validate)): `name` (`:category`, `:text` or `:number`, `identity: true`), what each tile is about; `status` (`:category`), its state; `detail` (optional, `:time`, `:number`, `:category` or `:text`), a line under the state. Reading load `:glance`; no events and no writes.
- **Budget:** `nil`, every row up to the host's ceiling; no order.
- **Markup:** a `<div class="mw-status-grid">`, its `label` as a heading at the context's level (`Context.heading/2`) when given, and a `<ul>` of one `<li class="mw-status-tile mw-status-<role>">` per row, in the order of the `name` field's values compared by its type as a source orders them ([macaw_data 01 §2.3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-request)), or as delivered when the slot has no schema. Each tile holds the name, the state's words and the detail:
  - **the role** is the one the `status` field's schema gives the state ([macaw_data 01 §1.6](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-measure)), a theme's word: `neutral` for a state with none, for no state, and for a word that spells no class (lower-case letters, digits, `-` and `_`, starting with a letter). A theme's own word is kept as a class the theme may style;
  - **the state's words** are its value's display name from the schema, else its spelling, and an en dash for no state, so color is never the only cue;
  - **the detail** is its value as text, with its unit's display symbol after it (`Macaw.Builtin.Text.unit/3`, §6.1), and nothing for `nil`;
  - **the tile's id** is `Context.id/2` of `s-` and the name's spelling, base64url-encoded, so ids are stable;
  - a `capped` or `stale` grid draws its notice above its tiles, any other non-live state its notice alone, and a live slot with no rows draws `no_data`.
- **The selection** ([03 §1.7.7](03-state.md#state-selection-pure)): handed one in its context, the `<li>` of the tile whose row holds it (`Context.selected?/2`) gains the class `mw-selected` and `aria-current="true"`, and every other tile's `mw-muted`; its stylesheet outlines the one and fades the others. With none, nothing is read or written for it.
- **Stylesheet:** one static sheet, `Macaw.Builtin.StatusGrid.stylesheet/0`, served from `'self'` at `stylesheet_path/0`, its content address: the grid, its tiles, and a rule per built-in status role (`good`, `warning`, `bad`, `info`, `neutral`, `roles/0`), each a theme custom property with the default theme's value as its fallback ([macaw_layers 04 §6](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md#themes-delivery)); it has no `url(` and no `@import`.
- **It passes `macaw_component`'s kit.**

```test:status-grid-declares
the status grid's parameter, roles, reading load and budget are as declared and it is a member of Macaw.Builtin; a surface checks its roles against the source's schema, a status bound to a number and a field the source lacks being faults at their roles
```

```test:status-grid-markup
the status grid renders one tile per row in the name field's order, each tile's role from the schema's status (neutral without one or for a word that spells no class), the state's display words or spelling always, the detail with its unit's symbol, stable ids, a heading only with a label, no inline style, and its notice when not live; it passes the component kit
```

```test:status-grid-selection
handed a selection, the status grid's tile holding it is mw-selected with aria-current and every other mw-muted; its stylesheet carries both rules
```

```test:status-grid-stylesheet
the status grid's stylesheet has a rule for every class it emits and each built-in role, every color a theme property, no url( and no @import, and its path is its content's address
```

### 6.3 The stat {#components-stat}

`Macaw.Builtin.Stat`, registered as `"macaw.stat"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`: one number from a slot's rows, with its label and unit (#256).
- **Parameters:** `label` (text, `""`), the heading, the field's label from the schema when empty; `reduce` (category, `"latest"`, bindable), one of `latest`, `delta`, `sum`, `mean`, `min`, `max`, `median` and `count`; `digits` (category, `""`), `"0"` to `"6"` decimal places, `""` for the measure's own; `format` (text, `""`), a d3-format specifier ([macaw_format 01 §2](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md#format-notation)) that overrides the number, `digits` included, `""` for none. A `format` that is no specifier is the design's fault, found when its surface is validated: `Macaw.Format.parse/2`'s faults at `format`, such as `{:specifier, text}`, never a render's (#323).
- **Declarations:** one slot, `rows`, with two roles, each checked against the source's schema at validation ([06 §3.4](06-pages.md#pages-surface-validate)): `value` (`:number`), the field read; `t` (`:time`, `window: true`, optional), which `latest` and `delta` read by. Reading load `:glance`; no events and no writes.
- **Order and budget:** `latest` and `delta` ask for the rows newest first by the `t` role ([06 §3.5](06-pages.md#pages-surface-fetch)), and `latest` for one row, so a capped series holds its newest; the rest ask for no order, and every row up to the host's ceiling.
- **The number** (`Macaw.Builtin.Reading`): `latest` is the newest row's value, a gap being no reading; `delta` is the last reading in time minus the first; the others are the statistics of the same names ([macaw_data 04 §5](https://github.com/dcoai/macaw_data/blob/main/spec/04-operations.md#operations-statistics)) over the readings, gaps dropped. **A `count` lists no reading:** it is the column's present values counted from the packed table (`Macaw.Data.Table.count_valid/2`), so it costs no list of the column, however many rows. **Absence is never zero:** a slot whose readings are all gaps has no number, whatever the statistic, except `count`, which is `0`. `latest` or `delta` with no time field, neither bound nor the schema's window field, has no newest row, and draws `invalid` rather than call an arbitrary row the newest.
- **The reading as text** (`Macaw.Builtin.Reading.writer/3`, #323): the number is written by **its field's measure**, through `Macaw.Format.for_measure/2` and `measure/2` ([macaw_format 01 §6](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md#format-default)), its unit and quantity from the slot's schema, so a tile and an axis over one field write it alike: a duration compound (`1h 24m`), a currency by its code and minor units (`$1,240.00`), a ratio a percent (`91.40%`), a quantity rescaled within its unit's family (`1.50 MB`), a unit alone to its precision then its suffix, and a number with no measure by the axis's notation of its magnitude (`450`, `45,000`, `1.5M`). `count` counts rows, so its measure is `:count`, rounded and grouped, in no unit, whatever the field's. `digits` is its `precision:` and `format` its `format:`; the unit system is the viewer's, the context's `preferences.units`; the locale is English, macaw_format's default ([macaw_format 01 §3](https://github.com/dcoai/macaw_format/blob/main/spec/01-format.md#format-locale)), until a component's context carries the viewer's (macaw_component#64). A measure the formats refuse draws `invalid`. **The format is built once for the placement,** in the component's `prepare/2` (`Macaw.Builtin.Reading.prepare/2`, #411, [macaw_component 02 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-prepared)), since everything it reads holds for the placement's life; a render writes the number with its `prepared` format, and given `nil` builds it as `prepare/2` does, the same bytes.
- **Markup:** a `<div class="mw-stat">`; the label as a heading at the context's level (`Context.heading/2`), of class `mw-stat-label`; a `<p class="mw-stat-value">` of the number in a `<data value="…">`, its value the number as it is and its text the reading as text, its unit's suffix included, none for `count`. No number is an en dash, with no `<data>` and no unit. A `capped` or `stale` stat draws its notice above its number, any other non-live state its notice alone. **A `latest` that is the whole answer draws none:** it asks for one row, so its delivery is always reduced and its cell `capped`, but when `served.ordered` is `:source` or `:runtime` and `served.capped` is false, that row is the newest and nothing is missing. It keeps the notice when the source cut its rows before they were ordered (`:sample`) or says it stopped short, and every other statistic keeps it, having read only part of the data.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Stat.stylesheet/0`, served from `'self'` at `stylesheet_path/0`, its content address, every color a theme custom property with the default theme's value as its fallback; it has no `url(` and no `@import`.
- **It passes `macaw_component`'s kit.**

```test:stat-declares
the stat's parameters, roles and reading load are as declared and it is a member of Macaw.Builtin; digits outside its values is a fault; a surface checks the value role against the source's schema, a time and a field the source lacks being faults at the role
```

```test:stat-reduce
latest and delta ask for the rows newest first and latest for one row, the rest for neither; each statistic answers the operations' number over the readings, gaps dropped; delta is the last in time minus the first; on a surface, a capped series' latest is its newest from a source that orders and one that doesn't
```

```test:stat-count-packed
a count over 100,000 packed rows answers the operations' count of the present values, allocating no list of them, at a bounded cost
```

```test:stat-reading
the stat and the meter write a reading by its field's measure: bytes rescaled, a ratio a percent, a duration compound, a currency by its code, a temperature with its suffix, a number with no measure by its magnitude's notation; a count grouped in no unit; the viewer's unit system rescales; a design's format overrides the number and digits, and one that is no specifier is a fault at format, on the component and when its surface is validated
```

```test:stat-prepared
the stat and the meter render with their prepared format the bytes they render building it, at a bounded cost and at least 600 reductions under building it
```

```test:stat-markup
the stat renders its heading, its number in a data element at its digits, and its unit's symbol, none for a count, with no inline style; all-gap readings show an en dash and no data element, and a count of them is zero; latest or delta with no time field draws invalid and the other statistics still answer; capped and stale draw their notice above the number, other states the notice alone; a latest that is the whole answer, from a source that orders and one that doesn't, draws no notice, and a sample, a source's own capped, a statistic under a low ceiling and stale each keep it; it passes the component kit
```

```test:stat-stylesheet
the stat's and the meter's stylesheets have a rule for every class they emit, every color a theme property, no url( and no @import, and each path is its content's address
```

### 6.4 The meter {#components-meter}

`Macaw.Builtin.Meter`, registered as `"macaw.meter"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`: one number against its range (#256).
- **Parameters:** `label`, `reduce`, `digits` and `format` as the stat's (§6.3), with `format`'s fault; `min` (number, `0`); `max` (number, required), above `min`, else `{:not_above, min, max}` at `max`; `low`, `high` and `optimum` (numbers, each `nil` by default, meaning not given, not bindable, #272). Each one given must lie in the range, else `{:outside_range, value, min, max}` at its name, and `low` must not be above `high`, else `{:below_low, low, high}` at `high`.
- **Declarations, order and budget:** the stat's slot, roles, reading load, order, budget, number and reading as text (§6.3).
- **Markup:** a `<div class="mw-meter">`; the label as a heading at the context's level, of class `mw-meter-label`, its id `Context.id/2` of `label`; a native `<meter>` named by that heading through `aria-labelledby`, with `value`, `min` and `max`, and each of `low`, `high` and `optimum` given, an absent one left out, its fallback content the reading as text; and a `<p class="mw-meter-value">` of the reading as text, its unit's suffix included, then a `<span class="mw-meter-band">` of the word `low` or `high` when the number is below `low` or above `high`, so neither color nor length is the only cue. On a threshold is the middle band, as `<meter>` reads it, and `optimum` names no band: the word says where the number is, not whether that is good. `<meter>` clamps its bar to the range, and the text shows the true value. No number is an en dash and no bar. Its states are drawn as the stat's.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Meter.stylesheet/0`, as the stat's.
- **It passes `macaw_component`'s kit.**

```test:meter-declares
the meter's name and kind are as declared and it is a member of Macaw.Builtin; max is required, and a max not above min is a fault at its name; low, high and optimum are optional numbers, not bindable, each in the range, with low not above high, else a fault at its name
```

```test:meter-markup
the meter renders a native meter named by its heading, with its value and range, the true value and its unit's symbol beside it, a value past the range kept in both, each threshold given written and an absent one left out, the word low or high beside a number past that threshold, and an en dash and no meter with no readings
```

### 6.5 The record {#components-record}

`Macaw.Builtin.Record`, registered as `"macaw.record"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`: one row as a definition list (#256).
- **Parameters:** `label` (text, `""`), its heading, none when empty; `identity` (text, `""`, bindable), the row whose identity field has this value, which state will bind so a record follows a table's selection; `pick` (category `"first"` or `"last"`, `"first"`), the row in time order when `identity` is empty.
- **Declarations:** one slot, `rows`, with two roles, each checked against the source's schema at validation ([06 §3.4](06-pages.md#pages-surface-validate)): `fields` (`many`, any type, optional), the fields shown, in the order bound, every column of the delivered table when unbound; `t` (`:time`, `window: true`, optional), which `pick` reads by. Reading load `:scan`; no events and no writes.
- **Order and budget:** with no `identity`, one row, oldest first for `first` and newest first for `last`, by the `t` role ([06 §3.5](06-pages.md#pages-surface-fetch)); with one, every row up to the host's ceiling, in no order.
- **The row:** by `identity`, the row whose identity field's value is written as that text, `no_data` for none, and `invalid` for a schema with no single identity field, since a composite identity has no one value to look up by; else the row the order put first. `last` with no time field, neither bound nor the schema's window field, draws `invalid` rather than call an arbitrary row the last.
- **Markup:** a `<div class="mw-record">`; the `label` as a heading at the context's level (`Context.heading/2`), of class `mw-record-label`, when given; a `<dl>` of each field's `<dt>`, its label and unit's display symbol (`Macaw.Builtin.Text.heading/3`), and its `<dd>`, the value as the table writes it (`Macaw.Builtin.Text.value/1`), `nil` empty. **A picked row that is the whole answer draws no notice:** it asks for one row, so its cell is `capped`, but with no `identity`, `served.capped` false and `served.ordered` not `:sample`, nothing is missing. A row looked up by `identity` may have been past the cap, so it keeps the notice above its list, as a sample, a source's own `capped` and `stale` do; any other non-live state draws its notice alone.
- **The selection** ([03 §1.7.7](03-state.md#state-selection-pure)): handed one in its context, the `<div class="mw-record">` gains the class `mw-selected` and `aria-current="true"` when its row holds it (`Context.selected?/2`), and `mw-muted` when it doesn't; its stylesheet outlines the one and fades the other. With none, nothing is read or written for it.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Record.stylesheet/0`, as the stat's (§6.3).
- **It passes `macaw_component`'s kit.**

```test:record-declares
the record's parameters, roles, reading load, order, budget and membership are as declared; a surface checks the fields role against the source's schema, a field the source lacks being a fault at the role
```

```test:record-reads
on a surface, first and last are the oldest and newest row from a source that orders and one that doesn't, and identity finds its row; last with no time field draws invalid and first still answers
```

```test:record-markup
the record renders a definition list of labels and unit symbols, values as the table writes them, a gap empty, a heading only with a label, no inline style; the fields role chooses the fields and their order; no matching identity draws no_data, and no single identity field invalid; a picked row draws no notice, while a sample, a capped source, a lookup and stale keep theirs, and other states draw the notice alone; it passes the component kit
```

```test:record-selection
handed a selection, the record is mw-selected with aria-current when its row holds it and mw-muted when it doesn't; its stylesheet carries both rules
```

```test:record-stylesheet
the record's stylesheet has a rule for every element it emits, every color a theme property, no url( and no @import, and its path is its content's address
```

### 6.6 The feed {#components-feed}

`Macaw.Builtin.Feed`, registered as `"macaw.feed"` in the package `Macaw.Builtin`, of kind `:content`, `:pure`: time-ordered rows, newest first (#256).
- **Parameters:** `label` (text, `""`), its heading, none when empty; `limit` (number, `20`), the most items shown, a positive whole number, else `{:type, :pos_integer}` at `limit`.
- **Declarations:** one slot, `rows`, with four roles, each checked against the source's schema at validation ([06 §3.4](06-pages.md#pages-surface-validate)): `t` (`:time`, `window: true`), when; `title` (`:text` or `:category`), what happened; `body` (`:text`, optional); `level` (`:category`, optional), how much it matters. Reading load `:scan`; no events and no writes.
- **Order and budget:** the newest `limit` rows, newest first by the `t` role ([06 §3.5](06-pages.md#pages-surface-fetch)).
- **Markup:** a `<div class="mw-feed">`; the `label` as a heading at the context's level (`Context.heading/2`), of class `mw-feed-label`, when given; an `<ol>` of `<li class="mw-feed-item">`, each a `<time datetime>` of the row's time, written as the table writes it, a `<p class="mw-feed-title">`, and a `<p class="mw-feed-body">` when it has one. **A level** adds the class `mw-feed-<role>`, the role its schema's `status` gives it, `neutral` without one (as the status grid's, §6.2), and a `<p class="mw-feed-level">` of its words, so color is never the only cue. **The newest `limit` are the whole answer:** its cell is `capped` when there are more, but nothing it asked for is missing, so it draws no notice unless the source cut its rows before they were ordered (`:sample`) or says it stopped short. `stale` draws its notice above the list, any other non-live state its notice alone, and a live slot with no rows draws `no_data`.
- **The selection** ([03 §1.7.7](03-state.md#state-selection-pure)): handed one in its context, the `<li>` of the item whose row holds it (`Context.selected?/2`) gains the class `mw-selected` and `aria-current="true"`, and every other item's `mw-muted`; its stylesheet outlines the one and fades the others. With none, nothing is read or written for it.
- **Stylesheet:** one static sheet, `Macaw.Builtin.Feed.stylesheet/0`, as the stat's (§6.3), with a rule per built-in status role.
- **It passes `macaw_component`'s kit.**

```test:feed-declares
the feed's parameters, roles, reading load, order, budget and membership are as declared; a limit that isn't a positive whole number is a fault; a surface checks the roles against the source's schema, a title bound to a number and a field the source lacks being faults at their roles
```

```test:feed-reads
on a surface, the feed holds the newest limit rows, newest first, from a source that orders and one that doesn't, with no capped notice; a sample and a source's own capped keep the notice
```

```test:feed-selection
handed a selection, the feed's item holding it is mw-selected with aria-current and every other mw-muted; its stylesheet carries both rules
```

```test:feed-markup
the feed renders its heading only with a label, a list of times, titles and bodies, a level's role class and words, neutral without a role, no inline style; stale draws its notice above the list, other states the notice alone, and no rows no_data; it passes the component kit
```

```test:feed-stylesheet
the feed's stylesheet has a rule for every class it emits and each built-in role, every color a theme property, no url( and no @import, and its path is its content's address
```

```test:builtins-end-to-end
a surface of every built-in component over in-memory sources validates and renders in every mode, with no inline style, and each is a member of Macaw.Builtin
```

### 6.7 The view controls {#components-controls}

**Three built-in controls change how the data is viewed** (#452, macaw#446 need 1): the sort, a filter on one field, and the theme switch. Each is a cell of the document, not host markup; each writes its state through the cell's own `set` actions (§1.3 of [03](03-state.md#state-actions)); each offers only what the data holds; and each works live and with no socket, on a page's first render or with JavaScript off.

```elixir
Macaw.Surface.build!("demo",
  state: %{
    "range" => %{type: :category, values_from: "birds.range"},
    "birds.sort" => %{type: :text, values: ["name", "range", "wingspan"], initial: "name"},
    "birds.order" => %{type: :category, values: ["asc", "desc"], initial: "asc"}
  },
  cells: [
    {"macaw.sort", name: "sort", kind: :control,
     actions: [%{on: "sort", set: "birds.sort", value: {:event, [:value, "sort"]}},
               %{on: "sort", set: "birds.order", value: {:event, [:value, "order"]}}]},
    {"macaw.filter", name: "range", kind: :control, settings: %{"label" => "Range"},
     actions: [%{on: "filter", set: "range", value: {:event, :value}}]},
    {"macaw.theme_switch", name: "theme", kind: :control,
     actions: [%{on: "theme", set: "theme", value: {:event, :value}}]},
    {"macaw.table", name: "birds", source: "birds", params: %{"range" => {:state, "range"}}}
  ]
)
```

- **The components,** each in the package `Macaw.Builtin`, of kind `:control`, `:pure`, with no slots and no default actions, so a control never names a state itself:
  - **`Macaw.Builtin.Sort`, `"macaw.sort"`:** a table's sort field and order. Parameters `label` (text, `"Sort"`), the choices' legend; `field` (text, `"Sort by"`) and `order` (text, `"Order"`), its two selects' labels. Its event `"sort"` carries `%{"sort" => field, "order" => order}`, as the table's own sort headers do (§6.1). A table's sort is per-cell state (`<cell>.sort`, `<cell>.order`, [03 §1.3](03-state.md#state-default-actions)), so its placement's actions set that cell's states, declared on the surface with their legal values as `Macaw.Surface.expand/2` writes them; either action may be left out, and the control then offers the one it sets. The order's options are written `Ascending` and `Descending`.
  - **`Macaw.Builtin.Filter`, `"macaw.filter"`:** one value of one field. Parameters `label` (text, `"Filter"`), its select's label; `none` (text, `"All"`), the words of an option for no value, which clears the filter, `""` for no such option. Its event `"filter"` carries the value chosen, and its action sets a `values_from` state ([03 §1.7.1](03-state.md#state-values-from)) that a slot's request param or a derived source reads.
  - **`Macaw.Builtin.ThemeSwitch`, `"macaw.theme_switch"`:** the viewer's theme. Parameters `label` (text, `"Theme"`) and `none` (text, `"Default"`), the option for no theme, the host's. Its event `"theme"` carries a theme's name, and its action sets the `theme` preference, which rendering applies by itself ([03 §1.7.3](03-state.md#state-preferences)). Its options are written as their names with `_` as a space.
- **A control is a behavior of macaw's,** `Macaw.Control`, as `Macaw.Container` and `Macaw.RequestReads` are: `chooses/0` names the event it chooses with. **Each `set` action of the cell on that event is a choice:** the state it sets, and the place in the event's value it reads, `{:event, :value}` for a control of one choice or `{:event, [:value, key]}` for each of several.
- **Validated with the surface** ([06 §3.4](06-pages.md#pages-surface-validate)), each fault at once, at `[:cells, cell, :actions, i | path]`:
  - a control with no choice: `{:no_choices, event}` at `[:cells, cell, :actions]`;
  - a choice's `value` that is neither path, a key read twice, or a control mixing the value itself with keys of it: `{:type, :choice}` at `[..., :value]`;
  - a state whose legal values can't be offered, neither closed `values`, nor `values_from`, nor the `theme` preference: `{:no_choices, name}` at `[..., :set]`; a `multi` one, which a select holds one value of, `{:multi_state, name}` there; an unknown one as any action's (§1.3 of 03).
  - The validated surface holds each control's choices (`choices`, `%{key, state}` in the actions' order) and `offered`, the `values_from` states the controls offer, in name order.
- **Its options are the state's current legal values,** so a choice is always among what the data holds ([07 §2.2](07-documents.md#documents-request-check)): a state's closed `values` in their order; a `values_from` state's current values, read by `Macaw.Surface.legal/3`, in their order; and, for the `theme` preference, the registry's themes by name ([12 §1.1](12-registry.md#registry-host)). Each option is its value as the state holds it and its text as persistence writes it ([03 §3.2](03-state.md#state-persistence-restore)).
  - **Rendering takes them as `legal:`,** a key of `render/3`'s, `cells/3`'s and `cell/4`'s env ([06 §3.6](06-pages.md#pages-surface-render)), the same map `apply/3` takes, each entry a set or a list; a `legal:` that isn't a map is `{[:legal], {:type, :map}}`, an entry neither a set nor a list `{[:legal, name], {:type, :list}}`. A live runtime reads them once for `apply/3` and hands the same values to the render (macaw_live #82).
  - **`render/2` and `show/2` read them** when the host gives no `legal:`: `legal/3` of `offered`, with the fetch's sources, now, viewer, timeout and manager, in the same call that fetches; when reading them together fails, each state is read on its own, so one source that can't answer leaves the other controls offered.
  - **A choice with no legal values given offers nothing:** a check that can't be made is never a pass, so the control draws `loading` rather than offer a value nobody checked.
  - **The core hands them in the cell's settings,** as it hands a container its panes (§5.2): `"choices"`, a list in the actions' order of `%{"key", "state", "field", "current", "options"}`, the key read, the state, its URL parameter (`"<surface>[<state>]"`), its current value and its options, each `%{"value", "text"}`; and `"form"`, the GET form's facts below or `nil`. A component handed none (a kit's fixture) renders one empty choice under its label.
- **Markup:** each choice is a native `<select class="mw-control-select">` named by its `<label class="mw-control-label" for>`; a control of several groups them in a `<fieldset>` whose `<legend>` is its `label`, and one of one choice labels its select with its `label`. The current value's option is `selected`; a `none` option for no value comes first. Three forms, by what the mode allows:
  - **With no socket, a GET form over the URL** ([03 §3.3](03-state.md#state-persistence-links)): rendering `:socketless` with the host's `links:`, one `<form class="mw-control" method="get">` whose `action` is the page's address (`to` of no params, its query left off, since a GET submission replaces it), the visit's params with the current state written in, less the control's own states, as `<input type="hidden">`s in name order, each select named by its state's URL parameter, each option's value its text, and a `<button type="submit">` `Apply`. Submitting it loads the view chosen, which `Macaw.State.restore/4` reads back with the legal values, so the controls work on the first render and with JavaScript off.
  - **Live, a form a choice:** in `:live`, and in `:socketless` without `links:` (inert until the socket connects, as every event wire is), each select in its own `<form class="mw-control-choice" phx-change="mw-event">` with a stable id, `<instance>-choice-<i>-form` (`i` the choice's place, as its select's id is `<instance>-choice-<i>`), so LiveView recovers it after a reconnect (#463), the select named `mw`, each option's value the event's JSON payload as `Macaw.Component.Client.event/3` writes it. A change sends the one LiveView event every control sends, read by `Macaw.State.event/3` ([03 §1.6](03-state.md#state-wire)); a control of several choices carries the other choices' current values in each option's payload, so a change writes them all.
  - **In `:neutral` and `:print`,** a `<p class="mw-control">` of each choice's label and its current option's words, with no form and no event wire.
- **Stylesheet:** one static sheet the three share, `stylesheet/0` of each, served at `stylesheet_path/0`, its content address: every color a theme custom property with the default theme's value as its fallback; no `url(` and no `@import`.
- **Each passes `macaw_component`'s kit,** accessibility included: a label for each select, native `<select>` and `<form>` elements, keyboard use with no tab index of their own.
- **It costs its options' work:** a control's render costs a bounded count of reductions an option, each option's text or payload written once.

```test:controls-declares
the sort, filter and theme switch are members of Macaw.Builtin of kind control with their parameters, one event each and no default actions, controls by chooses/0; a control with no choice, a choice's path of neither form, a key read twice or keys mixed with the value, a state with no legal values to offer, a multi state and an unknown one are faults at their paths at once; a document of controls round-trips through its JSON form; the validated surface holds each control's choices and the values_from states offered
```

```test:controls-live
the table sorts and filters from the document's sort and filter, each option's payload read by event/3 as LiveView sends a form's change and applied by apply/3 with legal:, a sort's choice carrying the other's current value, the none option clearing the filter; a value the data doesn't hold, sent by hand, is refused with the state kept, and a write with no legal values is unchecked; the theme switch's choice applies the theme
```

```test:controls-socketless
rendered socketless with links, each control is a GET form to the page's path, the visit's params and the state chosen kept as hidden inputs, each select named by its state's URL parameter with options of persistence's text; submitting a form as a browser does and restoring it with restore/4 renders the table filtered and sorted and the theme applied; with no links the live forms render, and in neutral and print the choices as text with no form and no wire
```

```test:controls-rerender
a control is among the readers of each state it chooses, so affected/2 renders it when one changes, whatever wrote it, and it renders at its new current; a surface with no control has the readers it had; each live form carries a stable id, unique per choice, and the page's ids are unique
```

```test:controls-refused
a hand-made GET with a filter value the data doesn't hold, a sort field outside its values and a theme the registry lacks is refused value by value by restore/4, each state keeping its value and the rest restored; a values_from value with no legal values is unchecked and not restored; restore/3 judges by type and values alone; restore/4's bad opts are faults with nothing restored
```

```test:controls-options
over generated rows, the filter's options in every mode equal the field's distinct values as legal/2 reads them, and the theme switch's the registry's themes
```

```test:controls-legal-env
render/3 offers the legal: values given, as a set or a list, and a control given none draws loading; render/2 and show/2 read them with the fetch's sources when none is given, as render/3 given them renders; a source that can't answer leaves its control loading and the others offered; a legal: cells/3 can't use is a fault by key
```

```test:controls-kit
each control passes the component kit; on a page every select is native and named by its label, live and socketless, with no tab index of its own
```

```test:controls-stylesheet
the controls' one stylesheet has a rule for every class they emit in every mode, every color a theme property, no url( and no @import, and each control's path is its content's address
```

```test:controls-cost
a filter's render costs a bounded count of reductions an option, live and as a GET form, between 10 options and 1,000
```

### 6.8 The row changes: the add form and the remove control {#components-changes}

**A visitor adds a row through a form whose fields follow the source's schema, and removes one from the row itself** (#453, macaw#446 need 4), each a control of the document changing the visitor's overlay of a source ([13 §3](13-writes.md#writes-overlay)): the form's placement adds to it, `%{on: "add", add: source}`, and the table's removes from it, `%{on: "remove", remove: source}`. The host's policy says whether this viewer may ([13 §3.1](13-writes.md#writes-overlay-policy)).

- **`Macaw.Builtin.AddForm`, `"macaw.add_form"`,** in the package `Macaw.Builtin`, of kind `:control`, `:pure`, with no slots and no default actions. Parameters `label` (text, `"Add a row"`), its legend; `submit` (text, `"Add"`), its button's words; `closed` (text, `"Rows can't be changed here."`), what it says where no row can be added. Its event `"add"` carries the row, each field to its value.
- **Its fields come from the source's schema,** handed by the core in its settings as a control's choices are (§6.7): `"fields"`, the schema's identity fields first and then the rest in name order, each `%{"name", "label", "type", "options", "required", "value", "errors"}`: the field, its label (the schema's, else its name), its type, its declared values for a category that declares them (else `nil`), whether it is an identity field, the text the visitor entered, and its refusals in words; and `"errors"`, the row's own refusals, those at no field. A category with declared values is a native `<select>` with an empty first option; every other field is a text input, so every value the visitor types reaches the server and is judged there, never only in the browser.
- **Refusals at their fields** ([13 §3.2](13-writes.md#writes-overlay-value)): each fault at `[:row, field]` is shown under its field in words with the field's label (`wingspan must be a number`), the host's rule's text as it is; the input is `aria-invalid="true"` and `aria-describedby` its message; a summary first, `role="alert"`, counts them and links each to its field, the row's own refusals in it alone; the text the visitor entered is kept in each input. macaw's words: `:required` "is required"; `{:type, :number}` "must be a number", a time's "must be a date and time", a point's "must be a longitude and latitude", a color's "must be a color", any other type "is not of its type"; `{:not_allowed, _}` "is not one of its values"; `{:duplicate, _}` "is already added"; `:unknown_key` "is not a field of these rows"; a full overlay "At most N changes can be made."; `:forbidden` "These rows can't be changed."; a rule's bad answer "The row couldn't be checked."; any other "was refused".
- **The table's remove control** (§6.1): with an `identity` field and `remove` words, where the viewer may change the rows, each row ends in a `<td class="mw-remove">` holding a `<button>` whose accessible name is the words and the row's identity, `aria-label="Remove Hyacinth"`, its text the words; it emits `remove` with the row's identity as its value, the term `select` carries (§6.1), so `event/3` reads it by the identity field's type. The header gains a `<th scope="col">` naming the column with the words, visually hidden. With no identity, no words, or a viewer the core says may not change the rows (`"changes"`'s `"writable"` `false`), there is no control.
- **The core hands each cell whose actions change a source** `"changes"`, `%{"writable", "form"}`: the policy's `write:` and, socketless with the host's `links:`, the POST form's facts ([13 §3.5](13-writes.md#writes-overlay-post)), else `nil`. A component handed none (a kit's fixture) is writable with no POST form.
- **Markup, three forms by what the mode allows:**
  - **Live** (and `:socketless` without `links:`, inert until the socket connects): the add form is a `<form class="mw-add" phx-submit="mw-submit">` with the event's payload in a hidden `mw` (`Client.event/3`'s) and each field named `mw-row[<field>]`, in a `<fieldset>` under its legend, each field a `<label for>` and its input, and a `<button type="submit">`; `Macaw.State.submit/4` reads it. Each remove button is a `<button type="button">` with the `remove` event's wire (`Client.row_event/2`).
  - **With no socket and the host's links:** the add form is the same fields in a `<form method="post">` to the form's `action`, its `hidden` fields first; the table writes one `<form class="mw-remove-form" id method="post">` after itself holding the hidden fields, and each row's button is a `<button type="submit" form=id name="mw" value=payload>`, so the carried changes are written once.
  - **In `:neutral` and `:print`,** and where the viewer may not change the rows, the add form is a `<p class="mw-add mw-add-note">` of `closed`, and the table has no remove control.
- **Stylesheet:** the add form's own static sheet, `stylesheet/0`, served at `stylesheet_path/0`, its content address; the table's sheet styles the remove control. Every color a theme custom property with the default theme's value as its fallback; no `url(` and no `@import`.
- **Each passes `macaw_component`'s kit,** accessibility included: every input labeled, refusals linked to their inputs and summarized with no color-only cue, native `<form>`, `<input>`, `<select>` and `<button>` elements, keyboard use with no tab index of their own.

```test:changes-declares
the add form is a member of Macaw.Builtin of kind control with its parameters, the event add and no default actions; the table declares remove and its remove parameter
```

```test:changes-add-form
the add form's fields are the schema's, the identity first, a category with values a select and every other a text input; live it is a phx-submit form whose payload names its add event, socketless with links a POST form; refusals show at their fields with the label, aria-invalid and aria-describedby, summarized in an alert linking each, the entered text kept; a viewer who may not write and neutral and print get the closed note with no form
```

```test:changes-remove-control
each row with an identity gets a remove button named by the words and its identity, Remove Hyacinth, whose payload event/3 reads as a remove of that row; none with no words, no identity or a viewer who may not write; socketless with links one POST form follows the table and each row's button submits it with its own payload
```

```test:changes-kit
the add form and a table with remove controls pass the component kit in every mode; on a page every input is labeled and every button named; the add form's stylesheet has a rule for every class it emits, every color a theme property, no url( and no @import
```

### 6.9 The reset control {#components-reset}

**One control takes the page back to where it started** (#453, macaw#446 need 5), with or without a socket. **`Macaw.Builtin.Reset`, `"macaw.reset"`,** in the package `Macaw.Builtin`, of kind `:control`, `:pure`, with no slots and no default actions: parameter `label` (text, `"Start over"`); its event `"press"`, whose placement's action is the reset, `%{on: "press", reset: :view}` or `%{on: "press", reset: :all}` ([03 §1.3](03-state.md#state-reset)).

- **Live,** a `<button type="button" class="mw-reset">` with the event's wire (`Client.event/3`).
- **With no socket and the host's `links:`:** a reset the core hands a POST form (`"changes"`'s `"form"`, a cell with a `reset: :all` action on a surface whose actions change a source, [13 §3.6](13-writes.md#writes-overlay-reset)) is a `<form class="mw-reset-form" method="post">` to its action, its hidden fields first and the event's payload as `mw`, around a `<button type="submit">`; any other is an `<a class="mw-reset" href>` to the page the reset gives (`Client.link/3`), and with neither the button.
- **In `:neutral` and `:print`,** its label in a `<span class="mw-reset">`, with no wire.
- **Stylesheet:** its own static sheet, `stylesheet/0`, at `stylesheet_path/0`; every color a theme custom property, no `url(` and no `@import`. **It passes `macaw_component`'s kit.**

```test:reset-control
the reset control is a member of Macaw.Builtin of kind control; live a button with its press wire, socketless a POST form for reset: all and a link for reset: view, its words alone in print; it passes the component kit and its stylesheet has a rule for every class it emits
```

## 7. The contract and the core {#components-libraries}

<!-- surfex: class architecture -->

The contract names four things the core runs. In each, **`macaw_component` owns the shape a component declares or receives, and `macaw` owns the behavior** (#137), so a component compiles and passes its kit with no core present, and another host (a plain LiveView, a test) can hold it.

| Case | `macaw_component` | `macaw` |
|---|---|---|
| **State** ([macaw_component 01 §1.5](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-state)) | the standard state names and value types a component may declare in `writes`, and the `local` keys' domain types; events as `Macaw.Data.Event`; the `bound/3` transition | state sources and scopes, applying emitted events, parameter and slot bindings, the page DAG ([03](03-state.md)) |
| **Context** ([macaw_component 02 §2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-context)) | the context's fields (mode, measured size and root font size, heading level, instance id, theme, preferences) and the rules for using them ([02 §5](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-rendering)) | computing each instance's context on a page |
| **Containers** (§5) | kind `:container`, its output rules, and rendering the panes it is handed | panes as surfaces, lazy render and DAG compute, nesting depth, the built-in containers |
| **Cell actions** ([06](06-pages.md#pages-actions)) | declared event names, unique within a component ([01 §1.6](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-events)) | mapping a placement's events to actions |

- **A shape the contract owns is never redefined by the core.** The core reads it from `macaw_component`, so a component and the page that holds it agree by construction.
- **A host other than the core supplies the context and holds the value itself,** as [macaw_component 02 §7](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-contained) already requires: the value never knows which host it is in.
- **Nothing in the contract needs a process, a state source or a page.** A proposed addition that does belongs to the core.
