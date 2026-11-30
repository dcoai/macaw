# 06 — Pages, templates and surfaces {#pages}

```
page          the final browser document at one URL
 └ template stack       base template + layers (with masks)
    └ region            a named, landmarked area; holds surfaces in a flow
       └ surface        a reusable composed unit: cells in a grid or a flow
          └ cell        a component placed in the surface
             └ (container cell → surfaces → …, to depth 3)
```

## 1. The page {#pages-page}

The **page** owns what exists once per browser document:
- the title and the one `<h1>`;
- exactly one `main`;
- the template stack;
- the CSP and the host's observation plan (the union of its components' declarations);
- navigation;
- the page view and its record ([08](08-records.md)).

A page document picks a template stack and fills its regions with surfaces:

```yaml
page: "/p/exio"
template: [site, project_toc]
regions:
  main:
    - surface: project_overview
    - surface: project_status
```

### 1.1 The page document {#pages-page-document}

**`Macaw.Page` is a page:** `%Macaw.Page{name, path, title, h1, template, regions, params}`, a pure document value whose value is a term ([00 §4.2](00-overview.md#core-terms)), read from JSON through the kernel's gates as a surface is (§3.1). It holds no process and reads no clock.

| Key | Value | Default |
|---|---|---|
| `name` | the page's name, lower-case words joined by `_`, a name in the kernel's sense; what a `navigate` action names it by (§5) | required |
| `path` | its URL path, a string of `/`-separated segments from the root: each segment a literal (lower-case letters, digits, `_`, `-` and `.`) or `:param`, a **path param** naming one of its `params` (`"/service/:service"`); `"/"` is the root | required |
| `title` | the document's title, a non-empty string | required |
| `h1` | the page's one `<h1>`, a non-empty string | required |
| `template` | its template stack's names, a non-empty list, the base template first and its layers after it, in stacking order (§2): `["site", "project_toc"]` | required |
| `regions` | what it fills, a map of a region's name to a non-empty list of its surfaces in flow order, each `%{surface: name}`, or the name alone | `%{}` |
| `params` | the params it accepts by name, each a parameter (§5, page params) | `%{}` |

- **Building one:** `Macaw.Page.new/1`, of a keyword list or a map with atom keys, answers `{:ok, page}` or `{:error, faults}`, every fault at once by path from the page, in the kernel's order. Names are strings, an atom read as its spelling, and no atom is made.
  - a key it doesn't have is `:unknown_key`, a missing one `:required`, and what isn't a map or keyword list `{[], {:type, :map}}`;
  - a `name` that isn't a name is `{:type, :name}` at `[:name]`, and a `title` or `h1` that isn't a non-empty string `{:type, :string}` at its key;
  - a `path` that isn't a path is `{:type, :path}` at `[:path]`; a path param its `params` don't declare `{:undeclared_param, name}` there, and one named twice `{:duplicate, name}`;
  - a `template` that isn't a non-empty list is `{:type, {:list, :name}}` at `[:template]`, an entry that isn't a name `{:type, :name}` at `[:template, i]`, and a name given twice `{:duplicate, name}` there;
  - `regions` that aren't a map are `{:type, :map}` at `[:regions]`, a region's name that isn't a name `{:type, :name}` at `[:regions, name]`, a fill that isn't a non-empty list `{:type, :list}` there, and an entry that is neither a name nor a map of `surface` `{:type, :entry}` at `[:regions, name, i]`, its `surface` missing `:required` and another key `:unknown_key`;
  - each param's faults at `[:params, name | path]` (§5).
- **The one `<h1>` is the page's.** Its `h1` is required, so a page has one; a missing `h1` is `:required` at `[:h1]`. Every surface on it renders its title at heading level 2 or below ([06 §3.6](#pages-surface-render), `heading_level:` 2 by default), so no other `<h1>` exists.
- **The forms.** `to_map/1` is `%{version: v, page: node}`, the node the page's keys with each fill as a list of `%{surface: name}` and each param as its map, `regions` and `params` written only when not empty; `from_map/2` judges a value as terms, the version first, then the envelope (`page` and no other key), then `new/1`, every fault by path from the document (`[:page, :regions, "main", 0, :surface]`). `to_json/1` writes `{"$version": v, "page": {…}}` through macaw_layers' JSON adapter, `regions` and `params` as name maps, and `from_json/2` reads it through every gate (`limits:`, `vocabulary:`) then `new/1`. A param's `type` is the document's own word, and its default and values the terms they are: a time as `$time`, an atom as `$atom`, a point as `$point`. A page written by `to_map/1` reads back equal through `from_map/2`, and one written by `to_json/1` through `from_json/2`.
- **The version line** starts at 1 (`current/0`), with no migration step yet.

```test:page-new
a page builds from its keys with regions and params defaulted, a fill given as names or maps; a missing or bad name, path, title, h1, template and regions, a path param the params don't declare or given twice, a template name given twice and a bad fill entry are faults at once by path; no atom is made from a name
```

```test:page-forms
a page written to its map and JSON forms reads back equal through every gate, its params' defaults and values the terms they are; a document of a newer version, past a limit or with an unknown key is refused by the gate that catches it; every fault either reader gives is by path from the document
```

### 1.2 Validating a page {#pages-page-validate}

**`Macaw.Page.validate/3`,** of a page, the host's registry ([12 §1.1](12-registry.md#registry-host)) and an `env`, is the page's static pass, as `Macaw.Surface.validate/3` is a surface's: no I/O but the sources' `describe`, and no viewer. It answers `{:ok, %Macaw.Page.Validated{}}` or `{:error, faults}`, every fault at once by path from the page. Its `env` is a keyword list:
- `surfaces:`, the surfaces its regions may name, a map of name to `%Macaw.Surface{}`, required;
- `sources:`, the host's sources as `Macaw.Surface.validate/3` takes them, required;
- `pages:`, the pages its `navigate` actions may name, a map of name to `%Macaw.Page{}` (§5), `%{}` by default.

An `env` that isn't a keyword list is `{[], {:type, :keyword}}`; `surfaces:` or `sources:` missing `{[key], :required}`, and one that isn't a map `{[key], {:type, :map}}`; an unknown key `:unknown_key`. With a bad `env`, nothing of the page is judged.

**What it checks, every check run on what it needs:**
- **The stack:** the page's `template` names stacked by `Macaw.Template.stack/2` of the names and the registry (§2), which answers the template and its layers validated whole, or every fault naming the layer at fault. Its faults are at `[:template | path]`, as it gives them.
- **The fills,** against the stacked regions: a region the stack doesn't have is `{:unknown_region, name}` at `[:regions, name]`, and one it doesn't declare `fillable` `{:not_fillable, name}` there (§2: a page's own last layer fills only fillable regions).
- **Its `main` filled:** a page that fills no `main` region is `:main_required` at `[:regions]`. The stack has exactly one `main` (§2.6), so a second is the stack's fault, named by the layer at fault under `[:template | path]`.
- **Every surface known:** a name `surfaces:` doesn't hold is `{:unknown_surface, name}` at `[:regions, region, i, :surface]`, and an entry that isn't a `%Macaw.Surface{}` `{:bad_surface, name}` there, never echoing it. A surface named twice on the page is `{:duplicate, name}` at the later entry, regions in name order: its cells' instance ids are the surface's (§3.6), so one page holds each surface once.
- **Every surface valid:** each known surface's `Macaw.Surface.validate/4` faults with the registry, `sources:` and its region's placement (`Macaw.Template.placement/2`, §2.6), so a cell naming no kind takes its region's, at `[:regions, region, i | path]` (`[:regions, "main", 0, :cells, "latency", :component]`), so a runtime mounting the page reads a surface's faults where the page holds it ([macaw_live 01 §8](https://github.com/dcoai/macaw_live/blob/main/spec/01-processes.md#live-proc-page)).
- **Its params** are judged when it is built (§5); validation adds what needs its surfaces: each state that reads a param (§5, `initial: {:param, name}`) and each `navigate` action's target and params (§5).

**`%Macaw.Page.Validated{page, stack, regions, plan, targets, navigations}`** holds the page, the stacked template (`%Macaw.Template.Stacked{}`), each filled region's validated surfaces in flow order (`%{region => [%Macaw.Surface.Validated{}]}`), the pages its actions navigate to by name, the page itself among them, each cell's `navigate` actions by its instance id (§5), and its **plan**, the union of its components' declarations:
- **`plan.observes`,** every observation its components can emit ([10 §5](10-web.md#web-observation)), each once, in order: what a host may enable per page, and what its disclosure is generated from;
- **`plan.stylesheets`,** every stylesheet path its surfaces' layouts and its components serve from `'self'`, each once, in order: what its CSP's `style-src 'self'` must serve ([10 §1](10-web.md#web-csp));
- **`plan.proxy_routes`,** every route its components proxy media through ([10 §1.1](10-web.md#web-csp)).

How an observation reaches the host, and the policy header itself, are the web's (#167); the page gives the plans.

```test:page-validate
a page of a stack and known surfaces validates, each region's surfaces validated in flow order and its plan the union of its components' observations, stylesheets and proxy routes; a bad env is a fault by key with nothing judged
```

```test:page-validate-faults
two mains, no main, a missing h1, an unknown surface, a surface named twice, an unknown or unfillable region and a surface's own faults are faults at their paths from the page, all at once
```

### 1.3 The page explained {#pages-page-explain}

**`Macaw.Page.explain/2`,** of a page and an `env`, answers the page document shown whole, as readable data, so a host can show a visitor the declaration that makes a page (#449): `{:ok, explained}` or `{:error, faults}`, every fault at once. It reads no source and validates nothing: it shows what the documents say, and names what the host supplies.

**`explained`** is the page's map form (`to_map/1`, §1.1), `%{version, page}`, with two keys beside it:
- **`surfaces`,** every surface the page holds, by name, each in its own map form (`Macaw.Surface.to_map/1`, §3.1): its cells, state, actions and controls. Its regions are read in name order, each fill in flow order, and each surface followed depth first by its container cells' panes ([05 §5.1](05-components.md#components-containers)), to the containers' depth; a surface named twice is held once.
- **`host`,** what the host supplies, **each part named and marked `host: true`**, with `given` whether this `env` gives it:
  - `sources`, each source the documents bind or the `env` gives, by name, `bound` the paths in `explained` that bind it, in order: a cell's slot or shorthand `source`, a state's `values_from` and a page param's `values_from`. A source bound and not given is shown so, and one given and bound nowhere has `bound: []`;
  - `values`, each value a state's `{:host, key}` initial reads ([03 §1.1](03-state.md#state-declare)), by key, with `given` and `bound` as a source's;
  - `registry`, the host's registry ([12 §1.1](12-registry.md#registry-host));
  - `auth`, the viewer the host's auth answers, `given` when the `env` gives one that isn't `nil`, the anonymous viewer;
  - `callbacks`, each host callback a render calls, by name: `"links.to"`, a socketless render's href function ([03 §3.3](03-state.md#state-persistence-links)), and `"manager"`, a source manager's reader (§3.5).

**Only names are read of the host's parts.** A source's configuration and credentials, the registry's packages, the viewer, a callback and a host value never appear in `explained` ([macaw_data 01 §7](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-credentials)): a page names a source, and the host maps the name to its configuration. **Without its `host` key it rebuilds the page:** `from_map/2` of `%{version, page}` answers the page, and `Macaw.Surface.from_map/2` of each of `surfaces` the surface, equal to the ones explained.

Its `env` is a keyword list: `surfaces:`, as `validate/3` takes it, required; `sources:`, the host's sources by name as `validate/3` takes them, and `host:`, the host's values by key as `Macaw.State.new/2` takes them; `registry:`, `viewer:`, `manager:` and `links:` as `Macaw.Surface.show/2` takes them; each but `surfaces:` optional. **Its faults:** an `env` that isn't a keyword list is `{[], {:type, :keyword}}`, a key it doesn't take `{[key], :unknown_key}`, one given twice `{[key], :duplicate}`, `surfaces:` missing `{[:surfaces], :required}`, a `surfaces:`, `sources:` or `host:` that isn't a map `{[key], {:type, :map}}`, a `sources:` or `host:` with a key that is no name `{[key], {:type, :names}}`, never echoing it, a `registry:` that isn't one `{[:registry], {:type, :registry}}`, and the `manager:` and `links:` faults `show/2` gives (§3.7); with a bad `env`, nothing of the page is read. Then a surface the page names that `surfaces:` doesn't hold is `{:unknown_surface, name}` at its `:surface` (`[:regions, region, i, :surface]`, a pane's `[…, :cells, cell, :panes, j, :surface]`), and one that isn't a `%Macaw.Surface{}` `{:bad_surface, name}` there, never echoing it.

```test:page-explain
a page and its surfaces, panes among them, explained and stripped of the host key, rebuild through from_map/2 equal to the page and each surface, over generated pages; a bad env is a fault by key with nothing read, and a surface the page names but the env doesn't hold is a fault at its path
```

```test:page-explain-host
each source a document binds or the host gives, each host value key, the registry, auth and each callback is named and marked host: true with whether it is given and where it is bound; no source's configuration, credential, viewer, callback or host value appears in the explained document, over generated configs
```

### 1.4 The page's data flow described {#pages-page-describe}

**`Macaw.Page.Graph.describe/1`,** of a page's graph ([03 §6.2](03-state.md#state-dag-graph)), or of a `%Macaw.Page.Validated{}` its `graph`, answers how data flows through the page as plain nodes and edges, so a host can show a visitor a diagram of it, drawn by a library this one doesn't depend on (macaw_frame's `diagrams.page_flow`, #451): `{:ok, %{nodes, edges}}`, plain maps of strings, atoms and integers. It is read from the graph's own nodes, ranks and edges, never from the surfaces again, and anything that isn't a graph is `{:error, [{[], {:type, :graph}}]}`.

- **Its nodes,** each `%{id, kind, label, surface, rank}`: every node of the graph and every cell a binding ends at, but a standard state (`window`, `selection`, [03 §1.2](03-state.md#state-standard)) no binding reads, which every surface holds.
  - `kind`: `:source`, a host source (the graph's feed); `:derived`, a derived source; `:state`, a state the controls change; `:export`; and `:cell`, a cell that shows what it reads;
  - `id`, unique on the page: its kind and its name, `"source:<name>"`, `"derived:<name>"`, `"state:<surface>.<name>"`, `"export:<surface>.<name>"` and `"cell:<surface>.<cell>"`;
  - `label`, its name, `"<surface>.<name>"` for a surface's own;
  - `surface`, its surface's name, `nil` for a source and a derived source;
  - `rank`, its rank in the graph, and a cell's one more than its greatest input's.

  They are in rank order, then as the graph orders its nodes, cells among them.
- **Its edges,** each `%{source, target, kind, label}`, one per binding of the graph, in its order: `source` and `target` its two ends' ids, `kind` the binding's (`:export`, `:mirror`, `:input`, `:slot`, `:request`, `:param`, `:window`, `:selection`), and `label` that kind's word and what it binds: `"slot rows"`, `"request rows.service"`, `"param sort"`, `"input 0"`, `"window rows"`, `"export"`, `"mirror"` and `"selection"`.
- **It costs the graph's size:** one pass over its nodes and its edges, the order sorted once, so a page twice the size costs about twice as much.

```test:page-describe
over generated pages, describe/1 answers one node per graph node, the unread standard states left out, and per cell a binding ends at, each with its kind, id, label, surface and rank, and one edge per graph edge between those ids with its kind and label; a validated page describes as its graph; anything else is a type fault
```

```test:page-describe-change
a page given another cell bound to a state, or another export, describes with exactly that cell and its own per-cell states, or that export, and their bindings added, and with nothing else changed
```

```test:page-describe-cost
describing a page of 50 surfaces costs, per node and edge, within a bound of what a page of 5 surfaces costs
```

## 2. Templates and layers {#pages-templates}

A **template** is a registered, named arrangement of regions, with its options declared as parameters ([05](05-components.md#components-parameters)), a landmark role per region and, per region, a default collapse behavior and a breakpoint. **Layers** stack on it, through macaw_layers' fragment kernel ([macaw_layers 02](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md#documents-fragments)), never a second stacker:

```elixir
defmodule MyApp.Site do
  use Macaw.Template

  template :site do
    region :header,  role: :banner
    region :sidebar, role: :navigation, label: "Site", persistent: true, fillable: true,
                     collapse: :drawer, content: [surface: :site_menu]
    region :main,    role: :main, fillable: true
    region :footer,  role: :contentinfo
    param :sidebar, values: [:shown, :collapsed, :hidden], default: :shown
  end
end

defmodule MyApp.FullWidth do
  use Macaw.Template
  layer :full_width, on: :site, do: hide(:sidebar)
end

defmodule MyApp.ProjectToc do
  use Macaw.Template

  layer :project_toc, on: :site do
    mask [:regions, :sidebar, :content]
    fill :sidebar, surface: :table_of_contents
  end
end
```

**One stack per page** replaces nested page and site templates: a page names its stack, `template: [site, project_toc]`, and fills the regions it may (§1). (macaw_compose#8, question 2.)

### 2.1 Regions {#pages-region}

**A template's regions are `%Macaw.Region{}`s** (§4), the struct holding, beside its `name` and `persistent` (§4's, their meaning and judgment unchanged), the keys a template gives it:

| Key | Value | Default |
|---|---|---|
| `role` | its landmark role, one of `Macaw.Region.roles/0`: `:banner`, `:navigation`, `:main`, `:complementary`, `:contentinfo`, `:search`, `:form`, `:region`; an atom or its spelling, no atom made | `:region` |
| `label` | its accessible name, a non-empty string, or `nil` | `nil` |
| `fillable` | whether a page's own layer may fill it (§2.5) | `false` |
| `hidden` | whether the page leaves it out, a layer's `hide` | `false` |
| `collapse` | what it does on a narrow screen, one of `Macaw.Region.collapses/0`: `:stack` (it takes its place in reading order, one column), `:drawer` (it closes behind a control), `:hide` or `:none` (it keeps its place) | `:stack` |
| `breakpoint` | the width below which it collapses, one of `Macaw.Region.breakpoints/0`: `:sm`, `:md`, `:lg`, `:xl` | `:md` |
| `content` | its default content, the surfaces it holds in a flow, by name, in order: a list whose entries are surface names, `{:surface, name}` (so `[surface: :site_menu]`) or `%{surface: name}`, each held as its string | `[]` |
| `classes` | its own classes beside the library's, a list of class names, each **CSP-safe** by its grammar (`Macaw.Region.class?/1`): lower-case letters, digits, `-` and `_`, starting with a letter, never the library's prefix `mw-` | `[]` |
| `kinds` | the kinds a cell placed in it may take (§2.6), a non-empty list of `Macaw.Component.kinds/0`; `nil` says its role decides | `nil` |

- **Building one:** `Macaw.Region.new/1`, as §4 says, judges every key at once: a `role`, `collapse`, `breakpoint` or kind outside its set is `{:enum, set}` at its path (`[:kinds, i]` for a kind); a `label` that isn't a non-empty string or `nil` is `{:type, :label}`; `fillable` and `hidden` take booleans (`{:type, :boolean}`); `content` that isn't a list is `{:type, :content}`, an entry that is none of its forms `{:type, :surface}` at `[:content, i]`; `classes` that isn't a list is `{:type, :classes}`, an entry that isn't a CSP-safe class `{:type, :class}` at `[:classes, i]`; `kinds` that isn't a non-empty list `{:type, :kinds}`.
- **`Macaw.Region.node/1`** writes every key that isn't its default, and `new/1` of it is the region again.
- **`Macaw.Region.classes/1`** of a region is its element's classes: `"mw-region mw-region-<name> mw-collapse-<collapse> mw-below-<breakpoint>"`, then its own, in order. Placement and collapse are by classes only, never inline style ([10 §1](10-web.md#web-csp)).

```test:region-keys
a region builds with a template's keys defaulted, reads a role, a collapse, a breakpoint and kinds from an atom or its spelling and content from each of its forms, round-trips through node/1 and new/1, and refuses every bad key at once by path, an unsafe class among them; its classes are the library's then its own
```

### 2.2 The template {#pages-template}

**`Macaw.Template` is a template:** `%Macaw.Template{name, regions, order, layout, params, print}`, built by `Macaw.Template.new/1` from a keyword list or a map with atom keys.

| Key | Value | Default |
|---|---|---|
| `name` | its name, lower-case words joined by `_`, as a surface's is; an atom read as its spelling | required |
| `regions` | its regions, a non-empty list, each a region's keys or a `%Macaw.Region{}`; held as a map by name, the list's order its `order` | required |
| `layout` | where its regions sit on the screen: `:stack`, one column in their order, or `{:areas, template: rows}`, the areas layout's template ([§3.3](#pages-areas)) naming regions | `:stack` |
| `params` | its options, a map or keyword list of name to parameter, each as `Macaw.Data.Parameter.check/1` judges one, `type` defaulting to `:category` | `%{}` |
| `print` | the name of its own print layer (§2.7), a layer on it, or `nil` for the automatic one | `nil` |

- **Its faults,** every one at once by path from the template: `:required` and `{:type, :name}` at `[:name]`; `regions` that isn't a non-empty list `{:type, :regions}`, a region's faults at `[:regions, i | path]` and a name given twice `{:duplicate, name}` at `[:regions, i, :name]`; a layout that is neither `{:type, :layout}` at `[:layout]`, and an areas template's faults as the areas layout gives them (`[:layout, :options, :template | path]`); a param's faults at `[:params, name | path]`; a `print` that isn't a name `{:type, :name}`; another key `:unknown_key`. What isn't a map or keyword list is `{[], {:type, :map}}`. Names are strings, matched by spelling.
- **A template is written in code,** `use Macaw.Template` and `template name do … end`, whose `region name, keys`, `param name, keys`, `layout value` and `print name` declare it; the module's `__template__/0` answers the keys `new/1` takes. Whether they make a template is judged when the host's registry is built (§2.4).
- How its regions and areas agree, and every other rule of the arrangement, is judged on the stack (§2.6): a template alone is a stack of one.

```test:template-new
a template builds from its regions in order with its layout, params and print defaulted, a param's type defaulting to category; a missing or bad name, no regions, a bad region, a name given twice, a bad layout or areas template, a bad param and an unknown key are faults at once by path; the DSL's __template__/0 builds the template written out
```

### 2.3 Layers {#pages-layers}

**`Macaw.Template.Layer` is a layer:** `%Macaw.Template.Layer{name, on, regions, order, layout, params, disclosures, mask}`, built by `Macaw.Template.Layer.new/1`, a fragment of a template: only what it gives is held.

| Key | Value | Default |
|---|---|---|
| `name` | its name, as a template's | required |
| `on` | the name of the template it stacks on | required |
| `regions` | what it changes of each region, by name: a map or keyword list of a region's keys (§2.1), but its `name`; a region it names the template lacks is added | `%{}` |
| `order` | the regions' order restated, a list of names; a layer adding a region restates it | `nil`, the one below |
| `layout` | the layout restated, as a template's | `nil` |
| `params` | values of the template's params, by name | `%{}` |
| `disclosures` | `:open`, so the page's disclosures render open, or `:default` | `nil` |
| `mask` | the paths it drops from below (§2.4), a list, or `:all` | `[]` |

- **A mask's path** is one of `[:regions]`, `[:regions, region]`, `[:regions, region, key]`, `[:params]`, `[:params, param]`, `[:order]`, `[:layout]` or `[:disclosures]`, a name an atom or a string read as its spelling; any other is `{:type, :mask}` at `[:mask, i]`, and a mask that is neither a list nor `:all` `{:type, :mask}` at `[:mask]`.
- **Its faults,** at once by path: `name` and `on` `:required` or `{:type, :name}`; a region's key faults at `[:regions, region, key]` as `Macaw.Region.new/1` judges them, its `name` `:unknown_key`; a region name that isn't one `{:type, :name}` at `[:regions, region]`; an `order` that isn't a list of names `{:type, :order}`; a layout as a template's; a param name that isn't one `{:type, :name}` at `[:params, param]`; `disclosures` `{:enum, [:default, :open]}`; another key `:unknown_key`.
- **A layer is written in code** too, `layer name, on: template do … end`, whose operations are `hide(region)`, `show(region)`, `fill(region, content)`, `region(region, keys)`, `set(param, value)`, `order(names)`, `layout(value)`, `open_disclosures()` and `mask(path)`; the module's `__layer__/0` answers the keys `new/1` takes.

```test:layer-new
a layer builds from its name and template with everything else absent, each DSL operation giving the keys written out; region keys are judged as a region's, a mask's paths read names by spelling, and every bad key is a fault at once by path
```

### 2.4 Registered templates and layers, and the stack {#pages-stacking}

**Templates and layers are members of packages** ([12 §1.1](12-registry.md#registry-host)): `Macaw.Registry.new/2` builds each member whose module answers `__template__/0` or `__layer__/0`, and `Macaw.Registry.template/2` and `layer/2` look them up by spelling.

**`Macaw.Template.stack(names, registry)`** stacks a page's template stack: `names` a non-empty list, the template first and then its layers, lowest first, each a string or an atom read as its spelling. It answers `{:ok, %Macaw.Template.Stacked{}}`, the template with its layers applied and **validated whole** (§2.6), or `{:error, faults}`, every fault at once, **each naming the layer at fault**: its path starts with the layer's name (the template's for the template), then the path in the stacked template (`["project_toc", :regions, "sidebar", :content]`). This is the seam with the page (§1): a page stores its stack's names and calls `stack/2`, and `stack/3` adds the page's own layer and print (§2.5, §2.7).

- **The names first,** at `[:names, i]`: a first name no template has is `{:unknown_template, name}`, a later one no layer has `{:unknown_layer, name}`, a layer on another template `{:not_on, template}`, a layer named twice `{:duplicate, name}`; `names` that isn't a non-empty list is `{[:names], {:type, :names}}`, and a registry that isn't one `{[:registry], {:type, :registry}}`. Nothing is stacked past them.
- **The stack is macaw_layers' cascade** (`Macaw.Layers.Fragment.stack/2`), the template as the lowest layer and each layer above, by the template's fragment type's merge rules:
  - regions: `:deep` by name, so a layer changes one region's keys and leaves the rest;
  - a region's content: `:override`, the higher list whole;
  - params: `:override`, by name;
  - responsive rules and collapse: a region's `collapse` and `breakpoint` merge by key within its region, so a layer can override one region's collapse;
  - `order`, `layout` and `disclosures`: `:override`.
- **Masks drop keys from below.** A layer's mask is applied (`Macaw.Layers.Use.mask/2`) to every layer below it before it stacks, so the masked keys are absent and the layer's own value, or none, is what stands. A masked override is intended, so it raises no fault.
- **A collision is two layers setting one leaf.** Where a layer sets a value a lower layer (not the template) set to another, unmasked, it is `{:collision, lower}` at the higher layer's path, a fault. Where the higher value is the template's own, the higher layer silently undoes the lower one: `{:undoes, lower}` at its path, a **warning**, held in the stacked value's `warnings`, never a fault. Overriding the template is what a layer is for, and is neither.
- **The result is judged:** each region by `Macaw.Region.new/1`, the order naming each region once (`{:unknown_region, name}` and `{:duplicate, name}` at `[:order, i]`, `{:missing, name}` at `[:order]`), and the params by `Macaw.Data.Parameter.validate/2` against the template's (at `[:params, name]`), each fault named by the highest layer that set something at or under its path, or masked it, and the template where none did.

`%Macaw.Template.Stacked{template, layers, regions, order, layout, params, disclosures, own, print, warnings}` holds the template's name, the layers' names in order, the regions by name as `%Macaw.Region{}`s, their DOM order, the layout (`:stack` or `{:areas, options}`), the params with defaults filled, the disclosures (`:default` or `:open`), whether the page's own layer and print are stacked, and the warnings.

**`Macaw.Template.explain(stacked)`** is the stack's provenance: `%{leaves: leaves, masks: masks}`, `leaves` `Macaw.Layers.Fragment.explain/2`'s entries over the masked layers (each leaf's `path`, `value`, the `layer` that set it and the layers it `overrode`), and `masks` one entry per mask path of each layer, `%{layer:, path:, dropped:}`, the layers below whose value at the path it dropped, lowest first. **So `explain` names the mask** that let a value through.

```test:stack-merge-rules
over generated templates and layers, stacking follows each merge rule: regions deep by name, a region's content and the params overridden whole by the higher layer, a region's collapse overridden alone; the stacked regions are each Region.new/1's, and explain's leaves are the stacked values with the layer that set each
```

```test:stack-masks
a mask drops a lower layer's value so the higher one stands or none does, raises no collision, and explain names the masking layer and the layers it dropped
```

```test:stack-collisions
two layers setting one leaf to different values is a collision at the higher layer, unless masked; a layer setting the template's value back is an undo warning, not a fault; overriding the template is neither
```

```test:stack-names
an unknown template or layer, a layer on another template, a layer given twice, names that aren't a list and a registry that isn't one are faults by position; a result that fails, a bad region value, a bad param or an order missing an added region, names the layer at fault
```

### 2.5 The page's own layer {#pages-own-layer}

**A page's own last layer** may only set declared params and fill regions declared fillable: `Macaw.Template.stack(names, registry, own: own)` stacks `own`, a map or keyword list of `params:` (values by name) and `regions:` (each region's `content:` only), above the registered layers. Registered layers, authored with the template and tested, may be stacked by any page; a page's own layer is the page's, so its rights are narrow:
- a key other than `params` and `regions` is `{[:own, key], :not_allowed}`;
- a region not declared fillable in the stack below, or not there, is `{[:own, :regions, region], :not_fillable}`, and a region key other than `content` `{[:own, :regions, region, key], :not_allowed}`;
- a param the template doesn't declare is `{[:own, :params, param], :unknown_param}`, and an illegal value `Parameter.validate/2`'s fault there.

It is the page's last word: what it sets overrides the layers below it as a mask would, so it never collides. Its faults, and the stack's faults it causes, name it `:own`. `stack/3`'s other options: `print:` (§2.7); another is `{[:opts, key], :unknown_key}`, a `print:` that isn't a boolean `{[:opts, :print], {:type, :boolean}}`, and options that aren't a keyword list `{[:opts], {:type, :keyword}}`.

```test:stack-own-layer
a page's own layer sets declared params and fills fillable regions, over a registered layer's fill with no collision, explain naming it :own; another key, a region not fillable or not there, a region key but content, an undeclared param and an illegal value are faults under :own; stack/3 refuses unknown options and a print that isn't a boolean
```

### 2.6 The stack validated whole {#pages-stack-validate}

**The stacked result is validated as a whole,** never layer by layer, by `stack/2` and `stack/3` before they answer. It must have:
- **exactly one `main`:** none is `{[:regions], :no_main}`, and each after the first in DOM order `{:duplicate_landmark, :main, first}` at `[:regions, region, :role]`; a hidden `main` is `{[:regions, region, :hidden], :hidden_main}`;
- **a landmark per region role:** a `banner` or `contentinfo` after the first is `{:duplicate_landmark, role, first}` at its role; a `navigation` or `region` with no label is `{:label_required, role}` at `[:regions, region, :label]`; two regions of one role with one label (or none) are `{:duplicate_label, role, first}` at the later's label;
- **DOM order equal to visual order:** with an areas layout, every area a region (`{:unknown_region, area}` at `[:layout, :options, :template]`), every region an area (`{:no_area, region}` at `[:regions, region]`), and the regions' order the areas' reading order, or `{:visual_order, visual}` at `[:order]`;
- **CSP-safe classes:** every region's own classes are CSP-safe (§2.1), and nothing is placed by inline style;
- **every kind placed where it is allowed** (below).

A failing stack fails validation, every fault naming the layer at fault as §2.4 says: a fault at a region's role, label or classes is the layer that set it, a missing `main` the highest layer that changed or masked a region, and an order the highest layer that set the order or the layout. A mask can redesign a page but never bypasses validation.

```test:stack-whole
two mains name the layer that set the second's role, no main the layer that masked it, a hidden main the layer that hid it; a second banner, a nav or region with no label, two regions of one role and label, a label masked away and an unsafe class are each faults naming their layer; a template alone that fails names itself
```

```test:stack-visual-order
under an areas layout, a layer restating the order or the layout so DOM order differs from visual order is named at the order, both restated together agree; an area no region has and a region no area holds are faults naming their layer
```

**Which kind a cell takes** is its placement's (moved from [05 §2](05-components.md#components-kinds)). A cell names its `kind`, or, with none named, takes:
- `:container` for a cell with panes, wherever it sits;
- `:navigation` in a region whose role is navigation;
- `:content` for a cell of a container's pane ([05 §5.1](05-components.md#components-panes));
- `:content` elsewhere, and on a surface validated on its own.

The region allows the kinds its `kinds` lists, or by its role: `[:navigation, :control]` in a navigation region, every kind elsewhere. **`Macaw.Template.placement/2`**, of a stacked template and a region's name, answers `{:ok, [kind: kind, kinds: kinds]}`, the kind a cell in the region takes and the kinds it allows, or `{:error, [{[:region], {:unknown_region, name}}]}`; **`Macaw.Surface.validate/4`** takes them as its options, so a page validates each surface it places in a region with the region's placement: a cell with no kind takes `kind:`, and validation checks both that the component offers the kind (`{:kind_not_offered, kind, kinds}`) and that the region allows it (`{:kind_not_allowed, kind, kinds}` at `[:cells, name, :kind]`). A container passes its panes their placement the same way, `[kind: :content, kinds: kinds]` with the kinds its own place allows ([05 §5.1](05-components.md#components-panes)). A region's default content is surface names, so its cells are judged where the page has the surfaces, by this rule.

```test:stack-kinds
placement/2 answers a navigation region's kind and kinds and a main's, and an unknown region is a fault; a cell naming no kind takes the region's, validate/4 refusing a kind the component doesn't offer and one the region doesn't allow, and validate/3 is the unplaced placement; bad placement options are faults by key
```

### 2.7 Print {#pages-print}

**Print is an automatic layer,** stacked last by the print mode and for output: `stack(names, registry, print: true)` stacks it above every layer and the page's own. It hides every region but `main` and opens disclosures (`disclosures: :open`). A template may declare its own `print:` layer (§2.2) in its place, a layer on it, which is stacked instead. Print is the stack's last word, so it never collides; its faults name it `:print`, or the declared layer by its name, and the result is validated whole like any stack, so a print layer that hides `main` fails.

```test:stack-print
print hides every region but main and opens disclosures, above the page's own layer; a template's own print layer stands in its place, and one that hides main fails naming it; print: false stacks none
```

## 3. Regions and surfaces {#pages-regions}

- **A region holds surfaces in a flow** (§2.1): its `content` is the surfaces' names in order, which a page fills, each surface rendered whole, one after another, in DOM and visual order. A surface lays out its cells by its layout (§3.3): a **flow** (sections, for prose), a **stack** or a **grid** of 12 columns (or 6 or 24), metresis's and visualize's grid. (visualize.md C4; metresis.md C4.)
- **A surface is reusable:** the same surface can appear on several pages, in a tab or in a drawer.
- **A cell's settings are inline or referenced** ([07 §1.2](07-documents.md#documents-settings-stack)): a preset named by its cell's `preset` (§3.2), with the cell's own settings stacked over it.
- **Its title** takes the next heading level from context ([10](10-web.md#web-a11y)).

`macaw` holds **surfaces**, with the grid, stack, flow and areas layouts, validated and rendered complete without a socket (§3.1–§3.6, #154). Regions are a template's (§2.1), placed by its layout and filled by a page; a cell's settings stack over a preset ([07 §1.2](07-documents.md#documents-settings-stack)), and the live runtime is `macaw_live`'s.

### 3.1 The surface document {#pages-surface-document}

**`Macaw.Surface` is a surface:** `%Macaw.Surface{name, title, layout, cells}`, a document whose value is a term ([00 §4.2](00-overview.md#core-terms)), read from JSON through the kernel's gates ([macaw_layers 01 §5](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-gates)) and stacked as a fragment ([macaw_layers 02](https://github.com/dcoai/macaw_layers/blob/main/spec/02-fragments.md#fragments-types)).

| Key | Value | Default |
|---|---|---|
| `name` | the surface's name: lower-case words joined by `_`, a name in the kernel's sense ([macaw_layers 01 §1](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-names)), unique where it is stored; it prefixes its cells' instance ids (§3.6) | required |
| `title` | a non-empty string, its heading; `nil` for a surface without one | `nil` |
| `layout` | the layout its cells are placed by (§3.3): a name, or `{name, options}`; `:grid` is the 12-column grid, `{:grid, columns: 24}` one of 24, `{:stack, order: [...]}` one column, `{:flow, order: [...]}` sections for prose, and `{:areas, template: [...]}` named regions. Built in, a name's options and its cells' places are judged here; one only the host's registry knows is held as given and judged by `validate/3` | `:grid` |
| `cells` | the cells by name (§3.2), a map, at least one; given as a list, each cell's name is its `name` or derived, and the list's order is kept (§3.2) | required |
| `state` | its state sources by name, a map, each `%Macaw.State.Source{}` ([03 §1.1](03-state.md#state-declare)); written only when not empty, so a surface without state is the value it always was | `%{}` |
| `links` | which identity fields are one identity, a map of a field to its canonical name ([03 §7](03-state.md#state-links)); written only when not empty | `%{}` |
| `colors` | the design's colors for particular fields' values, `%{field => %{value => color}}`, each color a color value ([03 §1.1](03-state.md#state-declare)), never a string (below); written only when not empty | `%{}` |

- **Building one:** `Macaw.Surface.new/1` from a keyword list or a map with atom keys answers `{:ok, surface}` or `{:error, faults}`, every fault at once by path from the surface, as the kernel orders them ([macaw_layers 01 §3](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-faults)). A key it doesn't have is `:unknown_key`; a missing one `:required`. Names in it are strings; an atom is read as its spelling, and no atom is made.
- **The value** is `%{version: v, surface: node}` (`to_map/1`), the node the surface's keys with each cell as its map, every name a string and every setting and param the term it is. `from_map/1` judges a value as terms: the version first, so nothing of a newer document is judged, then the envelope (`surface` and no other key), then `new/1`, whose faults it puts under `:surface`: **every fault a reader gives is by path from the document it was given** (`[:surface, :cells, "a", :kind]`), where `new/1`'s are from the surface (`[:cells, "a", :kind]`). No form is written or read on the way, so a value JSON can't hold reads back as the term it is, and no limit applies.
- **The JSON form** is `{"$version": v, "surface": {…}}`, an adapter at the edge (`to_json/1`, `from_json/2`), written and read by macaw_layers' JSON adapter ([macaw_layers 01 §6](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-forms)):
  - the cells, the slots, a slot's `fields`, and the settings and params at every depth are **name maps**: their keys are names, strings written as they are (the surface's `name_map?/1` answer to the JSON adapter), so a name spelled like a document key (`title`) is never read as one;
  - a value JSON has no word for is tagged: an atom as `$atom`, a UTC time as `$time`, a color by the colors' own tags (`$rgb`, `$color`, `$ramp`, …, [macaw_layers 04 §1.6](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md#themes-color-adapters)), a `{longitude, latitude}` point as `{"$point": [lon, lat]}`, a layout with options as `{"$layout": [name, options]}` (`{"$layout": ["grid", {"columns": 24}]}`, the options a node of the surface's keys), a binding to state as `{"$state": name}`, a host's initial value as `{"$host": key}` and an action's event path as `{"$event": path}` ([03 §1.1](03-state.md#state-declare), [§1.3](03-state.md#state-actions), [§1.4](03-state.md#state-bindings)), each tag listed in the surface's tag table;
  - **what JSON can't hold is refused there, at its path:** another term (a tuple, a PID) is `{:type, :term}`, and a map key in a setting or param that isn't a string `{:type, :name}`. The surface itself is valid; only this form of it fails;
  - `from_json/2` reads through every gate (the bytes, the scan, the version, the migration, the limits, `limits:`), then the value, judged, then `new/1`, every fault by path from the document as `from_map/1` gives them. **No atom is made from a document:** an atom a setting or param spells reads back only when it is the document's own word or in `vocabulary: %{atoms: [...]}`, else it is `{:unknown_atom, spelling}` at its path ([macaw_layers 01 §3](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-faults)), naming the spelling the reader wasn't given. A kind spelled as a string that isn't one of the kinds is `{:unknown_kind, spelling}`, from `new/1`.

- **A URL in a document is the host's to allow** (#244). A setting or a param may hold a URL, a `%Macaw.Layers.Url{}` written `{"$url": "…"}` in JSON, as a link or an image will. A document comes from elsewhere, so both readers hold every URL it holds to the host's `urls:` (a `Macaw.Layers.Url.Policy`, [macaw_layers 01 §8.3](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-url-policy)). Without one, it's the empty policy, which allows none. A URL the policy refuses is `{path, {:url, reason}}` at its path from the document, never quoting the URL. `from_json/2` checks once the value is judged, and `from_map/2` at the same point, after the envelope and before `new/1`, so **the two readers answer one document alike**, open or closed. A `urls:` that isn't a policy is `{:type, :url_policy}` at `[:urls]`, judged before the document. `from_map/1` is the closed policy. `new/1` takes attrs from the host's own code and holds no policy.

  A surface written by `to_map/1` reads back equal through `from_map/1`, and one written by `to_json/1` through `from_json/2` given the atoms its settings spell.
- **The version line** starts at 1 (`current/0`), with no migration step yet.
- **As a fragment type,** `cells`, `state` and `links` are each a `:union` by name and every other key an `:override`, so a layer stacked on a surface adds or replaces cells, state sources and links by name and overrides its title.
- **`state` and `links` are additive,** so the version stays 1 ([03 §1.1](03-state.md#state-declare)).

```test:surface-new
a surface builds from its keys with title and layout defaulted; a missing name or cells, an unknown key, a bad name, title, layout and every bad cell are faults at once by path; no atom is made from a name
```

```test:surface-forms
a surface written to its map and JSON forms reads back equal through every gate; a document of a newer version, past a limit or with an unknown key is refused by the gate that catches it; every fault either reader gives, for any bad cell, is by path from the document
```

```test:surface-terms
settings holding a color term, a typed color, a time, a point and an atom validate against a component declaring those types and read back equal from the value and from JSON (the atom given in the reader's vocabulary, refused at its path by its spelling without it; a kind `$atom` the reader doesn't know refused the same way, and a kind spelled outside the kinds an unknown kind); a wrong type and an undeclared setting are faults at validation; a term JSON can't hold reads back from the value and is refused, at its path, only by the JSON adapter
```

```test:surface-urls
a document holding URLs in a setting and a param reads the same through from_map/2 and from_json/2: closed by default, each refused at its path as {:url, reason} without quoting it; open, read back equal; a policy that allows one host refuses the other at its path; a urls: that isn't a policy is {:type, :url_policy} at [:urls] from both
```

```test:surface-fragment
stacking a layer on a surface adds and replaces cells by name and overrides the title
```

**A surface declares the colors of a field's values** (#479, #482). Data holds no color ([macaw_data 01 §1.7](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-schema-colors)), so the color a design wants for a team, a platform or a state is the design's, declared once on the surface in `colors`, `%{"platform" => %{"android" => c, "ios" => c}}`:
- **It is judged when the surface is built,** every fault at once: a field or a value that is no name is `{:type, :name}` at its path, a field's values that are no map `{[:colors, field], {:type, :map}}`, and a color that is no color value, a string among them, `{[:colors, field, value], {:type, :color}}`. A field and a value are held by their spelling, an atom as its string, as a table reads a category back.
- **Every cell's render context carries it,** as `colors` ([macaw_component 02 §2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-context)), so the Frame, its Legend and the built-ins color a value alike, by one precedence: the surface's color, else the value's `status` role, else its position in the series ([macaw_frame 02 §7.3](https://github.com/dcoai/macaw_frame/blob/main/spec/02-document.md)). It is a declaration: a value it leaves out falls back visibly.
- **Its forms** write it only when not empty, its fields and values as name maps and each color by the colors' own tags; as a fragment type it is a `:union` by field, so a layer adds or replaces a field's colors. It is additive, so the version stays 1.

```test:surface-colors
a surface's colors build by field and value, atoms read by their spelling, and reach every cell's render context; a field or value that is no name, values that are no map and a non-color, a string among them, are faults at their paths at once; the map and JSON forms round-trip them, a surface without colors writes none, and a layer adds a field's colors
```

### 3.2 Cells {#pages-cells}

**`Macaw.Surface.Cell` places one component:** `%Macaw.Surface.Cell{component, kind, settings, slots, place}`.

| Key | Value | Default |
|---|---|---|
| `component` | the component's name, as its package registers it ([macaw_component 01 §1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-behavior)), matched by spelling | required |
| `kind` | the kind it renders as, one of `Macaw.Component.kinds/0`, given as an atom or its spelling; with none, the kind its placement gives (§2.6), `:content` on a surface validated on its own, and the forms write it only when given | `nil` |
| `settings` | its settings by parameter name, inline, each a term of its parameter's type: a color term, a typed color, a time, a point, an atom where the type takes one; or, on a bindable parameter, `{:state, name}`, a binding to a state source ([03 §1.4](03-state.md#state-bindings)). The cell checks only that it is a map of names; each value is checked against the component's declared parameter types where the component is known (§3.4), and a setting with no declared parameter is `:unknown_param` | `%{}` |
| `preset` | the name of a preset its `settings` stack over, the component's defaults below both ([07 §1.2](07-documents.md#documents-settings-stack)), matched by spelling; validation finds it in the registry (§3.4), and the forms write it only when given | `nil`, settings inline |
| `slots` | each of its slots bound to a source: `%{source: name, fields: %{role => field}, params: %{name => value}}`, `fields` and `params` defaulting to `%{}`, a `many` role's fields a list; each param a term, checked against the source's declared parameters (§3.4), or `{:state, name}`; a `source` of `{:state, name}` binds the slot to a declared state source ([03 §1.4](03-state.md#state-bindings)) | `%{}` |
| `actions` | its actions, a list, each `%{on: event, set: state, value: {:event, path}}`, run in order when its component emits the event ([03 §1.3](03-state.md#state-actions)); with no `actions` key, its component's default actions apply as per-cell state, and `[]` turns them off ([03 §1.3](03-state.md#state-default-actions)) | `nil`, the defaults |
| `source`, `fields`, `params` | **the shorthand for the component's one slot:** the slot's binding with no slot name, `source: name` with `fields` and `params` as a slot's, which validation gives the component's one slot (§3.4). The document keeps it short: `to_map/1` and `to_json/1` write it as given, `fields` and `params` only when not empty. `source` beside `slots` is `:source_and_slots` at `[:source]`, and `fields` or `params` with no `source` `{:requires, :source}` at its key | `nil` |
| `place` | where it sits, as the surface's layout reads it (§3.3): `%{x, y, w, h}` on the grid. `Cell.new/2` takes the layout that judges it, the grid by default; `nil` holds it as given | required on a grid |

Cell names are names in the kernel's sense, unique within the surface (the map's keys).

**Cells may be given as a list,** `cells: [cell, …]`, an input form: the surface holds them as the map it always does, and their order where its layout reads one.
- **A listed cell's name** is its `name` key, a name, else one **derived** from it: its component's last word and its source (its `source`, or its one slot's), `<word>_<source>` (`"macaw.table"` reading `"services"` is `table_services`), the word alone with no single source. A derived name is numbered `_2`, `_3`, … past every name taken, the list's explicit names first, then the names derived before it in list order, so names are deterministic from the document and instance ids stable across renders.
- **Its faults** are at `[:cells, i | path]` until it has a name: an explicit name given again is `{:duplicate, name}` at `[:cells, i, :name]`, one that isn't a name `{:type, :name}` there, a cell with no name and no component `:required` at `[:cells, i, :component]`, and an entry that isn't a map `{:type, :map}` at `[:cells, i]`; a list none of whose entries can be named has only these faults. Once named, its faults are at `[:cells, name | path]` as a mapped cell's.
- **Placement by order** (§3.3): with no `layout`, listed cells none of which has a place are laid out by `{:stack, order: names}`, the list's names in its order; listed cells all with a place are on the grid, as mapped ones are; a list placing some cells and not others is `:place_mixed` at `[:cells]`, never a guess, and no place is judged. A `:stack` or `:flow` named with no `order` takes the list's.
- **The forms write the expanded document:** `to_map/1` and `to_json/1` write the map of cells and the layout with its order, so a stored surface never depends on a default that could change under it.
- **Building costs work linear in the cells:** a host may build a surface per request, so a list's names, order and faults are gathered in one pass, each base's numbering resuming past the numbers it has taken, and whether a name is its base numbered is judged on its spelling with no pattern built per cell.

```test:cells-source
a cell's source binds its one-slot component and validates and renders as the explicit binding, which Validated holds; a component with no slot or several is {:ambiguous_slot, slots}, source beside slots and fields or params without source are faults; the shorthand's source, fields and an unknown component are faults at the cell's own keys; it round-trips as itself through the map and JSON forms
```

```test:surface-list
listed cells with no place expand to the explicit stack in the list's order, equal structs and equal map forms, and render in it; derived names are deterministic, numbered past every name taken, explicit names winning; a flow takes the list's order and placed cells a grid; a mixed list is :place_mixed, and every bad listed cell is a fault by path
```

```test:surface-build-cost
a listed surface's names, order and faults are the one-at-a-time derivation's over generated lists, and building it costs reductions linear in its cells, 400 cells about four times 100; whether a name is numbered agrees with its pattern over generated names and compiles no regex
```

```test:cells-shape
a cell builds with its defaults, kind read from an atom or its spelling, setting and param names normalized to strings and their values kept as given; a missing component or place, an unknown kind, settings or params that aren't a map of names, a slot without a source and an unknown key are faults at their paths
```

### 3.3 Layouts {#pages-layouts}

**A layout is a behavior, the way a component is one:** `Macaw.Layout`. A surface names its layout by `layout`, a name or `{name, options}`, and every rule of placing its cells is the layout's:

| Callback | Answers |
|---|---|
| `name/0` | the name a surface spells it by (`"grid"`) |
| `options/1` | its options checked, `{:ok, options}` or the faults by path (`[:layout, :options, key]`); none given is `%{}` |
| `place/1` | a cell's place checked, `{:ok, place}` or the faults by path from the place; `nil` is a cell with no place, which a layout that needs one refuses as `:required`. It judges the shape alone, never by the options, so places are judged even when the options fail: every fault at once (#236). A rule that needs the options (the grid's bounds) is `faults/2`'s |
| `faults/2` | the placement faults of the cells (each with a checked place) under the options, by path from the surface, all at once |
| `order/2` | the cells' names in reading order, which is the DOM order and the visual order ([10 §4](10-web.md#web-a11y)) |
| `container/1` | the classes of the element holding the cells, which the stylesheet styles |
| `classes/2` | a place's classes: placement is by classes only, never inline style ([10 §1](10-web.md#web-csp)) |
| `size/4` | a place's declared size in CSS pixels from the surface's width and row height, what its component lays out at and its budget is evaluated at, before any render (§3.5) |
| `stylesheet/1` | its static stylesheet for the options, served from `'self'` by its content address |

- **The built-in layouts** are `Macaw.Layout.builtins/0`: the grid (`Macaw.Grid`), the stack (`Macaw.Layout.Stack`), the flow (`Macaw.Layout.Flow`) and named areas (`Macaw.Layout.Areas`), below; `Layout.default/0`, the grid, is a surface's layout when it names none. `Layout.split/1` reads a `layout` value as its spelled name and its options; anything else is `{:type, :layout}` at `[:layout]`.
- **Which layouts exist is the host's** ([12 §1.1](12-registry.md#registry-host)): its registry holds the built-in layouts and the ones it adds, and nothing else. `Macaw.Surface.new/1` judges a built-in layout's options and its cells' places as it builds the surface; a name no built-in has is held as given, with its cells' places, and judged by `validate/3` through the registry (§3.4). A name the registry doesn't hold is `{:unknown, :layout}` at `[:layout]`, and nothing is placed.
- **A host serves the stylesheet a surface's layout uses:** `Macaw.Surface.stylesheet/1` of a validated surface is `{path, css}`, the layout's sheet for its options and its content address, served from `'self'`. The grid's, the stack's and the flow's are each one sheet whatever the surface; an areas layout's is its template's.
- **Nothing reaches a layout's module but through the behavior:** validation, fetching and rendering ask the validated surface's layout, never `Macaw.Grid` by name.

```test:layout-behavior
the grid, the stack, the flow and the areas are the built-in layouts, the grid the default, its callbacks its own rules; a surface holds :grid for the grid with no options and refuses options the grid doesn't take, and a layout that is neither a name nor {name, options}; nothing in the library reaches the grid but through the behavior
```

```test:layout-registry
a layout no registry holds is {:unknown, :layout} at validation, its places held as given until then; an adopter's layout, registered, validates its places and placement by path, orders, classes and sizes the rendered cells; a registry's layouts are layouts, each name once, the built-ins always among them
```

#### The stack and the flow {#pages-ordered}

**Two layouts order their cells by a list:** the stack, `:stack`, one column (what the grid collapses to on a narrow screen, chosen on purpose), and the flow, `:flow`, sections for prose. Their one option, **`order`**, required, is every cell's name once in reading order (`{:stack, order: ["header", "chart", "table"]}`), each a name read as its spelling. A surface's cells are a map, which keeps no order, so the order is the layout's to state; a layer that adds a cell restates the order, as it overrides the layout whole (§3.1).

- **A cell has no place:** one given is `{:not_taken, "stack"}` (or `"flow"`) at `[:cells, name, :place]`. The order missing is `:required` at `[:layout, :options, :order]`, one that isn't a list `{:type, {:list, :name}}` there, an entry that isn't a name `{:type, :name}` at its index, and another option `:unknown_key`.
- **The order names every cell exactly once,** checked at validation with the cells (§3.4): a name no cell has is `{:unknown_cell, name}` and a name given again `{:duplicate, name}`, each at `[:layout, :options, :order, i]`, and a cell it leaves out `{:missing, name}` at `[:layout, :options, :order]`, all at once.
- **Reading order is the order,** and so the DOM order and the visual order ([10 §4](10-web.md#web-a11y)).
- **Classes:** the stack's container is `"mw-stack"` and each cell `"mw-cell"`; the flow's container `"mw-flow"` and each cell `"mw-cell mw-section"`. Each has one static stylesheet served by its content address: `Macaw.Layout.Stack.stylesheet/0` (one column of rows at least `var(--mw-grid-row, 4rem)`, the grid's gap) and `Macaw.Layout.Flow.stylesheet/0` (block sections, each its content's height, `var(--mw-flow-gap, 1.5rem)` apart), at their `stylesheet_path/0`. No style is inline.
- **A cell's declared size** is the surface's width and four rows, `{width, 4 * row_height}`, known before it renders.

```test:layout-ordered
a stack and a flow render in the order given, which is the DOM order, with their classes and no inline style; a cell with a place is refused, and a missing, mistyped or extra option; at validation a name no cell has, a name given twice and a cell left out are all faults by path; a cell's size is the width and four rows; each stylesheet is served by its address; an ordered layout round-trips through the map and JSON forms
```

#### Named areas {#pages-areas}

**`:areas` lays out named regions from a template,** as CSS's `grid-template-areas` does: `{:areas, template: [["header", "header"], ["nav", "main"]]}`. Its one option, **`template`**, required, is rows of area names, each row naming the area of each of its columns and `nil` a column no area holds (written `.` in the stylesheet), every row as wide as the first, at most 64 rows of at most 24 columns. An area name is lower-case letters, digits and `_`, starting with a letter, given as a string or an atom read as its spelling, so it is safe in a stylesheet by its grammar.

- **The template's faults,** all at once, at `[:layout, :options, :template]`: missing is `:required`, not a non-empty list `{:type, :template}`; a row that isn't a non-empty list is `{:type, {:list, :name}}` at its index and an entry that isn't a name or `nil` `{:type, :name}` at `[..., i, j]`; a row of another width `{:width, first, given}` at its index; an area that isn't one rectangle (its columns don't fill the box they span) `{:not_rectangle, name}`; too many rows or columns `{:limit, :rows | :columns, max, given}`.
- **A cell's place names an area,** `%{area: "main"}`: a cell with none is `:required`, a missing or ill-spelled `area` `:required` or `{:type, :name}` at `[:cells, name, :place, :area]`, and another key `:unknown_key`. At validation, an area the template doesn't name is `{:unknown_area, area}` there, and a second cell in one area `{:taken, first}` at the later cell by name. An area no cell takes stays empty.
- **Reading order** is the order each area first appears in the template, row by row, and so the DOM order and the visual order ([10 §4](10-web.md#web-a11y)).
- **Classes:** the container is `"mw-areas mw-areas-<digest>"`, the digest the first twelve hex digits of the template's value's digest ([macaw_layers 01 §7](https://github.com/dcoai/macaw_layers/blob/main/spec/01-kernel.md#kernel-digest)), and each cell `"mw-cell mw-area-<area>"`. **The stylesheet is generated per template** (`Macaw.Layout.Areas.stylesheet/1`): under the template's class, its areas and equal columns, the rows of `var(--mw-grid-row, 4rem)` at least and the grid's gap, a rule placing each area, and a container query that stacks the areas into reading order when the surface is narrower than `40rem`. One template is one sheet and one address (`stylesheet_path/1`), whatever spelling gave it; another template has another class, so two never share a rule. No style is inline.
- **A cell's declared size** is its area's share of the width by its columns and its rows' height: `{columns * width / template_width, rows * row_height}`.

```test:layout-areas
a template's rows are names or nil as wide as the first, each area a rectangle, within the limits, every fault at once by path; a cell's place names an area, an unknown area and two cells in one are faults at validation; reading order is each area's first appearance, the DOM order, with no inline style; a cell's size is its area's share; one template is one stylesheet at one address, another another, and a host gets a validated surface's sheet; an areas layout round-trips through the map and JSON forms
```

#### The grid {#pages-grid}

A grid surface places its cells on **12 columns**, or on 6 or 24 by its one option, `columns` (`{:grid, columns: 24}`): `Macaw.Grid.widths/0`, an allowed set so the stylesheet stays static. A width outside it is `{:enum, [6, 12, 24]}` at `[:layout, :options, :columns]`, another option `:unknown_key` there; `Macaw.Grid.columns/0`, the width when none is chosen, is 12. Places are in integer units: `x` from 0 to one less than the columns, `w` from 1 with `x + w` at most the columns, `y` from 0, `h` from 1, and `y + h` at most **64** rows (`Macaw.Grid.rows/0`), so every placement has a class. `Macaw.Grid.faults/2` of the cells and the options (`faults/1` on 12) is every fault at `[:cells, name, :place]`: a bound broken is `{:out_of_bounds, what, value}` (`what` one of `:x`, `:w`, `:x_plus_w`, `:y`, `:h`, `:y_plus_h`), and two cells overlapping is `{:overlap, other}` at the later cell, later in reading order. A place that isn't four integers is the cell's own fault (§3.2).

- **Reading order** is by `y`, then `x`, then name (`Macaw.Grid.order/1`): the DOM order, so DOM order is visual order ([10 §4](10-web.md#web-a11y)).
- **Placement is by classes**, never inline style ([10 §1](10-web.md#web-csp)): `Macaw.Grid.classes/1` of a place is `"mw-cell mw-col-<x+1> mw-span-<w> mw-row-<y+1> mw-rows-<h>"`, the same on every width, and the cells' container is `"mw-grid"` on 12 columns and `"mw-grid mw-grid-<n>"` on another (`container/1`), each class one rule of **one static stylesheet** for every width, `Macaw.Grid.stylesheet/0`: the grid (`.mw-grid`: 12 equal columns, rows of `var(--mw-grid-row, 4rem)` at least, a gap of `var(--mw-grid-gap, 1rem)`; `.mw-grid-6` and `.mw-grid-24` the other widths' columns), one rule per column start and column span up to 24, per row start and row span, and a container query that stacks every cell into reading order, one column, rows auto, when the surface's container is narrower than `40rem`. Its bytes are a pure function of nothing, served from `'self'` at `Macaw.Grid.stylesheet_path/0`, its content address ([macaw_component 01 §1.8](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-assets)). This settles #5: exact placement with no inline style, by construction.
- **A cell's declared size** is its share of the surface's width and its rows' height: `Macaw.Grid.size/4` of a place, the options, the surface's width and its row height is `{w * width / columns, h * row_height}` in CSS pixels (`size/3` on 12), the size its component lays out at before any measurement and its budget is evaluated at (§3.5).

```test:grid-rules
placements in bounds pass; x, w, x+w, y, h and y+h out of bounds and non-integers are each a fault; an overlap is named at the later cell in reading order; reading order sorts by y, x and name
```

```test:grid-columns
a grid of 6 or 24 columns places and faults on its own bounds and sizes by its width, a width outside the set is a fault by path, in the value and the JSON form; one stylesheet holds every width's rules; a surface on 24 columns validates, renders its container's width and round-trips its layout through the map and JSON forms
```

```test:grid-classes
a placement's classes name its column, span, row and rows; the stylesheet has a rule for every class a valid placement can name and the stacking query, and its path is its content's address; a cell's size is its share of the width and its rows' height
```

### 3.4 Validating a surface {#pages-surface-validate}

**The static pass** ([07 §2](07-documents.md#documents-validation-time)): `Macaw.Surface.validate/3`, of a surface, the host's registry (`Macaw.Registry`, [12 §1.1](12-registry.md#registry-host)) and its sources by name, each `{source, context}` as `Macaw.Data.Source.describer/1` takes them. No I/O but `describe`, which a source answers from configuration, and no viewer. It answers `{:ok, %Macaw.Surface.Validated{}}` or `{:error, faults}`, every fault at once by path from the surface:
- **the layout**: the surface's from the registry (`{:unknown, :layout}` at `[:layout]` for one it doesn't hold), and every rule of its placement (§3.3; the grid's at `[:cells, name, :place]`);
- **the component**: a name the registry doesn't hold is `{:unknown_component, name}` at `[:cells, name, :component]`;
- **the kind**: one the component doesn't offer is `{:kind_not_offered, kind, kinds}` at `[:cells, name, :kind]`;
- **the settings and declarations**: `Macaw.Component.declarations/2`'s faults, at `[:cells, name, :settings | path]`;
- **the source shorthand**: a cell's `source` binds the component's one slot, its source and params checked as that slot's binding is, at the cell's own keys (`[:cells, name, :source]`, `[..., :params | path]`, `[..., :fields | path]`); a component with no slot or several is `{:ambiguous_slot, slots}` at `[:cells, name, :source]`, so a component that later gains a second slot faults loudly and is never silently rebound. An unknown component, or settings that fail, leave it `{:unchecked, :component}` or `{:unchecked, :settings}` there. `Validated` holds the explicit binding under the slot's name;
- **the slots**: every slot the component declares must be bound (`:unbound` at `[:cells, name, :slots, slot]`), and a binding of a slot it doesn't declare is `:unknown_slot`; a source not in the map is `{:unknown_source, name}` at `[..., slot, :source]`, an entry that isn't a `{source, context}` of a struct with the source contract's `describe/2` and `fetch/2` is `{:bad_source, name}` there, never echoing the entry, one whose `describe` fails `{:describe, reason}`; the binding's fields are checked by `Macaw.Component.Slot.check/3` against the described schema (at `[..., slot, :fields | path]`), and its params by `Macaw.Data.Parameter.validate/2` against the described params (at `[..., slot, :params | path]`);
- **the state** ([03 §1.1–§1.4](03-state.md#state-declare)): each binding to a state source, on a setting, a request param or a slot, and each action, with the faults spec/03 lists at their paths. The settings `declarations/2` sees hold each bound parameter at its default, and a bound request param is judged at the state's initial value.

**Each check runs on what it needs, so no failure hides another** (#195):
- **A binding's source and params need only the cell.** They are checked for every binding, whatever else in the cell fails.
- **The kind and the settings need the component.**
- **Which slots exist (`:unbound`, `:unknown_slot`) and each binding's fields need the configured declarations,** and so valid settings. A binding's fields also need its source described.
- **A check whose prerequisite failed is not run, and that is reported, never skipped silently:**
  - a cell with bindings whose component is unknown gets `{:unchecked, :component}` at `[:cells, name, :slots]`;
  - one whose settings fail gets `{:unchecked, :settings}` there.

`%Macaw.Surface.Validated{surface, cells, layout, order}` holds, for each cell, its component module, its validated settings, its declarations, and each slot's source, description, request params and **resolved binding** (`Macaw.Component.Slot.resolve/3`: the field each role reads, an unbound `window` role holding the window field and an unbound optional role absent); `layout` is the layout module and its checked options; `order` is the cells in its reading order. Rendering takes only a validated surface, so nothing renders that hasn't passed.

`sources` that isn't a map is the one fault `{:type, :map}` at `[:sources]`.

**A `describe` that raises** is a bug in the host's source, and it fails `validate/3` and `show/2` as any raise does: a source's `describe` runs in the caller's process, and only a fetch is isolated ([00 §4.3](00-overview.md#core-errors)).

```test:validate-pass
a surface of known components bound to described sources validates, with each cell's module, settings, declarations and descriptions, in reading order
```

```test:validate-faults
an unknown component, an unoffered kind, bad settings, an unbound and an unknown slot, an unknown source, a failing describe, a binding the schema doesn't meet, bad params and a bad place are all reported at once by path
```

```test:validate-bad-source
a malformed entry is {:bad_source, name} at the binding's source, under the shorthand and a slot, from validate/3 and show/2, and the fault never echoes the entry; a source not in the map stays unknown, and sources that aren't a map are a fault at [:sources]; a describe that raises fails the call
```

```test:validate-independent
one cell failing its kind, settings, a source and a binding's params reports every one, with {:unchecked, :settings} for the slot checks its settings rule out; an unknown component's binding source is still checked, with {:unchecked, :component}
```

### 3.5 Fetching {#pages-surface-fetch}

**`Macaw.Surface.fetch/2`** of a validated surface and an `env` answers each cell's deliveries and drawn state, `%{cell => %{deliveries: %{slot => delivery}, drawn: state}}`. `env` is a keyword list: `sources:` (the host's sources by name, as given to `validate/3`, required), `viewer:` (the host's viewer, opaque, `nil` the anonymous one), `now:` (required: the surface's now, never a clock read), `ceiling:` (the host's row ceiling, required), `width:` (the surface's width in CSS pixels, `1200` by default), `row_height:` (`64`), `timeout:` (ms, `5_000`), `manager:` (a source manager's reader, below; `nil`, none, by default), `state:` (a `%Macaw.State{}` of this surface, [03 §1.5](03-state.md#state-value); without it, every state source at its initial value), and `mode:`, `theme:`, `heading_level:` and `links:` as rendering reads them (§3.6), for the context a budget is asked in.
- **Bound values first:** each request param bound to a state source takes the state's value, judged by the source's declared params (a value they refuse draws the cell `invalid`, nothing fetched for that slot), and a slot bound to a state source is delivered from it, never fetched. A slot whose source has a window field of the window's kind carries the `window` on it: a time window or a numeric range over a `:time` or `:number` field as the request's `window`, `[from, to]`, and a box over a `:point` field as its `box`, macaw_data's request shape ([macaw_data 01 §2.3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-request)); any other slot asks no window. Its `as_of` goes with it when the source supports `:as_of` ([03 §1.2](03-state.md#state-standard)). All of this happens before budgets, orders and pooling ([03 §1.4](03-state.md#state-bindings)), and a `state:` that isn't one of this surface, or none for a surface whose initial values need the host's, draws every bound cell `invalid` as a bad `env` value does.
- **Budgets:** each slot's budget is `Macaw.Component.budget/4` in the context its cell renders in (§3.6), whose size is the cell's declared size, its layout's `size/4` (§3.3) (a component's bad budget draws its cell `invalid` and fetches nothing for that slot), clamped by `Macaw.Data.Source.Finish.ceiling/2` ([macaw_data 01 §6.1](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-budgets)); a clamped slot's delivery says `reduced_by: :runtime`.
- **Orders:** each slot's request carries the order its component asks for (its optional `order/2`, through macaw_component), its role keys resolved to fields through the slot's binding before the request and before pooling ([macaw_component 01 §1.4](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-budget)), so a delivery capped at its budget holds the first rows in it ([macaw_data 01 §2.3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-request)): a source supporting `:order` serves them, else finishing orders what was served (`served.ordered`). An order of no shape, one a binding can't resolve, or one naming a field the slot's schema lacks, draws the cell `invalid` and nothing is fetched for that slot.
- **Pooling within the surface:** slots bound to one source with equal params (the ones sent, bound values resolved), equal orders and equal windows cost one fetch, at the largest of their budgets (`Finish.pooled/1`), and each slot is reduced to its own (`Finish.reduce`). Pooling across pages is #108's.
- **Packed once, at fetch** (#381): each delivery a source answers is packed into its table (`Macaw.Data.Delivery.table/2`) before it is finished, and a state reader's delivery likewise, so finishing, reducing and every reader work on one `%Macaw.Data.Table{}` and no render packs it again ([05 §6](05-components.md#components-packaging)). A component that reads a delivery's rows (`Delivery.rows/1`) reads the table's, normalized as packing normalizes them: an integer beside floats reads back a float, a naive time a UTC `DateTime`. Every delivery is packed by this one path (#406), and macaw_data's answer decides. Rows it can't read as rows at all are its faults at the rows' own path: tuple rows or a tensor without `names:` are `{[], :unnamed}` (macaw_data#357), and draw the slot `invalid`, never reaching finishing. Rows whose values don't pack as their types say (faults at a column's values) stay as the source gave them, for finishing to judge and their readers to draw as no data.
- **Fetching never blocks or crashes the caller:** each fetch runs in a process of its own (`Macaw.Data.Bounded`), the fetches concurrently, each bounded by `timeout:`; the delivery is finished by `Macaw.Data.Source.Finish.finish/4` against the description and reduced to each slot's budget. Every step answers a value (macaw_data's errors are values): a ceiling, a request, a finishing or a reduction that refuses draws the slot's cell `invalid`, never a crash.
- **Through a source manager** (#108, #443): a host whose sources' data a manager holds gives `manager: {module, arg}`, a **`Macaw.Surface.Reader`**: a behavior of two callbacks, each given `arg` first (the host's, never read here). `window(arg, source, request)` answers a window of the named source as the request asks it, `{:ok, delivery}` (the delivery the source itself would answer, before finishing), `:loading` (a window the manager doesn't hold within its own bound), or `{:error, reason}`; `distinct(arg, source, field, request)` answers a field's distinct present values as a `MapSet`, each spelled as `Macaw.Surface.Reader.spelled/1` spells it (a category's by its spelling, `nil` never among them), or `{:error, reason}` ([07 §2.2](07-documents.md#documents-request-check)). With it, each pooled request (above) is read through `window` once, in the caller's process, instead of fetched: a manager's reader reads what its manager has published and never waits on an adapter, so nothing is copied back from a fetch's process and `timeout:` doesn't bound it, its own bound is the reader's. What it answers is packed, finished and reduced exactly as a fetch's delivery is, so a cell draws as it would from the source; `:loading` draws `loading`, any other answer `down`, and a source missing from `sources:` is `invalid` as without one. Without `manager:`, fetching is as above, unchanged.
- **Drawn states** ([macaw_component 02 §6](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-states)), the highest of its slots': a fetch that answers an error or whose process exits is `down`; one that hasn't answered within `timeout:` is `loading`; a delivery with no rows is `no_data`, whatever else it says; one whose `served.stale` is true, an answer its source could not refresh ([macaw_data 01 §3](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-delivery)), is `stale`, also when capped, and also when it reached the slot through a derived source; one `capped` or `reduced_by` anything is `capped`; otherwise `live`, in the drawn states' one precedence. A cell with no slots is `live`.

- **A source gone or malformed by fetch:** `sources:` is read again at each fetch, so a host can pass a different map than it validated with. A slot whose source is missing there, or whose entry is malformed by the rule in §3.4, draws its cell `invalid` and fetches nothing for that slot; other cells are unaffected. The same goes for a missing `sources:` or one that isn't a map.

- **A value of `env` that can't fetch:** a `ceiling:` that isn't a positive integer, a `now:` that isn't a `DateTime`, a `width:` or `row_height:` that isn't a positive number, a `timeout:` that isn't a non-negative integer, a `manager:` that is neither `nil` nor a reader (`{[:manager], {:type, :reader}}`: a module exporting `window/3` and `distinct/4`, with its `arg`), or a `mode:`, `theme:`, `heading_level:` or `links:` a cell's context refuses, or **any key given twice** (`{[key], :duplicate}`: a keyword list's readers disagree on which entry is the value, the first for `Keyword.get/2` and the last for `Map.new/1`, so none is judged and another used, #385), draws the cell of every slot `invalid` and fetches nothing; a cell with no slots draws as it always does. A ceiling is judged before it clamps: a term that isn't a number doesn't fail a comparison with one, and orders above every number, so unjudged it would apply no limit at all. Leaving out `now:` or `ceiling:` is a wrong call ([00 §4.3](00-overview.md#core-errors)).

**`Macaw.Surface.readers/2`** of a validated surface and `fetch/2`'s `env` answers each slot's reader as `fetch/2` builds it, pure, in reading order (each cell in the surface's order, its slots by name): `{:ok, [%{cell:, slot:, reader:, clamped:}]}`, or `{:error, faults}` for an `env` that can't fetch, by key (`{[:ceiling], :required}` and `{[:now], :required}` among them, so a missing value is a fault here, never a raise; `{[], {:type, :keyword}}` for an `env` that isn't a keyword list). Its `reader` is `{:source, name, request}`, a host source asked a `Macaw.Data.Source.Request` with its params (bound values resolved), window, `as_of`, order (resolved through the slot's binding), budget (at the cell's declared size, clamped to the ceiling), viewer and now; `{:derived, name, request}`, the same of a source whose entry is a derived source's output ([macaw_data 02 §8.5](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md#derived-as-source)); `{:state, name}`, a slot bound to a state source; or `{:invalid, faults}`, a slot the rules above draw `invalid`, its faults by path from the surface. `clamped` says the ceiling cut the budget. **`fetch/2` is defined over it:** it fetches the source and derived readers, pooling those whose requests are equal but for the budget at the largest of theirs, and delivers each state reader from the state, so a runtime asking `readers/2` asks exactly what `fetch/2` fetches ([macaw_live 03 §1](https://github.com/dcoai/macaw_live/blob/main/spec/03-live-data.md#live-data-readers)).

**`Macaw.Surface.drawn/2`** of a reader's status and its delivery (the last one kept, or `nil`) is the slot's drawn state, `{:ok, state}`, by the rule above: `:live`, an answer, is its delivery's facts in the one precedence (`no_data` without rows or without a delivery); `:stale` is `stale` (`no_data` over an empty delivery); `:loading` is `loading`; `{:down, reason}` is `down`, but `stale` for a derived source down with a last good output (`{:down, {:derived, id, kind}}` with a delivery, [macaw_data 02 §8.3](https://github.com/dcoai/macaw_data/blob/main/spec/02-derived.md#derived-engine-faults)); `{:invalid, faults}` is `invalid`. A status or delivery of no such form is `{:error, faults}`. **`fetch/2` draws by it,** each cell its slots' highest (`Macaw.Component.Drawn.pick/1`), so a runtime with a socket draws as one without ([macaw_live 03 §8](https://github.com/dcoai/macaw_live/blob/main/spec/03-live-data.md#live-data-drawn)).

```test:fetch-readers
over generated surfaces, states and sizes, the requests fetch/2 sends are readers/2's source requests pooled at the largest budget, in reading order with bound values resolved, orders resolved and budgets clamped; a state-bound slot is a state reader and never fetched; an invalid reader asks nothing and draws invalid; a bad env answers its faults by key, a missing now or ceiling among them, never a raise
```

```test:fetch-window-kinds
a time window reaches a :time window field's request as window, a numeric range a :number field's as window and a box a :point field's as box, each with as_of where the source supports it; a slot whose window field is of another kind, or that has none, asks no window; the requests pool and finish through macaw_data as asked
```

```test:fetch-drawn-status
drawn/2 draws each status and delivery in the one precedence, a derived source down with a last good output stale, and a status or delivery of no form a fault; over generated surfaces, states and sizes, each cell's drawn state from fetch/2 is its slots' drawn/2 picked
```

```test:fetch-bad-env
a ceiling that isn't a positive integer, and a bad width, row height, timeout or now, a mode, theme, heading level or links a cell's context refuses, or a key given twice whichever entry is good, draw the cell invalid with nothing fetched and the caller alive; a positive integer ceiling still clamps; a cell with no slots draws as it always does; through render/2 the values only fetching reads draw invalid
```

```test:fetch-packed
every delivery fetch/2 hands a cell, a source's under every capability and a state reader's, holds its packed table, and rendering the fetch packs nothing again; rows that don't pack draw no data
```

```test:fetch-manager
with a manager, fetch/2 reads each pooled request through window/3 once, overlapping and equal windows of one source read once per distinct pooled request, and over generated surfaces answers what the direct path answers for the same data; :loading draws loading and an error down; a manager that is not a reader is a fault at [:manager] drawing every cell invalid; without one the sources are fetched as before
```

```test:fetch-bad-source
a source gone or malformed by fetch, and sources missing or not a map, draw their cells invalid with the caller alive, and one bad source leaves another cell's fetch alone
```

```test:fetch-budgets
each slot is fetched at its budget asked in the context its cell renders in, at its cell's size, under every built-in layout, a place or none, clamped to the ceiling and marked runtime when clamped; slots sharing a source and params are fetched once at the largest budget and each reduced to its own
```

```test:fetch-role-order
an order naming a role reaches the source as the field bound to it, an unbound window role as the schema's window field; a capped slot holds the first rows in it from a source that orders and one the runtime orders; two slots whose orders resolve to one field pool, and to different fields don't; a role the binding can't resolve draws the cell invalid with nothing fetched; a field-keyed order is unchanged
```

```test:fetch-drawn
a source error, a crashed fetch, a hung fetch, a capped or reduced delivery and an empty one draw down, down, loading, capped and no_data, a stale delivery draws stale, also when capped or through a derived source, an empty one no_data whether stale or capped, and a delivery finishing refuses draws invalid; a cell's state is its slots' highest; a cell without slots is live
```

### 3.6 Rendering a surface {#pages-surface-render}

**`Macaw.Surface.render/3`** of a validated surface, its fetched deliveries and an `env` is the surface's markup, a `Phoenix.HTML` safe value, in the mode `env` names (`mode:`, `:socketless` by default), with `theme:` (`Macaw.Layers.Theme.default/0`), `heading_level:` (the surface title's level, `2`), `now:`, `width:`, `row_height:` and `state:` as for fetching, and `links:`, the host's links for a render with no socket ([03 §3.3](03-state.md#state-persistence-links)), and `legal:`, the current legal values the view controls offer, as `Macaw.State.apply/3` takes them ([05 §6.7](05-components.md#components-controls)), which `render/2` and `show/2` read themselves when it isn't given. Each setting bound to a state source renders at the state's value, through a `:contained` component's `bound/3` ([03 §1.4](03-state.md#state-bindings)); a state it can't render at is a wrong call, as a context it can't build is:

```html
<div class="mw-surface" id="<name>">
  <h2 class="mw-surface-title">Title</h2>
  <div class="mw-grid">
    <div class="mw-cell mw-col-1 mw-span-6 mw-row-1 mw-rows-2" id="<name>-<cell>">…</div>
  </div>
</div>
```

- **One `div` per cell, in reading order,** with the grid's classes and the instance's id; nothing inline. The surface is not a landmark: regions and the page own landmarks ([10 §4](10-web.md#web-a11y)).
- **Each cell renders with its context** ([macaw_component 02 §2](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-context)): `mode`, `instance` `"<surface>-<cell>"`, `size` its declared size (`measured: false`), `heading_level` one below the surface's title (the title's own level without a title), `theme`, the default `preferences`, `now`, `link`, the link builder `links:` gives in `:socketless` (`nil` otherwise), `bindings`, each slot's resolved binding, so the component reads the field bound to a role with `Context.field/3` (#194), and `schemas`, each slot's source schema as its description gives it, so the component reads a field's label and unit with `Context.label/3` and `unit/3` (#219); its assigns are its settings, declarations, drawn state, and its deliveries (a `:pure` component) or its value through `init/2`, `delivery/3` and `size/2` (a `:contained` one).
- **A component's raise is the caller's to take**, as the contract says ([macaw_component 01 §1](https://github.com/dcoai/macaw_component/blob/main/spec/01-contract.md#components-behavior)): a host isolates a component by process (`macaw_live`'s contained cell); this render does not catch it.
- `Macaw.Surface.render/2` fetches and renders in one call, **judging its env once** for both: its defaults filled in, its keys checked once for one given twice, its state resolved and the viewer's preferences built once, never once for the fetch and again for the render. Each fault of the env is still its reader's, answered once at its key.

**`Macaw.Surface.cells/3`** of a validated surface, `fetch/2`'s answer and `render/3`'s `env` answers each cell as `render/3` renders it, in reading order: `{:ok, [%{name:, module:, kind:, classes:, instance:, assigns:}]}`, each with its component's module and kind, its layout's classes, its instance id and its seven assigns ([macaw_component 02 §1](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-assigns)) by the rules above. **A contained cell's value is taken from `values:` when given**, a map of cell name to value, as it is and with no transition run, so a runtime renders the value its cell holds; without it the value is built by the transitions above, and a pure cell has none. Unlike `render/3` it has faults to answer, never a raise: `{[:now], :required}`, a value a cell's context refuses by its key (`now:`, `width:`, `row_height:`, `mode:`, `theme:`, `heading_level:`, `links:`), `{[:values], {:type, :map}}`, `{[key], :duplicate}` for any key given twice (§3.5), a state it can't render at, a cell `fetched` lacks or holds in no shape at `[:fetched, name]`, and `{[], {:type, :keyword}}` for an `env` that isn't a keyword list.

**`Macaw.Surface.cell/4`** of a validated surface, a cell's name, `fetch/2`'s answer and `render/3`'s `env` answers that one cell as `cells/3` builds it: `{:ok, %{name:, module:, kind:, classes:, instance:, assigns:}}`, `cells/3`'s entry of that name. **It costs that cell alone:** only the name's entry of `fetched` is read, and what every cell is built from (the env judged, the state resolved, the link builder, the cells' heading level) costs the same whatever the surface's other cells, so a runtime re-rendering the cells an event affects spends nothing on the ones it doesn't ([macaw_live 07 §6](https://github.com/dcoai/macaw_live/blob/main/spec/07-performance.md#live-perf-event-cost)). Its faults are `cells/3`'s, and a name no cell of the surface has is `{[:name], {:unknown_cell, name}}`, never a raise. **`cells/3` is defined over it:** the env judged once, then each cell in reading order the one `cell/4` builds, so the two agree by construction.

**`Macaw.Surface.cells/4`** of a validated surface, a list of its cells' names, `fetch/2`'s answer and `render/3`'s `env` answers the named cells as `cells/3` builds them, in the order named: `{:ok, [cell]}`, `cells/3`'s entry of each name. **What every cell is built from is built once for all of them,** so a runtime re-rendering the k cells an event affects judges the env, resolves the state and builds the link builder once, not k times. Only the named cells' entries of `fetched` are read. Its faults are `cells/3`'s, then `{[:names], {:unknown_cell, name}}` for each name no cell of the surface has, and `{[:names], {:type, :list}}` for names that aren't a list, never a raise. `cells/3` is `cells/4` over the reading order, and `cell/4` over one name. **What a cell's render reads that no env changes,** its instance id, its layout's classes and its context's `bindings` and `schemas`, is built once by `validate/3` into the validated surface, never per render.

**A cell's context is built from what was judged, never judged again** (#409): its instance, bindings and schemas as `validate/3` built them, its declared size, and the env's mode, theme, heading level, now, links and the state's preferences and selection as the cells' judgment judged them, through macaw_component's `Macaw.Component.Context.validated/1`, so no cell's render re-checks its bindings and schemas. It is the context `Macaw.Component.Context.new/1` judges from the same parts; an env no judgment has seen is judged with `new/1`, once for all the cells.

**A cell's prepared data is built when its surface is validated** (#411, [macaw_component 02 §1.1](https://github.com/dcoai/macaw_component/blob/main/spec/02-rendering.md#components-prepared)). `validate/3` runs each cell's `prepare/2` through macaw_component's `Macaw.Component.prepare/3`, of the settings and the context a render with the env's defaults builds: each bound parameter at its state's literal initial value (one the host or the page gives is left out, so the parameter is at its default), the cell's instance, bindings and schemas, the default theme, the cells' default heading level and the initial state's preferences. It keeps the data with the cell's other render data, beside the settings and the stable context fields it was prepared from, and its faults are the surface's, at `[:cells, name | path]`. **Every render receives it as `prepared`** while its settings and stable fields are those; a render whose differ (a bound parameter at another value, the viewer's units, a theme or heading level the host hands) prepares again, and its faults are that cell's, at the same path. So a cell's `prepared` is always what its own settings and context prepare, and a render with the defaults prepares nothing. A component without `prepare/2` has `prepared` `nil`.

**`Macaw.Surface.values/3`** of a validated surface, `fetch/2`'s answer and `render/3`'s `env` answers each contained cell's value as `cells/3` builds it, `{:ok, %{name => value}}`, its faults `cells/3`'s. **A contained cell's value is built once per fetch:** without `values:`, every render runs its transitions again (init, each delivery, each bound setting, the selection, the size), so a host renders a fetch more than once by building `values/3` once and handing it as `values:`; each render is then the render without it, byte for byte, and runs no transition. The host holds the answer as it holds `fetched`, and a new fetch, a changed state or another env is a new `values/3`: macaw keeps no cache ([00 §4.4](00-overview.md#core-tests-state) rule 3).

**`Macaw.Surface.chrome/2`** of a validated surface and an `env` is the surface's markup around its cells: `{:ok, %{open:, close:}}`, two safe values, the surface's `div`, its title at `heading_level:` and its layout's container, then their closing tags; a `heading_level:` that isn't one is its fault, and so is any key given twice, `{[key], :duplicate}` (§3.5). **`render/3` is defined over the two:** `open`, then each cell's `div` with its classes and its id around `module.render(kind, assigns)`, then `close`, so a runtime rendering each cell on its own writes `render/3`'s markup by construction ([macaw_live 01 §3](https://github.com/dcoai/macaw_live/blob/main/spec/01-processes.md#live-proc-render)).

```test:render-markup
a surface renders its title at its level and its cells in reading order, each with its grid classes and instance id, nothing inline, in every mode
```

```test:render-bindings
each cell's context carries its slots' resolved bindings, the window field for an unbound window role and no optional role left unbound, and each slot's source schema, in a pure cell's render and a contained cell's init
```

```test:render-cells
each cell renders with its context: its instance, declared size, heading level below the title, theme and now; its drawn state and deliveries, or a contained component's value through its transitions
```

```test:render-cells-chrome
over generated surfaces under the grid, stack and flow, with a title or none, in each mode and heading level, with links or none, render/3's markup is chrome/2's open, each of cells/3's cells rendered in its div in reading order, and its close, byte for byte; each cell carries its component's module and kind, its instance and its seven assigns
```

```test:render-values
a contained cell's value given in values: is its value as given, with no transition run, and render/3 renders it; a pure cell has no value whatever values: says; without it the value is built by its transitions
```

```test:render-cell
over generated surfaces under the grid, stack and flow, in each mode, with links, values or none, cell/4 is cells/3's entry of its name, reading only its own entry of fetched; an unknown name and cells/3's faults are values, never a raise; one cell costs the same reductions on a 10-cell surface as on a 400-cell one
```

```test:render-cells-some
over generated surfaces and names, cells/4 is cells/3's entry of each name in the order named; an unknown name, names that aren't a list and cells/3's faults are values, never a raise; re-rendering k cells through cells/4 judges the env once, where k calls of cell/4 judge it k times
```

```test:render-values-once
values/3 is each contained cell's value cells/3 builds, over generated surfaces, and a render given it as values: is the render without it, byte for byte; such a render runs no init and costs fewer reductions; its faults are cells/3's, never a raise
```

```test:render-judged-once
render/2 checks its env for a key given twice once, resolves its state once and builds the viewer's preferences once, for its fetch and its render; judged once, each fault of the env is still answered once, at its key, by the reader that reads it
```

```test:render-cells-faults
cells/3 and chrome/2 answer a missing now, a bad env value, a key given twice, values that aren't a map, a state they can't render at and a cell fetched lacks or holds in no shape as faults by key, never a raise
```

```test:render-prepared
validation prepares each cell, keeping the data, and a render with the env's defaults prepares no cell again; under generated heading levels, themes, units, bound settings and modes, every cell's prepared is what its own settings and context prepare; a prepare's faults are its surface's validation faults at the cell, and a render's at the cell
```

```test:render-context-validated
every built-in cell's context, at its defaults and at its kit fixture's settings, under generated modes, themes, heading levels, sizes, links, preferences and selections, is the one Context.new judges from the same parts; building 100 cells judges the env's context once and no cell's again, at a bounded cost
```

#### 3.6.1 The viewer's theme {#pages-surface-theme}

**A render applies the viewer's `theme` preference** ([03 §1.7.3](03-state.md#state-preferences)). Set, the theme is the one of its name among the themes of the registry the surface was validated against (`Macaw.Registry.theme/2`, [12 §1.1](12-registry.md#registry-host)), which the validated surface holds, so a render needs no registry in hand:
- **every cell's context** carries it as `theme`, whatever `theme:` the env gives, and a cell prepares again in it as for any theme it is handed (§3.6);
- **the surface's `div`** carries its class beside `mw-surface`, `class="mw-surface mw-theme-<name>"` with `_` as `-`, so the theme's custom properties scope every cell ([macaw_layers 04 §6](https://github.com/dcoai/macaw_layers/blob/main/spec/04-themes.md#themes-delivery));
- **`Macaw.Surface.theme/2`** of the validated surface and `render/3`'s `env` answers what a render applies: `{:ok, %{theme:, class:, stylesheet:, faults:}}`, `stylesheet` the theme's rule, as macaw_layers compiles it, and its content address, `{path, css}`, which the host serves from `'self'` and the page links ([10 §1](10-web.md#web-csp)).

The state is the env's `state:` as the cells read it, so a live render of a new state applies its theme, and so does a render with no socket of a state restored from the URL ([03 §3.2](03-state.md#state-persistence-restore)).

**Unset, a render is what it always was,** byte for byte: the env's `theme:`, else `Macaw.Layers.Theme.default/0`, in every context, no theme class, and `class: nil`. **A name the registry doesn't hold is a fault,** `{[:state, "theme"], {:unknown_theme, name}}` in `theme/2`'s `faults`, and the render falls back as if it were unset. The preference is judged a name when it is written; which themes there are is the host's registry's, so only a render can tell. `theme/2`'s own faults, never a raise: a `theme:` a cell's context refuses, at `[:theme]`, any key given twice, `{[key], :duplicate}`, a state it can't render at, as `cells/3`'s, a theme's name its stylesheet can't hold, `{[:theme, :name], {:type, :word}}`, and `{[], {:type, :keyword}}` for an `env` that isn't a keyword list. `chrome/2` reads the state for the class alone: a state it can't resolve is no fault of its own, and it renders no class.

```test:render-theme-unset
with no theme chosen a render, its cells and its chrome are what a render with no state renders, byte for byte, in the env's theme or the default and with no class, and theme/2 answers that theme with no class
```

```test:render-theme-unknown
a theme the registry doesn't hold is theme/2's fault and the render falls back to the env's theme, else the default, as if unset; theme/2's own faults are by key, never a raise
```

### 3.7 One call {#pages-surface-show}

**`Macaw.Surface.show/2`** validates, fetches and renders a surface in one call: `{:ok, html}`, a `Phoenix.HTML` safe value, or `{:error, faults}`, the faults `validate/3` gives, unchanged. Its first argument is a `%Macaw.Surface{}`, `{:ok, surface}` or `{:error, faults}` (a pipe from `new/1` or `build/2`, whose faults it answers as they are), or the attrs `new/1` takes. Its `env` is `fetch/2`'s and `render/3`'s, with the defaults a host would otherwise restate on every call:
- `sources:`, given once, required;
- `registry:`, the built-in registry, `Macaw.Registry.from_config([])` ([12 §1.1](12-registry.md#registry-host)), unless given, so a surface naming another package's component is shown with the host's registry. The built-in registry is a constant, built when macaw is compiled: a call builds no registry, and macaw holds no global state for it ([00 §4.4](00-overview.md#core-tests-state) rule 3);
- `now:`, **one clock read in this call**, a host-side call, unless given; never in a source or a component, and never in a test, which gives its own;
- `ceiling:`, required, with no default: the most rows a slot may receive is the host's to choose, and a limit is never silently off. Without it `show/2` answers `{[:ceiling], :required}`, a host's mistake, as a value ([00 §4.3](00-overview.md#core-errors)). Nothing is read from the application environment ([00 §4.4](00-overview.md#core-tests-state) rule 3);
- `mode:`, `:socketless` unless given; given a LiveView `socket:`, `:live` once it is connected and `:socketless` before, as `Phoenix.LiveView.connected?/1` reads it (a socket with a transport process is connected), so `macaw` needs no LiveView;
- `state:`, the surface's `%Macaw.State{}` ([03 §1.5](03-state.md#state-value)), or every state source at its initial value when not given. A state that isn't one is `{[:state], {:type, :state}}`, and a state of another surface is `{[:state], {:surface_mismatch, name}}`.

It renders exactly what `validate/3` then `render/2` render, given the same `now`. **Its faults,** in order: a first argument that isn't a surface answers `new/1`'s; an `env` that can't show it answers every fault of the `env`, by its key: `{[:sources], :required}` or `{:type, :map}`, `{[:registry], {:type, :registry}}`, `{[:ceiling], :required}`, and a value that can't be used: `{[:ceiling], {:type, :pos_integer}}`, `{[:now], {:type, :time}}`, `{:type, :pos_number}` at `[:width]` or `[:row_height]`, `{[:timeout], {:type, :non_neg_integer}}`, `{[:manager], {:type, :reader}}`, a context's faults at `[:mode]`, `[:theme]` and `[:heading_level]`, a `links:` it can't use by key ([03 §3.3](03-state.md#state-persistence-links)), `{[:state], {:type, :state}}`, and `{[key], :duplicate}` for any key given twice, whichever entry is good (§3.5, #385); an `env` that isn't a keyword list is `{[], {:type, :keyword}}`; then validation's; then a state of another surface, `{[:state], {:surface_mismatch, name}}`, or, with no `state:`, `Macaw.State.new/2`'s faults (a `{:host, key}` initial the host hasn't given among them).

**A hot path validates once.** `show/2` validates the surface on every call, so it is the convenience for a one-off: a host rendering a surface per request validates it once, when the document is loaded or changes, keeps the validated surface, and calls `render/2` per request, or `fetch/2` once and `render/3` for each render of that fetch, handing `values/3`'s answer as `values:` (§3.6).

```test:surface-show-registry
show/2 given no registry validates against the built-in registry, equal to from_config([]), and builds no registry in the call
```

```test:surface-show
show/2 renders what validate/3 then render/2 render given the same now, from a surface, {:ok, surface} or attrs, with the built-in registry or a given one, so a package's component needs the given one; it answers validation's and new/1's faults unchanged; the ceiling is given, and its absence is a fault; a missing or wrong sources, a registry that isn't one and any bad value of the env, the ceiling included, and a key given twice are faults by key, all at once, never a raise; an env that isn't a keyword list is a fault; a first argument that isn't a surface answers new/1's faults; with no now it reads the clock once itself; its mode is socketless unless given and follows a LiveView socket's connection
```

### 3.8 The short code form {#pages-surface-build}

**`Macaw.Surface.build/2`** writes a surface in code, `build(name, keys)`: the surface's other keys as `new/1` takes them, its `cells` a list in which each cell is `{component, opts}` (`opts` the cell's other keys, a keyword list or a map) or a component's name alone. It is `new/1` of the same keys, with the list's order and derived names (§3.2), so the surface it answers is equal to the one written out, and `to_map/1` writes that one. `build!/2` answers the surface or raises `ArgumentError` naming every fault, a mistake in the code that wrote it.

With the defaults of §3.2, §3.3 and §3.7, a surface of a predefined source and the built-in table is five lines:

```elixir
{:ok, html} =
  "status"
  |> Macaw.Surface.build!(title: "Service status", cells: [{"macaw.table", source: "services"}])
  |> Macaw.Surface.show(sources: %{"services" => {%MyApp.Services{}, nil}})
```

```test:surface-build
the short form in five lines renders, byte for byte, the surface written out; build/2 is new/1 of the same keys, cells as {component, opts} or a name, and build!/2 raises naming the faults
```

## 4. Persistent regions {#pages-persistent}

A region marked `persistent: true` survives live navigation between pages that share it (LiveView's sticky nested LiveView). Its components keep their processes and state, and focus inside it is kept. When a layer fills it with different content, the old content's state follows its scope ([03](03-state.md#state-scopes)). The process is macaw_live's ([macaw_live 04 §3](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-regions)); the core declares the region and says what its content's state keeps.

**`Macaw.Region` is a region's declaration:** `%Macaw.Region{name, persistent}`, the least a persistent region needs before templates (§2, #367).

| Key | Value | Default |
|---|---|---|
| `name` | the region's name, a name as a surface's is (lower-case words joined by `_`); the instance of its content's `:region` state ([03 §2.1](03-state.md#state-scopes-later)) | required |
| `persistent` | whether it survives live navigation between pages that share it | `false` |

- **Building one:** `Macaw.Region.new/1`, of a keyword list or a map with atom keys, answers `{:ok, region}` or `{:error, faults}`, every fault at once by path: a missing `name`, `:required` at `[:name]`; one that isn't a name, `{:type, :name}` there, an atom read as its spelling and no atom made; a `persistent` that isn't a boolean, `{:type, :boolean}` at `[:persistent]`; another key, `:unknown_key` at it; and what isn't a map or a keyword list, `{[], {:type, :map}}`.
- **`Macaw.Region.name?/1`** answers whether a term is a region's name. `Macaw.State.new/2` holds an `instances:`'s `:region` to it.
- **`Macaw.Region.node/1`** answers the region as a document writes it, its map with `persistent` left out when `false`, and `new/1` of it answers the region again.
- **A template carries it (#367):** a template's regions are `%Macaw.Region{}`s by name, the struct gaining the keys §2 lists (a landmark role, `fillable`, a default collapse and default content), each judged by `new/1`, and the template's forms write each region as `node/1` does. `persistent` keeps its meaning and its judgment, so a region declared now reads the same in a template. The stack's whole validation (§2) is the template's; a region alone is judged as above.

**What its content's state keeps.** A surface instance in a region holds a state of every held scope ([03 §2.1](03-state.md#state-scopes-later)). Across a change, each scope's values follow the scope: some stay in the state, and the rest start again at their initial values, then take any value their owner holds when the instance joins it (`Macaw.State.put/2`, [macaw_live 04 §1](https://github.com/dcoai/macaw_live/blob/main/spec/04-cross-process.md#live-edges-protocol)).
- **`Macaw.Region.kept(region, change)`** answers the scopes a surface instance in the region keeps across `change`, in `Macaw.State.scopes/0`'s order:

  | Change | Persistent region | Other region |
  |---|---|---|
  | `:navigate`, a live navigation to a page sharing the region | `[:surface, :region, :session, :viewer, :shared]`: everything but `:page`, which is the new page's | `[:session, :viewer, :shared]`: the content is the old page's, and only what an owner outside the page holds returns |
  | `:refill`, a layer filling the region with different content, and the old content returning | `[:page, :session, :viewer, :shared]`: `:surface` and `:region` state is gone with the content, and the rest returns with the instance | the same |

  A change that is neither is a wrong call ([00 §4.3](00-overview.md#core-errors)).
- **`Macaw.State.follow(state, kept, instances)`,** of a state, the scopes it keeps and the new instance keys, answers `{:ok, state, changed}`: every held value of a scope not in `kept` at its initial value, the instance keys merged over the state's (the new page's path on navigation), and `changed` the names whose values changed, in name order. It is the state the instance holds before any owner's values reach it. `instances` is a map as `new/2` takes it, `%{}` by default.
  - **Its faults,** with nothing changed: a `kept` that isn't a list, `{[:kept], {:type, :list}}`; an entry that is no scope, `{[:kept, i], {:enum, scopes}}`; an `instances` `new/2` refuses, its faults as `new/2` gives them.
  - **A persistent region on navigation** keeps its `:region` state and its content's `:surface` state, and takes the new page's: `follow(state, Macaw.Region.kept(region, :navigate), %{page: path})` resets its `:page` values and names the new path as their instance.
  - **A refilled region's returning content** starts as `new/2` builds it, then takes the values its owners hold with `put/2`: the visit's `:session` values, the page's `:page` values, the viewer's and the `:shared` owner's. Its `:region` state is gone and its `:session` state returns, and when no owner's value changed meanwhile the result is `follow(old, Macaw.Region.kept(region, :refill), %{})`.

```test:pages-persistent-declare
a region builds from its name with persistent defaulted false, round-trips through node/1 and new/1, and a missing or bad name, a persistent that isn't a boolean, an unknown key and what isn't a map are faults at once by path, no atom made; name?/1 holds a region's name and new/2 holds an instances: region to it
```

```test:pages-persistent-follow
kept/2 answers each change's scopes for a persistent region and another; across a navigation a persistent region's content keeps its :surface, :region and :session state and resets its :page state under the new path; a refilled region's returning content, built by new/2 and put the visit's values, has its :region state gone and its :session state returned, equal to follow/3 of the old state; follow/3 refuses bad kept and instances with nothing changed; over generated states and kept scopes it resets exactly the scopes not kept
```

## 5. Steps and navigation {#pages-steps}

- **Navigation** changes the page (live, or a full load when the plans differ; macaw#130).
- **A view change** stays on the page: a selection, an opened tab or drawer, a sorted table.
- Both are steps on a view path ([08](08-records.md)).

**The page names its steps; it records none.** An event a component emits takes at most two kinds of step, in its cell's declared order:
- **a view change,** the state sources its `set` actions and standard writes change: `Macaw.State.apply/2`'s `changed` ([03 §1.5](03-state.md#state-value)), on the surface the event's cell sits on;
- **a navigation,** each of its `navigate` actions: `Macaw.Page.steps/2` (below), the target page and its params.

Writing them on a view path, with their params and capture levels, is recording's (#166). The host performs a navigation after the event's view change is applied and rendered ([macaw_live 01 §9](https://github.com/dcoai/macaw_live/blob/main/spec/01-processes.md#live-proc-navigation)), so a pick that selects and then navigates shows the selection on the page it leaves.

### Cell actions {#pages-actions}

**A component emits events and never decides what they mean.** Its **placement** decides, by declaring **actions**: each maps one of the component's declared events to one of two effects (macaw_compose#22, R9).

```yaml
cells:
  latency:
    component: visual
    settings: {ref: service_latency}
    actions:
      - on: pick
        set: focus
        value: {event: identity}
      - on: pick
        navigate: service
        params: {service: {event: [identity, service]}}
```

- **`set`** writes a state source from a field of the event: a view change. A cell's `actions` key, the `set` action, its validation and how `Macaw.State.apply/2` runs it are state's, specified in [03 §1.3](03-state.md#state-actions) and built with it (#262).
- **`navigate`** goes to a page, a typed reference whose type is always `page` ([macaw_layers 03](https://github.com/dcoai/macaw_layers/blob/main/spec/03-stores.md#stores-references)), named by its `name` (§1.1), with params taken from the event's fields: a navigation step, performed by the host's navigation behavior. The library never navigates.
- **A `navigate` action** is `%{on: event, navigate: page, params: %{name => value}}`, built by `Macaw.Surface.Cell.new/2` with the cell, every fault at once at `[:actions, i | path]` from the cell:
  - `on`, an event the cell's component declares, and `navigate`, the target page's name, each required, a name read as its spelling, `{:type, :name}` otherwise;
  - `params`, `%{}` by default, a map of the target's param names to values, each an event path (one of the five) or a literal, the term it is; a map that isn't one is `{:type, :map}` at `[..., :params]`, a key that isn't a name `{:type, :name}` at it, and an `{:event, _}` outside the five `{:type, :event_path}` at it;
  - `set` or `value` beside `navigate` is `:set_and_navigate` at `[..., :navigate]`, since an action has one effect, and any other key `:unknown_key`.
  - An own action of the cell on an event, `navigate` as `set`, turns off its component's default actions on that event ([03 §1.3](03-state.md#state-default-actions)).
- **The forms.** A `navigate` action is written as it is held, its params a name map, an event path as `{"$event": …}` and a literal by its own tag. It round-trips through `to_map/1` and `from_map/1`, and through `to_json/1` and `from_json/2`.
- **Event fields** are named as paths into the event ([macaw_data 01](https://github.com/dcoai/macaw_data/blob/main/spec/01-sources.md#sources-event)). The paths are [03 §1.3](03-state.md#state-actions)'s five, `Macaw.State.event_paths/0`: `{event: value}`, `{event: [value, key]}`, `{event: identity}`, `{event: [identity, service]}` and `{event: [row, field]}`. Only the named field is read: the row itself is never recorded. A field written by `set` becomes that state source's value, recorded under its capture level like any other ([08](08-records.md#records-stores)); one used by `navigate` is recorded as the step's params.
- **Several actions on one event run in their declared order,** `set` and `navigate` alike, so one pick may select and then navigate.
- **Validated with the surface and the page,** every fault at once:
  - **by `Macaw.Surface.validate/3`:** its `on` an event the component declares, `{:undeclared, event}` at `[:cells, cell, :actions, i, :on]` as for `set` ([03 §1.3](03-state.md#state-actions)), unchecked when the component is unknown or its settings fail;
  - **by `Macaw.Page.validate/3`,** each at `[:regions, region, j, :cells, cell, :actions, i | path]`: a target that is neither the page itself nor one of `env`'s `pages:` is `{:unknown_page, name}` at `[:navigate]`; a param the target doesn't declare is `{:undeclared_param, name}` at `[:params, name]`; a literal the target's param refuses, by type and legal values, its fault there (`{:type, type}`, `{:enum, values}`); and a param the target requires (one with no `default`, every path param among them) that the action doesn't give is `{:missing_param, name}` at `[:params]`. An event path's value is known only when the event arrives: it is judged then, by `steps/2`.
  - `env`'s **`pages:`** is the pages the page's actions may name, a map of name to `%Macaw.Page{}`, `%{}` by default; one that isn't a map is `{[:pages], {:type, :map}}`, and an entry that isn't a page of that name `{[:pages, name], {:type, :page}}`. The page itself is always a target, so an action may navigate to it at other params.
- **`Macaw.Page.steps/2`,** of a validated page and a `%Macaw.Data.Event{}`, answers the navigation steps the event takes, `{:ok, steps}`, each `navigate` action of the event's cell on the event's `name`, in declared order, as `%{to: page, params: params, href: url}`, or `{:error, faults}` with no step taken:
  - **its params** are each action param's value, read from the event by its path (a field the event doesn't carry is not given) or the literal, judged against the target's params as `params/2` judges a request's values, the defaults filled in, so a step's params are what the target page would read from its URL;
  - **its `href`** is the target's URL at those params, `Macaw.Page.href/2`;
  - **its faults:** an event whose instance is no cell of the page, `{[:instance], {:unknown_instance, instance}}`; a value the target refuses, its fault at `[:actions, i, :params, name]`, `i` the action's index among the cell's actions.
  - **It costs the event's cell:** validation builds, once, each cell's `navigate` actions by its instance id, so a step reads that cell's entry alone, as `Macaw.State.event/3` does.
- **`Macaw.Page.href/2`,** of a page and its params, answers `{:ok, url}`: the path, each path param's text in its place, percent-encoded, then each other param whose value is neither `nil` nor its default in the query, in name order, each written as text by its type as persistence writes state ([03 §3.2](03-state.md#state-persistence-restore)). Its params are judged by `params/2` first, its faults `{:not_found, faults}` as there, and a value with no text form (a theme color) is `:no_text` at `[name]`. `params/2` of `match/2`'s path params and the URL's query reads the params back.

visualize's `drill` is an action table: `{:datum, field}` becomes `{event: [row, field]}` or `{event: identity}`, a drill to the same board with variables becomes `set`, and a drill to another board becomes `navigate` (visualize#947).

```test:page-navigate-build
a navigate action builds with its params as event paths or literals and round-trips through the map and JSON forms; a missing on or navigate, params that aren't a map, a bad name, an event path outside the five, set beside navigate and an unknown key are faults at their paths; an undeclared event is a fault at validation
```

```test:page-navigate-validate
at page validation a navigate action to an unknown page, with a param the target doesn't declare, a literal the target's param refuses or a required param not given is a fault at its path from the page, all at once; a navigate to the page itself or to a page in pages: validates; a bad pages: is a fault by key
```

```test:page-steps
steps/2 answers an event's navigate actions in order, each param read from the event's field or the literal and judged against the target's params with defaults filled, with the href params/2 of match/2 reads back; a value the target refuses is a fault at the action's param and no step is taken; an unknown instance is a fault; a cell with no navigate action takes no step; href/2 writes path params in place and other params unlike their defaults in the query
```

### Page params {#pages-params}

A page declares the **params** it accepts, as parameters ([05](05-components.md#components-parameters), `Macaw.Data.Parameter`): typed, with a default and legal values, read from the URL path or query by the host's router.

```yaml
page: "/service/:service"
params:
  service: {type: category, values_from: "services.name"}
```

- **A param is a parameter,** `%{type, default, values, values_from, doc}`, each key as `Macaw.Data.Parameter.check/1` judges it, at `[:params, name | path]`:
  - `type`, one of the six data-model types, required: a page param is a value of the URL, so `{:document, _}` and `:term` are `{:enum, types}` at `[..., :type]`;
  - `default`, the value when none is given; a param with no `default` is required, and one whose `default` is `nil` optional with no value, as for any parameter;
  - `values`, its closed list of legal values;
  - `values_from`, its legal values from data: `"source.field"`, the values of a field of one of the host's sources, checked at request time (below); one that isn't a source's name and a field's joined by `.` is `{:type, :values_from}` at `[..., :values_from]`, and one beside `values` `:values_and_values_from` there;
  - `doc`, a string;
  - `bindable` and `legal_for` are a component's, so on a page param each is `:unknown_key`.
- **A path param is always given,** since the path names it: one that declares a `default` is `:path_param` at `[:params, name, :default]`.
- **Reading them from a request:**
  - **`Macaw.Page.match/2`,** of a page and a request's path, answers `{:ok, path_params}`, each path param's segment by name, decoded from its URL encoding, or `:error` for a path the page's doesn't match. A host routing with its own router has its path params already and needn't call it.
  - **`Macaw.Page.params/2`,** of a page and the given values, a map of name to value from the path and the query, answers `{:ok, params}`, every declared param by name, its default filled in when not given, or `{:not_found, faults}`. A string is read as the URL's text for the param's type, by state's text forms ([03 §3.2](03-state.md#state-persistence-restore)), the empty string not given; any other term is judged as the value it is. A name the page doesn't declare is left alone, since the query carries the state's own params ([03 §3.3](03-state.md#state-persistence-links)).
  - **Its faults,** every one at once, at `[name]`: a required param not given, `:required`; a value not of the type, `{:type, type}`; one outside `values`, `{:enum, values}`, as `Macaw.Data.Parameter.validate/2` names them. Given values that aren't a map are `{[], {:type, :map}}`.
- **Params are validated before anything renders.** An illegal value is a `404`-class refusal, `{:not_found, faults}`, never a fault inside a component: a host answers the request `404` and renders nothing of the page.
- **`values_from` is checked at request time** ([07 §2](07-documents.md#documents-validation-time)), against the source's current values at that moment, which is I/O and so not `params/2`'s. **`Macaw.Page.values_from/1`** answers the hook, every param with legal values from data, `%{name => {source, field}}`: `params/2` judges such a param's type and nothing more, and **`Macaw.Page.check/3`** checks its value against the source's current values, an illegal one `{:not_found, faults}` ([07 §2.2](07-documents.md#documents-request-check)).
- State sources read them with `initial: {:param, name}`, and a request param bound to such a state reads them too (below).
- A `navigate` action's params are validated against them (§5).
- **What a request reads, `Macaw.Page.new/1` builds once** (#417): the params as the parameters `params/2` judges values by, the path pattern's segments `match/2` compares, and each `values_from` param's source and field, so a request pays for its own values only. `params/2` reads each given name once, an atom key as its spelling, and a router trying a request's path against many pages splits no page's pattern. A step reads its target's params once, for its `href` and its `params` both, and `Macaw.Page.Graph.crossing/1` answers the crossing edges the graph found when it was built ([03 §6.4](03-state.md#state-dag-processes)).

```test:page-request-built
params/2, match/2 and values_from/1 read what Page.new/1 built, rebuilding no parameters map and splitting no page's pattern, at a bounded cost; a step reads its target's params once; crossing/1 filters no edge; over generated params a name given as an atom reads as its string, and href/2's path and query read back through match/2 and params/2
```

```test:page-params
a page's params build as parameters with defaults, values and values_from, every bad key a fault at its path, a path param's default and a component's keys refused; match/2 reads the path params of a matching path, decoded, and :error for another; params/2 reads text by type, fills defaults and ignores undeclared names
```

```test:page-params-refused
a required param missing, a value not of its type and one outside its values are refused by params/2 as {:not_found, faults} by name, before anything renders; a values_from param is judged by type only and named by values_from/1
```

### State that reads a page param {#pages-param-initial}

**A state source starts at a page param** with `initial: {:param, name}` ([03 §1.1](03-state.md#state-declare)): the page's value of the param `name`, a name, so a URL's `?order=desc` opens a page sorted descending, and a click on a header sorts it again from there.
- **Declared on a surface,** as `{:host, key}` is: `Macaw.State.Source.new/1` reads `{:param, name}`, an atom name read as its spelling and one that isn't a name `{:type, :name}` at `[..., :initial]`. The forms write it as `{"$param": name}`, a tag of the surface's table.
- **A source request reads it through the state,** never directly: a request param bound to such a state (`params: %{"service" => {:state, "service"}}`, [03 §1.4](03-state.md#state-bindings)) is fetched at the page param's value, and changed by the same events as any state, so one binding carries both. Like a host's initial, its value is judged against the request's declared param by `Macaw.State.new/2`, once the page has given it.
- **Checked with the page,** by `Macaw.Page.validate/3`, at `[:regions, region, i, :state, name, :initial]`: a param the page doesn't declare is `{:unknown_param, param}`; one of another type `{:param_type, param, param_type, state_type}`; and, for a state with `values`, a param whose legal values aren't all among them (or that has none) `{:param_values, param}`, since its value becomes the state's.
- **Given by the host:** `Macaw.State.new/2` takes `params:`, the page's params as `Macaw.Page.params/2` reads them, `%{}` by default. A param it isn't given is `{:missing_param, name}` at `[:state, name, :initial]`, and a value it is given is judged as the state's (`{:type, type}`, `{:not_allowed, value}`), as a host's value is. `Macaw.Surface.show/2` with no `state:` builds the state with no params, so a surface that reads one is shown with the state the host builds.

```test:page-param-initial
a state source declares initial {:param, name} and round-trips through the map and JSON forms as $param; new/2 builds it at the params given, a missing param, a value of the wrong type and one outside the values faults at once by path; at page validation a param the page doesn't declare, of another type or with values outside the state's is a fault at the state's initial; a request param bound to it is fetched at the param's value
```

## 6. A runtime page builder (out of scope for v1) {#pages-runtime}

<!-- surfex: class out-of-scope -->

It is out of scope, but not precluded:
1. validation and the page DAG are pure library functions over documents;
2. pages are data, with names resolved through the registry and no atoms;
3. activation is an atomic swap of a validated definition;
4. template CSS is compiled ahead. A runtime template would generate a stylesheet file served from `'self'`, as user themes do.

Out of scope for v1: the builder UI, editing a page while viewers are on it, and runtime CSS generation for new templates.
