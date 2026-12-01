# Surfex keeps the core's spec, tests and code aligned (spec/00 §4.1). Spec units are the
# spec's headings, identified by their `{#anchor}`; each carries its test hints. The core's
# first slice is built test first (#154); every other unit is deferred to its issue.
[
  sources: ["spec/*.md"],
  heading_ids: ~r/\{#(?<id>[a-z0-9-]+)\}\s*$/,
  tests: ["test/**/*_test.exs"],
  require: [code: [:implements, :excuses], test_hint: [:verifies]],
  adoption: :trust,
  # Type specs document the functions' contracts; the functions carry the relation
  # (a test can exercise a function, never a type).
  classes: [
    {"type", "types document the functions' contracts, which carry the relation"},
    {"index", "the package's root module: documentation that maps the library, no behavior"}
  ],
  rules: [
    %{class: "type", kinds: [:type]},
    %{class: "index", kinds: [:module], name: ~r/\AMacaw\z/}
  ],
  # Other libraries' modules the spec cites: real, outside this tree.
  known_external: %{
    "Macaw.Base" => "macaw_base, what every Macaw package shares, a library this one depends on",
    "Macaw.Layers" => "macaw_layers, a library this one depends on",
    "Macaw.Base.Fault" => "macaw_base's fault, its order, formatter and general words",
    "Macaw.Base.Names" => "macaw_base's names, read without making an atom",
    "Macaw.Base.Vocabulary" => "macaw_base's closed vocabularies",
    "Macaw.Base.Version" => "macaw_base's version lines, a document type's behavior",
    "Macaw.Base.Encoding.digest/1" => "macaw_base's digest, an areas layout's class",
    "Macaw.Layers.Words" => "macaw_layers' words for its own fault reasons (#486)",
    "Macaw.Layers.Words.words/1" => "macaw_layers' words, passed to a formatter as `words:`",
    "Macaw.Layers.Theme.default/0" => "macaw_layers' default theme",
    "Macaw.Layers.Fragment.stack/2" => "macaw_layers' cascade, which a template stack runs",
    "Macaw.Layers.Fragment.explain/2" => "macaw_layers' provenance of a stack",
    "Macaw.Layers.Use.mask/2" => "macaw_layers' mask, which a layer's mask applies",
    "Macaw.Layers.Url.Policy" =>
      "macaw_layers' URL policy, the host's to give a document's readers",
    "Macaw.Layers.Color.parse/1" => "macaw_layers' CSS color reader, the wire's color form",
    "Macaw.Layers.Color.to_css/1" => "macaw_layers' CSS color writer, persistence's color text",
    "Macaw.Data" => "macaw_data, a library this one depends on",
    "Macaw.Data.Event" => "macaw_data's interaction event",
    "Macaw.Data.Table.Chunk.version/1" =>
      "macaw_data's chunk version, a table row's content version reads (#439)",
    "Macaw.Data.Ops" => "macaw_data's operations reached by stored functions",
    "Macaw.Data.Bounded" => "macaw_data's bounded runner",
    "Macaw.Data.Derived.Engine" => "macaw_data's derived-source engine, a pure value",
    "Macaw.Data.Derived.Engine.source/3" =>
      "macaw_data's derived source read as a source, what a page's slot binds",
    "Macaw.Data.Derived.Engine.push/4" =>
      "macaw_data's engine shown its sources' deliveries, how a page's feeds mark",
    "Macaw.Data.Derived.Output" =>
      "macaw_data's derived source as a source, what a page pulse keeps for sources/2",
    "Macaw.Data.Parameter" => "macaw_data's parameter, the shape a page param takes",
    # The values the definition readers read and write (spec/15, #484), and the kernel's
    # adapter they read through.
    "Macaw.Data.Schema" => "macaw_data's schema, the term a schema document holds",
    "Macaw.Data.Schema.format_error/1" => "macaw_data's words for a schema's faults",
    "Macaw.Data.Derived" => "macaw_data's derived source, the term its document holds",
    "Macaw.Data.Derived.new/1" => "macaw_data's derived-source constructor, which judges a read",
    "Macaw.Data.Derived.format_error/1" => "macaw_data's words for a derived source's faults",
    "Macaw.Data.Source.Static" => "macaw_data's static source, the term its document holds",
    "Macaw.Data.Table" => "macaw_data's table, a static source's rows",
    "Macaw.Layers.Form" => "macaw_layers' JSON adapter, the derived source's form",
    "Macaw.Layers.Form.gates/3" => "macaw_layers' gates, every reader's bytes, depth and version",
    "Macaw.Layers.Form.read/3" => "macaw_layers' reader, which holds a judged value to a policy",
    "Macaw.Layers.Limits" => "macaw_layers' document limits",
    "Macaw.Layers.Tags" => "macaw_layers' tag table",
    "Macaw.Layers.Tags.escape/1" => "macaw_layers' escape of a `$` name",
    "Macaw.Layers.Version" => "macaw_layers' version line",
    "Macaw.Data.Parameter.check/1" => "macaw_data's parameter declaration check",
    "Macaw.Data.Parameter.validate/2" => "macaw_data's parameter validation",
    # Units as meaning and presentation, moved out of macaw_data (#478 steps 4 and 5, #487).
    "Macaw.Units" => "macaw_units, units as meaning, a library this one depends on",
    "Macaw.Units.Unit" => "macaw_units' UCUM codes",
    "Macaw.Units.Unit.symbol/2" => "macaw_units' display symbol, a heading's unit",
    "Macaw.Units.Currency" => "macaw_units' currency extension",
    "Macaw.Units.Quantity" => "macaw_units' fixed list of quantities and their facts",
    "Macaw.Units.Quantity.all/0" => "macaw_units' quantities, a schema's `quantity` words",
    "Macaw.Format" => "macaw_format, presentation, a library this one depends on",
    "Macaw.Format.parse/2" => "macaw_format's d3-format reader, which checks a design's format",
    "Macaw.Format.for_measure/2" => "macaw_format's default format of a measure",
    "Macaw.Format.Alias" => "macaw_format's aliases, the symbols a person types",
    "Macaw.Format.Locale" => "macaw_format's locale",
    "Macaw.Format.Quantity" => "macaw_format's families, unit systems and labels",
    "Macaw.Format.Quantity.systems/0" =>
      "macaw_format's unit systems, the values the units preference takes",
    "Macaw.Data.Source.describer/1" => "macaw_data's describe function",
    "Macaw.Data.Delivery.table/2" =>
      "macaw_data's delivery packed into its table, which fetch/2 does once (#381)",
    "Macaw.Data.Table.append/2" =>
      "macaw_data's append of a table's chunks, which an overlay's added rows join a delivery by (#453)",
    "Macaw.Data.Table.apply/2" =>
      "macaw_data's increment applied, which retracts an overlay's removed rows of other forms (#453)",
    "Macaw.Data.Table.fold_column/4" =>
      "macaw_data's packed-column fold, which the built-ins read columns by (macaw_data#317)",
    "Macaw.Data.Table.count_valid/2" =>
      "macaw_data's count of a column's present values, which a count reading reads (#411)",
    "Macaw.Data.Source.Order.sort_with/4" =>
      "macaw_data's order over items read by a function, the status grid's row indexes",
    "Macaw.Data.Source.Finish.ceiling/2" => "macaw_data's ceiling rule",
    "Macaw.Data.Source.Finish.finish/4" => "macaw_data's finishing",
    "Macaw.Data.Source.Request" => "macaw_data's request, what a reader asks its source",
    "Macaw.Data.Native.Kernels" => "macaw_data's native kernels, a rule 3 exception",
    "Macaw.Component" => "macaw_component, a library this one depends on",
    "Macaw.Component.budget/4" => "macaw_component's budget dispatch",
    "Macaw.Component.declarations/2" => "macaw_component's declarations dispatch",
    "Macaw.Component.Drawn.pick/1" => "macaw_component's drawn-state precedence",
    "Macaw.Component.kinds/0" => "macaw_component's kinds",
    "Macaw.Component.prepare/3" => "macaw_component's prepare dispatch (macaw_component#90)",
    "Macaw.Component.Package.components/1" => "macaw_component's package side",
    "Macaw.Component.Package.hooks/1" => "macaw_component's hooks of packages",
    "Macaw.Component.State.standard/0" => "macaw_component's standard state sources",
    "Macaw.Component.Declarations.event_paths/0" => "macaw_component's event paths (0.9.0)",
    "Macaw.Component.Client.event/3" =>
      "macaw_component's event wire (macaw_component#39, 0.9.0)",
    "Macaw.Component.Client.events/2" =>
      "macaw_component's many-row event builder (macaw_component#80)",
    "Macaw.Component.Slot.check/3" => "macaw_component's binding check",
    "Macaw.Component.Context.new/1" => "macaw_component's context, every field judged",
    "Macaw.Component.Context.validated/1" =>
      "macaw_component's context from judged parts, each cell's context (#409)",
    "Macaw.Component.Slot.resolve/3" => "macaw_component's binding resolution",
    "Macaw.Live" => "macaw_live, the LiveView runtime, a library above this one",
    "Macaw.Frame" => "macaw_frame, the visual components, a library beside this one (#334)",
    "Macaw.Draw" => "macaw_frame's drawing library (#334)",
    "Macaw.Plug" => "macaw_plug, a host library",
    "Macaw.Host" => "macaw_host, a host library",
    "Macaw.Auth" => "macaw_auth, a host library",
    "Macaw.Auth.Ash" => "macaw_auth_ash, a host library",
    "Macaw.Auth.viewer/1" => "macaw_auth's viewer for a host"
  },
  # Modules the spec names that the core doesn't have yet, each with its issue.
  documented_absences: %{
    {"Macaw.Edit", "spec/13-writes.md"} => "macaw_edit, a later library (spec/13)",
    {"Macaw.Edit", "spec/00-overview.md"} => "macaw_edit, a later library (spec/13)"
  },
  spec_classes: [
    {"orientation",
     "describes the family, its words, its order of work and its open questions; asserts nothing a test checks",
     files: ["spec/00-overview.md", "spec/01-vocabulary.md", "spec/14-open.md", "spec/README.md"]},
    {"moved", "a pointer to a section that moved to macaw_component, which verifies it there"},
    {"architecture",
     "says which library holds what; the libraries' own specs and tests hold the claims"},
    {"out-of-scope",
     "what v1 leaves out and why it stays possible; nothing in it is built or tested in v1"}
  ],
  # Units not built yet are deferred to their issue (`<!-- surfex: deferred #N -->`);
  # `mix surfex.status --issues` asks GitLab whether it is still open.
  issues: [
    command: ["glab", "issue", "view", "{n}", "--repo", "{project}", "-F", "json"],
    state: "state",
    project: "dco-tek/macaw/macaw"
  ]
]
