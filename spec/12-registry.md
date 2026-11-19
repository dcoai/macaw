# 12 — Registry and conformance {#registry}

<!-- surfex: class architecture -->

## 1. The registry {#registry-model}

A host enables what pages may name, by package. **The package side is `macaw_component`'s:** `__members__/0` and each behavior's introspection function, which every package implements ([macaw_component 03](https://github.com/dcoai/macaw_component/blob/main/spec/03-packages.md#components-packages)). **The host side is `macaw`'s:** enabling packages, the boot-time duplicate check and resolving names in documents (#137). Sources, transforms and aggregates register through `macaw_data`'s default-closed registry, which the host side builds on.
- **The registry is explicit and closed by default.** A host enables **packages** by name in configuration. Nothing is enabled implicitly, and a package that is merely loaded is not enabled. `macaw`'s built-in components are a package too, enabled like any other.
- **Members are derived within an enabled package.** The members of each behavior (the one list: components, templates, layers, sources, transforms, aggregates, marks, frame types and hooks) are the package's modules that implement it, reported by the package's `__members__/0`. A runtime that can't introspect calls it from an explicit list. So a host decides which code documents can reach, and a package author never maintains a second list (macaw_compose#22, R17).
- **Each member registers through its behavior's introspection function.** Duplicate names fail at boot, naming both modules and their packages.
- **Names in documents are strings,** matched by spelling. No atom is made from them.
- **An unknown name is a validation fault at its path,** naming the package that provides it if known.
- **Hooks:** each package contributes its hooks as static files from `'self'`, which may import sibling files of the same package. Macaw adds no build step and no third-party JS. A LiveView hook runs only once it is registered in the host's `LiveSocket`, so the host imports the enabled packages' hooks in its own JS: `macaw_live` provides one module that collects them, generated from the registry.

(visualize.md C9; dcotek_web.md C9.)

### 1.1 The host side {#registry-host}

**`Macaw.Registry` is a host's registry of components and layouts:** built from the packages it enables and the layouts it adds, in its configuration, and nothing else.
- **`Macaw.Registry.new/1`** of a list of packages reads each package's components through `Macaw.Component.Package.components/1` ([macaw_component 03](https://github.com/dcoai/macaw_component/blob/main/spec/03-packages.md#components-packages)) and answers `{:ok, registry}`, or `{:error, faults}` with every fault at once: a package's own faults at `[package]`, and **two components of one name across packages** as `{:duplicate, name, [{module, package}, {module, package}]}`. **`new!/1`** answers the registry or raises `ArgumentError` with every fault formatted, which is how a host fails at boot.
- **Closed by default:** `new([])` holds nothing, and a component whose package isn't listed is unknown though its module is loaded. `macaw`'s built-in components are the package `Macaw.Builtin`, listed like any other.
- **A host's registry from its configuration,** `Macaw.Registry.from_config/1`: `{:ok, registry}` for the registry a keyword list's `packages: [...]` and `layouts: [...]` name, `Macaw.Builtin` always first among the packages, or `{:error, faults}` with every fault of the configuration, as `new/2` gives them. It reads only the list it is given, never the application environment ([00 §4.4](00-overview.md#core-tests-state) rule 3): a host keeps its configuration where it keeps its own and builds its registry from it once, as it boots, with **`from_config!/1`**, which answers the registry or raises `ArgumentError` with every fault formatted, as `new!/2` does, so a misconfigured package fails the boot ([00 §4.3](00-overview.md#core-errors)). The host then passes the registry wherever one is taken. **`from_config([])` is the built-in registry**, `Macaw.Builtin` and the built-in layouts, which `Macaw.Surface.show/2` validates against when given no `registry:`.

  ```test:registry-from-config
  a configuration's registry is its packages and layouts with Builtin always first, and the same configuration gives the same registry; a bad package or layouts answers its faults, from_config!/1 raising there; there is no default read from the application environment
  ```
- **Lookup by spelling:** `component(registry, name)` answers `{:ok, module}` or `:error`, a name a string or an atom read as its spelling; no atom is made from a document's name. `components/1` lists `{name, module}` in name order, and `packages/1` the packages as given, each once.
- **Layouts** ([06 §3.3](06-pages.md#pages-layouts)): `new/2` and `new!/2` take `layouts:`, the modules implementing `Macaw.Layout` the host adds. The registry holds the built-in layouts (`Macaw.Layout.builtins/0`) and those, and nothing else: closed by default, so a surface naming a layout the host didn't add fails validation. A module that isn't a layout is `:not_a_layout` at `[:layouts, module]`, and a name two layouts share, a built-in's among them, `{:duplicate_layout, name, [module, module]}` at `[:layouts]`. `layout(registry, name)` answers `{:ok, module}` or `:error` by spelling, no atom made, and `layouts/1` lists `{name, module}` in name order.
- **Templates and layers** ([06 §2.4](06-pages.md#pages-stacking)): a package's members whose module answers `__template__/0` are its templates and those answering `__layer__/0` its layers, each built by `Macaw.Template.new/1` or `Macaw.Template.Layer.new/1` as the registry is built. A member that doesn't build has its faults at `[package, module | path]`; a name two templates or layers share, across packages, is `{:duplicate_template, name, [{module, package}, …]}`; a layer `on:` a template no listed package provides is `{:unknown_template, name}` at `[package, module, :on]`, and a template's `print:` naming no layer on it `{:unknown_layer, name}` at `[package, module, :print]`. `template(registry, name)` and `layer(registry, name)` answer `{:ok, value}` or `:error` by spelling, no atom made, and `templates/1` and `layers/1` list `{name, value}` in name order. Closed by default: a template whose package isn't listed is unknown.

  ```test:registry-templates
  a registry holds its packages' templates and layers by name, closed to unlisted packages, looked up by either spelling; a member that doesn't build, a name two share, a layer on an unknown template and a print naming no layer on its template are faults at once
  ```
- **Themes** ([11](11-themes.md#themes-runtime)): `new/2` and `new!/2` take `themes:`, the `%Macaw.Layers.Theme{}` values the host adds, and `from_config/1` reads them from the configuration. The registry holds the built-in themes, `"default"`, `"dark"`, `"color_safe"` and `"print"`, and those, and nothing else: closed by default, so the viewer's `theme` preference names a theme the host offers or none ([06 §3.6.1](06-pages.md#pages-surface-theme)). A theme's name is lower-case words, so its class and stylesheet can't be broken out of: an entry that isn't a theme is `{:type, :theme}` at `[:themes, i]`, a name that isn't words `{:type, :word}` at `[:themes, i, :name]`, a name two themes share, a built-in's among them, `{:duplicate_theme, name}` at `[:themes]`, and themes that aren't a list `{[:themes], {:type, :list}}`. `theme(registry, name)` answers `{:ok, theme}` or `:error` by spelling, no atom made, and `themes/1` lists `{name, theme}` in name order.

  ```test:registry-themes
  a registry holds the built-in themes and the host's by name, closed to any other, looked up by either spelling, and from_config reads them; a theme that isn't one, a name that isn't words and a name two share are faults at once
  ```
- **Hooks:** `hooks/1` is `Macaw.Component.Package.hooks/1` over the registry's packages, from which a host or `macaw_live` generates the module that registers them.

```test:registry-build
a registry built from packages holds their components by name, closed to unlisted packages, and looks names up by either spelling without making atoms
```

```test:registry-faults
a package's faults and a name two packages share are faults at once; new!/1 raises with every fault; hooks come from the listed packages
```

## 2. The conformance kit {#registry-kit}

Shipped in `lib/`, so any component or source author runs it, the way visualize's feed conformance kit works today. There is **one kit per contract** (the source kit in `macaw_data`, the component kit in `macaw_component`, the template and layer checks in `macaw`); adopters add checks to a kit as **check sets**, never a kit of their own (macaw_compose#22, R19).
- **Sources** are checked on the describe and fetch shapes, honest `served` facts, errors as values, the push handshake, and liveness.
- **Components** are checked by `macaw_component`'s kit, its twelve checks and its check sets, the **visual** check set among them, over a component's **fixture documents** ([macaw_component 04](https://github.com/dcoai/macaw_component/blob/main/spec/04-conformance.md#components-kit)).
- **Templates and layers:** the stacked-result rules ([06](06-pages.md#pages-templates)).
- **Adopters run it** in their own CI whenever `macaw_component` is present (visualize#946).

### 2.1 The template kit {#registry-template-kit}

**`Macaw.Template.Kit` checks a template and its registered layers** against the stacked-result rules ([06 §2.6](06-pages.md#pages-stack-validate)), so an author proves in a test that every page that may stack them gets a valid page. It is shipped in `lib/`, and it never raises: a template that fails is a value.

- **`Macaw.Template.Kit.check/3`**, of a registry, a template's name and options, stacks, each with `Macaw.Template.stack/3`:
  - the template alone;
  - the template with each registered layer on it alone, in name order;
  - each stack `stacks:` lists, a list of lists of layer names, the combinations a site uses;

  and each of them again with print. It answers `:ok`, or `{:error, failures}`, one `%{stack: names, print: boolean, faults: faults}` per stack that fails, in that order, its faults `stack/3`'s, each naming the layer at fault. A template the registry doesn't hold is the one failure of the stack `[template]`.
- **Check sets:** `sets:`, a list of modules implementing `Macaw.Template.Kit.Set`, whose `check(stacked)` answers the faults of a stacked result by the adopter's own rule, each naming its layer as `stack/3`'s do. A set runs on every stack that passes, so a check set adds rules and never a kit of its own. A set's faults are that stack's failure.
- `check/2` is `check/3` with no options. An option the kit doesn't take is `{[:opts, key], :unknown_key}`, `stacks:` that isn't a list of lists `{[:opts, :stacks], {:type, :stacks}}`, `sets:` that isn't a list of check sets `{[:opts, :sets], {:type, :sets}}`, options that aren't a keyword list `{[:opts], {:type, :keyword}}`, all at once, and a registry that isn't one `{[:registry], {:type, :registry}}`, each the one failure of no stack (`stack: []`).

```test:template-kit
the kit passes a good template and its layers alone, in the stacks given and in print; it fails a template with two mains, a layer that hides main and a stack whose order isn't its visual order, each failure naming its stack and the layer at fault; a check set's faults fail the stacks it judges; an unknown template and an unknown option are failures, never a raise
```
