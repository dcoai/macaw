defmodule Macaw.Surface.Validated do
  @moduledoc """
  A surface that passed the static pass (spec/06 §3.4), and what rendering needs of it:
  each cell's component module, validated settings and declarations, and each slot's
  source, description, resolved binding (`Slot.resolve/3`) and request params; `layout` the
  layout module and its checked options, from the host's registry; `order` is the cells
  in reading order.

  Where state is bound is held here (spec/03 §1.4), so nothing walks the document again:
  a cell's `bound` is its settings bound to state, `%{param => state}`, and its `actions`
  its actions; a slot's `bound` is its request params bound to state, and a slot bound to
  a state source has `{:state, name}` as its source. A container cell's `panes` are its
  panes as built (spec/05 §5.1), by their surfaces' names, `nil` for any other cell.

  A cell's `settings` are its stack (spec/07 §1.2): the preset it names, if any, then its
  own settings, judged as one; its `stack` is what that stack is made of, `%{preset, own}`,
  from which `Macaw.Surface.explain_settings/2` builds its layers when it is asked, the
  component's defaults among them, never on a validation (#418).

  A cell's component's default actions are resolved here (spec/03 §1.3): each that applies
  gives the cell a per-cell state `<cell>.<param>`, the parameter bound to it and the
  action setting it, so a cell's `bound` and `actions` are its explicit wiring. `state` is
  every state source of the surface, its declared ones and the per-cell ones, by name.

  `readers` is each state's readers by its name, and each changed source's under
  `{:overlay, source}` (spec/13 §3.3), built here once (spec/03 §1.5): the
  slots a change of it fetches again and the cells it renders again, in reading order, so
  `Macaw.State.affected/2` reads the changed names' entries and walks nothing.

  `identities` is each cell the selection is handed to (spec/03 §1.7, §1.7.7), a cell
  whose slots' sources declare identity fields, `:contained` (through `bound/3`) or
  `:pure` (in its context): its identity fields by their canonical names through the
  surface's `links` (spec/03 §7), `%{cell => %{canonical => [field]}}`, each list in name
  order.

  `events` is each cell by its instance id with what reading and applying its events
  needs (spec/03 §1.6), built here once: its declared events, the standard states it
  writes, its actions, and the type of each field its slots' schemas agree on. So
  `Macaw.State.event/3` reads the one cell an event names, at the same cost on any number
  of cells.

  `exports` is every export of the surface and its cells by name, each the name of the
  state it makes public (spec/03 §5.1), judged against the state the surface holds.

  `rendering` is what each cell's render reads that no env changes (spec/06 §3.6), by its
  name, built here once: its instance id, its layout's classes, and its context's
  `bindings` and `schemas`, each slot's resolved binding and its source's schema, and
  `prepared`, what its component's `prepare/2` built for the placement with what it was
  built from. So a render rebuilds none of them per call.

  `themes` is the host's registry's themes by name (spec/12 §1.1), so a render resolves the
  viewer's `theme` preference (spec/03 §1.7.3) with no registry in hand.

  A control cell's `choices` are the states it offers (spec/05 §6.7, `Macaw.Control`), each
  `%{key, state}`, `nil` for any other cell; `offered` is the `values_from` states among
  them, in name order, whose legal values a render reads when the host gives none.

  `changes` is each source a cell's `add` or `remove` action changes (spec/13 §3), by its
  name, `%{description:, cells:}`: the description its slots read it by, and the cells
  whose actions change it, in reading order. Its readers are in `readers` under
  `{:overlay, source}`.

  Rendering takes only a validated surface, so nothing renders that hasn't passed.
  """

  alias Macaw.Component
  alias Macaw.Data.Parameter
  alias Macaw.Data.Source
  alias Macaw.Data.Source.Description
  alias Macaw.Layers.Fault
  alias Macaw.{Layout, Registry, Surface}
  alias Macaw.Surface.{Defaults, Exports, Links, Prepared, Sources}
  alias Macaw.Component.Slot

  @standard Macaw.State.standard()
  @preferences Macaw.State.preferences()

  @enforce_keys [
    :surface,
    :cells,
    :layout,
    :order,
    :state,
    :readers,
    :identities,
    :events,
    :rendering
  ]
  defstruct [
    :surface,
    :cells,
    :layout,
    :order,
    :state,
    :readers,
    :identities,
    :events,
    :rendering,
    exports: %{},
    themes: %{},
    offered: [],
    changes: %{}
  ]

  @type rendering :: %{
          instance: String.t(),
          classes: String.t(),
          bindings: %{String.t() => map()},
          schemas: %{String.t() => Macaw.Data.Schema.t()},
          prepared: {map(), tuple(), term()} | nil
        }

  @type slot :: %{
          source: String.t() | {:state, String.t()},
          description: Description.t(),
          fields: map(),
          params: map(),
          bound: %{String.t() => String.t()}
        }

  @type cell :: %{
          module: module(),
          kind: Component.kind(),
          panes: [Macaw.Surface.Cell.pane(), ...] | nil,
          shows: boolean(),
          settings: map(),
          stack: %{preset: Macaw.Preset.t() | nil, own: map()},
          declarations: Component.Declarations.t(),
          slots: %{String.t() => slot()},
          bound: %{String.t() => String.t()},
          actions: [Macaw.Surface.Cell.action()],
          choices: [%{key: String.t() | nil, state: String.t()}] | nil
        }

  @type t :: %__MODULE__{
          surface: Surface.t(),
          cells: %{String.t() => cell()},
          layout: {module(), term()},
          order: [String.t()],
          state: %{String.t() => Macaw.State.Source.t()},
          readers: %{(String.t() | {:overlay, String.t()}) => map()},
          identities: %{String.t() => %{String.t() => [String.t(), ...]}},
          events: %{String.t() => map()},
          rendering: %{String.t() => rendering()},
          exports: %{String.t() => String.t()},
          themes: %{String.t() => Macaw.Layers.Theme.t()},
          offered: [String.t()],
          changes: %{String.t() => %{description: Description.t(), cells: [String.t(), ...]}}
        }

  @doc false
  # The static pass: every fault at once, by path from the surface.
  @spec validate(Surface.t(), Registry.t(), %{String.t() => {Source.t(), term()}}) ::
          {:ok, t()} | {:error, [Fault.t(), ...]}
  def validate(surface, registry, sources, placement \\ [])

  def validate(%Surface{}, %Registry{}, sources, _placement)
      when not is_map(sources) or is_struct(sources),
      do: {:error, [{[:sources], {:type, :map}}]}

  def validate(%Surface{} = surface, %Registry{} = registry, sources, placement) do
    case placement(placement) do
      {:ok, placement} -> validate_placed(surface, registry, sources, placement)
      {:error, faults} -> {:error, faults}
    end
  end

  # Where the surface is placed (spec/06 §2.6): the kind a cell naming none takes, and the
  # kinds the place allows.
  defp placement(opts) do
    kinds = Component.kinds()

    if is_list(opts) and Keyword.keyword?(opts) do
      unknown =
        for {key, _} <- opts, key not in [:kind, :kinds], do: {[:placement, key], :unknown_key}

      kind = Keyword.get(opts, :kind, :content)
      allowed = Keyword.get(opts, :kinds, kinds)

      faults =
        unknown ++
          if(kind in kinds, do: [], else: [{[:placement, :kind], {:enum, kinds}}]) ++
          if(match?([_ | _], allowed) and Enum.all?(allowed, &(&1 in kinds)),
            do: [],
            else: [{[:placement, :kinds], {:type, :kinds}}]
          )

      if faults == [],
        do: {:ok, %{kind: kind, kinds: allowed}},
        else: {:error, Fault.sort(faults)}
    else
      {:error, [{[:placement], {:type, :keyword}}]}
    end
  end

  defp validate_placed(surface, registry, sources, placement) do
    # The surface's declared state, its variables among it (spec/03 §1.7.2).
    declared = Map.merge(surface.state, Macaw.Surface.Variables.sources(surface.variables))
    described = describe(surface, declared, sources)

    # A cell's faults go onto a list held newest first, reversed once.
    {cells, per_cell, faults} =
      Enum.reduce(surface.cells, {%{}, %{}, []}, fn {name, cell}, {acc, per_cell, faults} ->
        case cell(name, cell, registry, described, declared, placement) do
          {:ok, built, state} -> {Map.put(acc, name, built), Map.merge(per_cell, state), faults}
          {:error, more} -> {acc, per_cell, Enum.reverse(more, faults)}
        end
      end)

    faults = Enum.reverse(faults)

    {layout, placement} = layout(surface, registry)
    links = Links.faults(surface.links, for({_name, {:ok, d}} <- described, do: d))
    {all, _twice} = Exports.all(surface.exports, surface.cells)
    {exports, export_faults} = Exports.validate(all, Map.merge(declared, per_cell))

    from = values_from_faults(declared, described)

    case Fault.sort(placement ++ faults ++ links ++ export_faults ++ from) do
      [] ->
        {module, options} = layout
        order = module.order(surface.cells, options)
        identities = identities(cells, surface.links)
        changes = changed_sources(cells, order)

        Prepared.build(%__MODULE__{
          surface: surface,
          cells: cells,
          layout: layout,
          order: order,
          state: Map.merge(declared, per_cell),
          readers:
            Map.merge(
              Macaw.State.Bound.readers(order, cells, identities),
              overlay_readers(changes, cells, order)
            ),
          changes: changes,
          identities: identities,
          events: Macaw.State.Wire.cells(surface.name, cells),
          rendering: rendering(surface, cells, layout),
          exports: exports,
          themes: registry.themes,
          offered: offered(cells, declared)
        })

      all ->
        {:error, all}
    end
  end

  # What each cell's render reads that no env changes (spec/06 §3.6): its instance id, its
  # layout's classes, and its context's bindings and schemas; its prepared data is put in
  # once the surface is built (`Macaw.Surface.Prepared.build/1`).
  defp rendering(surface, cells, {module, options}) do
    Map.new(cells, fn {name, cell} ->
      {name,
       %{
         instance: "#{surface.name}-#{name}",
         classes: module.classes(Map.fetch!(surface.cells, name).place, options),
         bindings: Map.new(cell.slots, fn {slot, %{fields: fields}} -> {slot, fields} end),
         schemas: Map.new(cell.slots, fn {slot, %{description: d}} -> {slot, d.schema} end),
         prepared: nil
       }}
    end)
  end

  # The `values_from` states the surface's controls offer (spec/05 §6.7), in name order,
  # each once: the names a render reads the legal values of when the host gives none.
  defp offered(cells, declared) do
    offered =
      for {_name, %{choices: [_ | _] = choices}} <- cells,
          %{state: state} <- choices,
          match?({:ok, %{values_from: from}} when from != nil, Map.fetch(declared, state)),
          uniq: true,
          do: state

    Enum.sort(offered)
  end

  # Each cell the selection is handed to (spec/03 §1.7, §1.7.7): a contained cell through
  # `bound/3`, a pure one in its context; its slots' identity fields grouped by their
  # canonical names through the links.
  defp identities(cells, links) do
    for {name, cell} <- cells,
        fields =
          for(
            {_slot, %{description: %{schema: schema}}} <- cell.slots,
            {field, %{identity: true}} <- schema.fields,
            uniq: true,
            do: field
          ),
        fields != [],
        into: %{} do
      {name,
       fields
       |> Enum.sort()
       |> Enum.group_by(&Links.canonical(links, &1))}
    end
  end

  # The surface's layout from the host's registry, and its placement faults (spec/06 §3.3).
  # A built-in layout judged the options and places when the surface was built; one only
  # the registry knows judges them here. A layout the registry lacks is `{:unknown,
  # :layout}`, and nothing is placed.
  defp layout(surface, registry) do
    {:ok, {name, given}} = Layout.split(surface.layout)

    builtin? = Layout.builtin(name) != nil

    with {:ok, module} <- Registry.layout(registry, name),
         {:ok, options} <- module.options(given) do
      faults =
        if builtin?,
          do: module.faults(surface.cells, options),
          else: Layout.judge(module, options, surface.cells)

      {{module, options}, faults}
    else
      :error ->
        {nil, [{[:layout], {:unknown, :layout}}]}

      # Options that fail still leave the places to judge (a built-in's were judged when
      # the surface was built).
      {:error, faults} ->
        {:ok, module} = Registry.layout(registry, name)
        places = if builtin?, do: [], else: elem(Layout.places(module, surface.cells), 1)
        {nil, faults ++ places}
    end
  end

  # Each source a cell binds, described once, without a viewer.
  defp describe(surface, declared, sources) do
    names =
      for {_name, cell} <- surface.cells,
          %{source: source} <- Map.values(cell.slots) ++ List.wrap(cell.source),
          is_binary(source),
          uniq: true,
          do: source

    names = Enum.uniq(names ++ for({_s, from} <- values_from(declared), do: elem(from, 0)))
    Map.new(names, &{&1, described(Sources.entry(sources, &1))})
  end

  # The surface's state sources with legal values from data, each `{name, {source,
  # field}}` (spec/03 §1.7).
  defp values_from(state) do
    for {name, %{values_from: from}} <- state, from != nil do
      [source, field] = String.split(from, ".")
      {name, {source, field}}
    end
  end

  # The static pass over `values_from` (spec/07 §2.1): its source is one of the host's and
  # describes the field, of the state's type. Its values are the request-time check's.
  defp values_from_faults(state, described) do
    for {name, {source, field}} <- values_from(state),
        reason = values_from_fault(Map.fetch!(described, source), source, field, state[name]),
        reason != nil,
        do: {[:state, name, :values_from], reason}
  end

  defp values_from_fault({:ok, %Description{schema: schema}}, _source, field, state) do
    case Map.fetch(schema.fields, field) do
      :error -> {:unknown_field, field}
      {:ok, %{type: type}} when type == state.type -> nil
      {:ok, %{type: type}} -> {:field_type, field, type, state.type}
    end
  end

  defp values_from_fault(:unknown, source, _field, _state), do: {:unknown_source, source}
  defp values_from_fault(:malformed, source, _field, _state), do: {:bad_source, source}
  defp values_from_fault({:error, reason}, _source, _field, _state), do: {:describe, reason}

  defp described({:ok, source, context}), do: Source.describe(source, context)
  defp described(absent_or_malformed), do: absent_or_malformed

  # Each check runs on what it needs (spec/06 §3.4), so one failure never hides another:
  # a binding's source and params need only the cell; the kind and settings the component;
  # which slots exist and each binding's fields the configured declarations. Checks a failed
  # prerequisite rules out are reported as {:unchecked, prerequisite}, never skipped silently.
  defp cell(name, cell, registry, described, state, placement) do
    path = [:cells, name]
    # A cell with panes is a container wherever it sits (spec/05 §5.1).
    kind = cell.kind || if(cell.panes, do: :container, else: placement.kind)

    allowed =
      if kind in placement.kinds,
        do: [],
        else: [{path ++ [:kind], {:kind_not_allowed, kind, placement.kinds}}]

    {preset, preset_faults} = preset(path, cell, registry)
    own = cell.settings
    # One stack, inline or referenced (spec/07 §1): the preset, then the cell's own settings.
    cell = %{cell | kind: kind, settings: Macaw.Preset.stack(preset, own)}
    {bindings, binding_faults} = bindings(path, cell, described, state)
    {bound, literal} = bound_settings(cell.settings)

    unknown =
      for {param, name} <- bound,
          {:unknown, f} <- [known(state, name, path ++ [:settings, param])],
          do: f

    # The component's parameters, read once for the cell (#418).
    {configured, parameters, faults} =
      case Registry.component(registry, cell.component) do
        {:ok, module} ->
          {:ok, parameters} = Component.parameters(module)

          {configured, faults} =
            configured(path, module, parameters, %{cell | settings: literal}, bound, state)

          {configured, parameters, faults}

        :error ->
          {:unchecked, nil, [{path ++ [:component], {:unknown_component, cell.component}}]}
      end

    {built, slot_faults} =
      case cell.source do
        nil -> slots(path, cell, configured, bindings)
        _binding -> shorthand(path, cell, configured, bindings)
      end

    actions = cell.actions || []
    action_faults = actions(path, actions, configured, state) ++ changes(path, actions, described)
    {choices, choice_faults} = choices(path, actions, configured, state)
    {defaults, default_faults} = defaults(name, cell, configured, state, parameters)
    pane_faults = panes(path, kind, cell.panes, configured)

    case allowed ++
           preset_faults ++
           pane_faults ++
           binding_faults ++
           unknown ++
           faults ++
           slot_faults ++
           action_faults ++
           choice_faults ++
           default_faults do
      [] ->
        {:ok,
         Map.merge(built, %{
           kind: kind,
           panes: cell.panes,
           # Whether a container's module chooses its shown panes (`shown/2`), read once
           # here rather than on every render (#414).
           shows: kind == :container and Macaw.Container.shows?(built.module),
           # What `Macaw.Surface.explain_settings/2` builds the settings' layers from,
           # when it is asked (#418): the preset and the cell's own settings.
           stack: stack(preset, own),
           bound: Map.merge(bound, defaults.bound),
           actions: actions ++ defaults.actions,
           # A control's choices (spec/05 §6.7), `nil` for any other cell.
           choices: choices
         }), defaults.state}

      all ->
        {:error, all}
    end
  end

  # The preset a cell's settings stack over (spec/07 §1): `nil` for inline settings; one
  # the registry doesn't hold, or that holds another component's settings, is a fault at
  # the cell's `preset`, and its settings are the cell's own.
  defp preset(_path, %{preset: nil}, _registry), do: {nil, []}

  defp preset(path, %{preset: name, component: component}, registry) do
    case Registry.preset(registry, name) do
      {:ok, %{component: ^component} = preset} ->
        {preset, []}

      {:ok, other} ->
        {nil, [{path ++ [:preset], {:preset_component, name, other.component}}]}

      :error ->
        {nil, [{path ++ [:preset], {:unknown_preset, name}}]}
    end
  end

  @doc false
  # The layers of a validated cell's settings stack, lowest first, each holding its literal
  # settings (spec/07 §1.2), built when `Macaw.Surface.explain_settings/2` asks: a setting
  # bound to state is the state's (spec/03 §1.4), named in the cell's `bound`.
  @spec layers(cell()) :: [{Macaw.Preset.layer(), map()}, ...]
  def layers(%{module: module, stack: %{preset: preset, own: own}}),
    do: Macaw.Preset.layers(parameter_defaults(module), preset, own)

  # The preset and the cell's own settings, each with its literal settings alone: a cell
  # whose default bindings are written out holds the stack it held.
  defp stack(preset, own) do
    %{preset: preset && %{preset | settings: literal(preset.settings)}, own: literal(own)}
  end

  defp literal(settings), do: Map.reject(settings, &match?({_param, {:state, _name}}, &1))

  # A component's parameters' defaults by name, the lowest layer of its settings.
  defp parameter_defaults(module) do
    {:ok, parameters} = Component.parameters(module)
    for {name, %{default: default}} <- parameters, into: %{}, do: {name, default}
  end

  # A container cell's panes (spec/05 §5.1): a container has them, a cell of another kind
  # has none, and their count is one the container takes. Their surfaces are the page's.
  defp panes(path, :container, nil, _configured), do: [{path ++ [:panes], :required}]
  defp panes(_path, _kind, nil, _configured), do: []

  defp panes(path, :container, panes, {module, _settings, _declarations}) do
    {min, max} = Macaw.Container.counts(module)
    n = length(panes)

    if n >= min and (max == :infinity or n <= max),
      do: [],
      else: [{path ++ [:panes], {:pane_count, min, max}}]
  end

  defp panes(_path, :container, _panes, _unchecked), do: []
  defp panes(path, kind, _panes, _configured), do: [{path ++ [:panes], {:panes_kind, kind}}]

  # The component's default actions for the cell (spec/03 §1.3), resolved once its
  # declarations are known; a cell with per-cell state and a numbered derived name is
  # refused, since reordering the list would move the state to another cell.
  defp defaults(name, cell, {module, _settings, declarations}, state, parameters) do
    case Defaults.resolve(name, cell, module, declarations, state, parameters) do
      {:ok, %{bound: bound} = defaults} when bound != %{} ->
        if Macaw.Surface.numbered?(name, cell),
          do: {defaults, [{[:cells, name], {:name_required, :implicit_state}}]},
          else: {defaults, []}

      {:ok, defaults} ->
        {defaults, []}

      {:error, faults} ->
        {Defaults.none(), for({p, r} <- faults, do: {[:cells, name | p], r})}
    end
  end

  defp defaults(_name, _cell, _unchecked, _state, _parameters), do: {Defaults.none(), []}

  # The settings bound to state, `%{param => state}`, and the rest (spec/03 §1.4).
  defp bound_settings(settings) do
    {bound, literal} = Enum.split_with(settings, &match?({_param, {:state, _name}}, &1))
    {Map.new(bound, fn {param, {:state, name}} -> {param, name} end), Map.new(literal)}
  end

  # Whether a surface has a state source by the name: declared, standard, or unknown.
  # A `:local` source is the browser's, never held on the server, so nothing here may read
  # or write it (spec/03 §2.1).
  defp known(state, name, path) do
    case Map.fetch(state, name) do
      {:ok, %{scope: :local}} -> {:unknown, {path, {:local_state, name}}}
      {:ok, source} -> {:declared, source}
      :error when name in @standard -> :standard
      :error when name in @preferences -> :preference
      :error -> {:unknown, {path, {:unknown_state, name}}}
    end
  end

  # A state source's type and legal values: a declared one's, or a standard one's type.
  defp state_shape({:declared, source}, _name), do: {source.type, source.values}
  defp state_shape(:standard, name), do: {Macaw.State.standard_type(name), nil}

  # A preference's shape where a parameter may bind it (spec/03 §1.7.3): a theme's and a
  # zone's names are text, units a category of the unit systems; shortcuts bind nothing.
  defp state_shape(:preference, "units"), do: {:category, Macaw.Data.Quantity.systems()}
  defp state_shape(:preference, "shortcuts"), do: {:shortcuts, nil}
  defp state_shape(:preference, _theme_or_zone), do: {:text, nil}

  # The kind, settings and declarations of a known component. Its settings are judged with
  # each bound parameter left out, so at its default: a binding never changes the page's
  # shape (spec/03 §1.4). Each binding is judged against the parameter it binds.
  defp configured(path, module, parameters, cell, bound, state) do
    {:ok, info} = Component.info(module)

    kind =
      if cell.kind in info.kinds,
        do: [],
        else: [{path ++ [:kind], {:kind_not_offered, cell.kind, info.kinds}}]

    binding = bound_faults(path, parameters, bound, state)

    case {Component.declarations(module, cell.settings),
          Component.settings(module, cell.settings)} do
      {{:ok, declarations}, {:ok, settings}} ->
        {{module, settings, declarations}, kind ++ binding}

      {{:error, faults}, _settings} ->
        {:unchecked_settings,
         kind ++ binding ++ for({p, r} <- faults, do: {path ++ [:settings | p], r})}
    end
  end

  # A setting bound to a known state: the parameter must be bindable, of the state's type,
  # and, when it has legal values, the state's values all among them.
  defp bound_faults(path, parameters, bound, state) do
    for {param, name} <- bound,
        shape = known(state, name, nil),
        not match?({:unknown, _}, shape),
        fault = setting_fault(Map.get(parameters, param), param, name, shape),
        fault != nil,
        do: {path ++ [:settings, param], fault}
  end

  defp setting_fault(parameter, param, name, shape) do
    {type, values} = state_shape(shape, name)

    cond do
      not (is_map(parameter) and Map.get(parameter, :bindable) == true) ->
        {:not_bindable, param}

      # A parameter holds one value; a `multi` state several (spec/03 §1.7).
      match?({:declared, %{multi: true}}, shape) ->
        {:multi_state, name}

      type != parameter.type ->
        {:state_type, name, type, parameter.type}

      Map.get(parameter, :values) != nil and
          (values == nil or not Enum.all?(values, &(&1 in parameter.values))) ->
        {:state_values, name}

      true ->
        nil
    end
  end

  # A `set` of an unknown state, or of a mirror, whose value only its export changes
  # (spec/03 §5.2).
  defp set_faults({:unknown, fault}, _name, _at), do: [fault]
  defp set_faults({:declared, %{from: {:export, _, _}}}, name, at), do: [{at, {:mirrored, name}}]
  defp set_faults(_known, _name, _at), do: []

  # A named state a reset takes back (spec/03 §1.3): one of the surface's, held, and of a
  # scope a reset may take back. A visit's and a shared state are another's to hold, never
  # a view's, so a reset refuses them even when named; a mirror is the export's, put by
  # the page.
  defp reset_faults({:unknown, fault}, _name, _at), do: [fault]

  defp reset_faults({:declared, %{from: {:export, _, _}}}, name, at),
    do: [{at, {:mirrored, name}}]

  defp reset_faults({:declared, %{scope: scope}}, _name, at) when scope in [:session, :shared],
    do: [{at, {:reset_scope, scope}}]

  defp reset_faults(_known, _name, _at), do: []

  # A cell's `add` and `remove` actions (spec/13 §3): each names a source the surface's
  # slots read, whose schema declares an identity, so its rows can be told apart.
  defp changes(path, actions, described) do
    for {action, i} <- Enum.with_index(actions),
        effect <- [:add, :remove],
        source = Map.get(action, effect),
        source != nil,
        reason = change_fault(Map.get(described, source, :unread), source),
        reason != nil,
        do: {path ++ [:actions, i, effect], reason}
  end

  defp change_fault({:ok, %Description{schema: schema}}, source) do
    if Macaw.Data.Schema.identity(schema) == [], do: {:no_identity, source}
  end

  defp change_fault(:unread, source), do: {:unknown_source, source}
  defp change_fault(:unknown, source), do: {:unknown_source, source}
  defp change_fault(:malformed, source), do: {:bad_source, source}
  defp change_fault({:error, reason}, _source), do: {:describe, reason}

  @doc false
  # The sources a surface's `add` and `remove` actions change (spec/13 §3), each
  # `%{description:, cells:}`: its description, and the cells whose actions change it, in
  # reading order.
  @spec changed_sources(%{String.t() => cell()}, [String.t()]) :: %{String.t() => map()}
  def changed_sources(cells, order) do
    for name <- order,
        action <- Map.fetch!(cells, name).actions,
        effect <- [:add, :remove],
        source = Map.get(action, effect),
        source != nil do
      {source, name}
    end
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {source, changers} ->
      description =
        Enum.find_value(order, fn name ->
          Enum.find_value(Map.fetch!(cells, name).slots, fn
            {_slot, %{source: ^source, description: description}} -> description
            _other -> nil
          end)
        end)

      {source, %{description: description, cells: Enum.uniq(changers)}}
    end)
  end

  # Each changed source's readers (spec/13 §3.4), under `{:overlay, source}`: every slot
  # reading the source fetches again, and its cell and each cell changing it renders, so
  # `Macaw.State.affected/2` answers an overlay's change as it answers a state's.
  defp overlay_readers(changes, cells, order) do
    place = order |> Enum.with_index() |> Map.new()

    Map.new(changes, fn {source, %{cells: changers}} ->
      fetch =
        for {name, i} <- Enum.with_index(order),
            {{slot, %{source: ^source}}, j} <-
              Map.fetch!(cells, name).slots |> Enum.sort() |> Enum.with_index(),
            do: {{i, j}, {name, slot}}

      render =
        (for({_place, {name, _slot}} <- fetch, do: name) ++ changers)
        |> Enum.uniq()
        |> Enum.map(&{Map.fetch!(place, &1), &1})
        |> Enum.sort()

      {{:overlay, source}, %{fetch: Enum.sort(fetch), render: render}}
    end)
  end

  # A cell's actions (spec/03 §1.3): each `set` names a state source, which needs only the
  # surface; each `on` an event the component declares, which needs its declarations. A
  # cell whose declarations can't be had has its actions unchecked, as its slots do.
  defp actions(_path, [], _configured, _state), do: []

  defp actions(path, actions, configured, state) do
    at = path ++ [:actions]

    sets =
      for {action, i} <- Enum.with_index(actions),
          Map.has_key?(action, :set),
          f <- set_faults(known(state, action.set, at ++ [i, :set]), action.set, at ++ [i, :set]),
          do: f

    resets =
      for {%{reset: [_ | _] = names}, i} <- Enum.with_index(actions),
          {name, j} <- Enum.with_index(names),
          f <- reset_faults(known(state, name, at ++ [i, :reset, j]), name, at ++ [i, :reset, j]),
          do: f

    ons =
      case configured do
        {_module, _settings, declarations} ->
          for {action, i} <- Enum.with_index(actions),
              not Component.Declarations.emits?(declarations, action.on),
              do: {at ++ [i, :on], {:undeclared, action.on}}

        :unchecked ->
          [{at, {:unchecked, :component}}]

        :unchecked_settings ->
          [{at, {:unchecked, :settings}}]
      end

    sets ++ resets ++ ons
  end

  # A control's choices (spec/05 §6.7, `Macaw.Control`): each `set` action on the event it
  # chooses with, in declared order, `%{key, state}`, the key of the event's value it
  # reads (`nil` for the value itself) and the state it sets. Each must read the value or
  # one key of it, every choice of a control alike and each key once, and set a state
  # whose legal values can be offered: a declared one holding one value, with closed
  # `values` or `values_from`, or the `theme` preference, offered the registry's themes.
  # A control with no choice is `{:no_choices, event}` at its actions. `nil` for a cell
  # that isn't a control, and for one whose component can't be had, whose actions are
  # unchecked already.
  defp choices(path, actions, {module, _settings, _declarations}, state) do
    if Macaw.Control.control?(module) do
      event = module.chooses()
      at = path ++ [:actions]

      found =
        for {%{on: ^event, set: name, value: value}, i} <- Enum.with_index(actions),
            do: {i, name, choice_key(value)}

      keys = for {_i, _name, {:ok, key}} <- found, do: key

      faults =
        for {i, name, key} <- found,
            fault <-
              choice_faults(at ++ [i], name, key, keys, known(state, name, at ++ [i, :set])),
            do: fault

      faults = if found == [], do: [{at, {:no_choices, event}}], else: faults

      {for({_i, name, {:ok, key}} <- found, do: %{key: key, state: name}), faults}
    else
      {nil, []}
    end
  end

  defp choices(_path, _actions, _unchecked, _state), do: {nil, []}

  defp choice_key({:event, :value}), do: {:ok, nil}
  defp choice_key({:event, [:value, key]}) when is_binary(key), do: {:ok, key}
  defp choice_key(_path), do: :error

  defp choice_faults(at, name, key, keys, known) do
    value =
      case key do
        :error ->
          [{at ++ [:value], {:type, :choice}}]

        {:ok, key} ->
          mixed = key != nil and nil in keys
          twice = Enum.count(keys, &(&1 == key)) > 1 or (key == nil and length(keys) > 1)
          if mixed or twice, do: [{at ++ [:value], {:type, :choice}}], else: []
      end

    value ++ offered_faults(known, name, at ++ [:set])
  end

  # Whether a state's legal values can be offered: its unknown-state fault is the set's own.
  defp offered_faults({:unknown, _fault}, _name, _at), do: []
  defp offered_faults({:declared, %{multi: true}}, name, at), do: [{at, {:multi_state, name}}]
  defp offered_faults({:declared, %{values: [_ | _]}}, _name, _at), do: []
  defp offered_faults({:declared, %{values_from: from}}, _name, _at) when from != nil, do: []
  defp offered_faults(:preference, "theme", _at), do: []
  defp offered_faults(_known, name, at), do: [{at, {:no_choices, name}}]

  # A cell's source shorthand (spec/06 §3.2) binds its component's one slot: checked as
  # that slot's binding would be, its faults at the cell's own keys (`[:cells, name,
  # :fields | p]`). A component with no slot or several is `{:ambiguous_slot, slots}`.
  defp shorthand(path, cell, {_module, _settings, declarations} = configured, bindings) do
    case Map.keys(declarations.slots) do
      [slot] ->
        bound = %{cell | slots: %{slot => cell.source}, source: nil}
        at = path ++ [:slots, slot]

        {built, faults} =
          slots(path, bound, configured, Map.new(bindings, fn {_none, b} -> {slot, b} end))

        {built, for({p, r} <- faults, do: {unslot(p, at, path), r})}

      slots ->
        {nil, [{path ++ [:source], {:ambiguous_slot, Enum.sort(slots)}}]}
    end
  end

  defp shorthand(path, _cell, :unchecked, _bindings),
    do: {nil, [{path ++ [:source], {:unchecked, :component}}]}

  defp shorthand(path, _cell, :unchecked_settings, _bindings),
    do: {nil, [{path ++ [:source], {:unchecked, :settings}}]}

  defp unslot(path, at, cell) do
    if List.starts_with?(path, at), do: cell ++ Enum.drop(path, length(at)), else: path
  end

  # Each binding's source and params, which need no component; the shorthand's at the
  # cell's own keys, under no slot name until validation gives it one.
  defp bindings(path, %{source: %{} = binding}, described, state) do
    case binding(path, binding, described, state) do
      {:ok, built, faults} -> {%{nil => built}, faults}
      {:error, faults} -> {%{}, faults}
    end
  end

  defp bindings(path, cell, described, state) do
    {built, faults} =
      Enum.reduce(cell.slots, {%{}, []}, fn {slot, binding}, {acc, faults} ->
        case binding(path ++ [:slots, slot], binding, described, state) do
          {:ok, built, more} -> {Map.put(acc, slot, built), Enum.reverse(more, faults)}
          {:error, more} -> {acc, Enum.reverse(more, faults)}
        end
      end)

    {built, Enum.reverse(faults)}
  end

  defp slots(path, cell, {module, settings, declarations}, bindings) do
    declared = declarations.slots

    unbound =
      for slot <- Map.keys(declared),
          not Map.has_key?(cell.slots, slot),
          do: {path ++ [:slots, slot], :unbound}

    unknown =
      for slot <- Map.keys(cell.slots),
          not Map.has_key?(declared, slot),
          do: {path ++ [:slots, slot], :unknown_slot}

    fields =
      for {slot, %{description: description, fields: given}} <- bindings,
          Map.has_key?(declared, slot),
          {p, r} <- fields(declared[slot], description, given),
          do: {path ++ [:slots, slot, :fields | p], r}

    case unbound ++ unknown ++ fields do
      [] ->
        # Each binding resolved (`Slot.resolve/3`): the field each role reads, an unbound
        # window role's window field included. The cell's context carries it (§3.6). Every
        # binding here passed `Slot.check/3`, where resolution can't fail, so the raise is
        # asked for by name.
        slots =
          Map.new(bindings, fn {slot, built} ->
            resolved = Slot.resolve!(declared[slot], built.description.schema, built.fields)
            {slot, %{built | fields: resolved}}
          end)

        {%{module: module, settings: settings, declarations: declarations, slots: slots}, []}

      faults ->
        {nil, faults}
    end
  end

  defp slots(_path, cell, unchecked, _bindings) when cell.slots == %{} and is_atom(unchecked),
    do: {nil, []}

  defp slots(path, _cell, :unchecked, _bindings),
    do: {nil, [{path ++ [:slots], {:unchecked, :component}}]}

  defp slots(path, _cell, :unchecked_settings, _bindings),
    do: {nil, [{path ++ [:slots], {:unchecked, :settings}}]}

  defp fields(declared, description, given) do
    case Slot.check(declared, description.schema, given) do
      :ok -> []
      {:error, faults} -> faults
    end
  end

  # A slot bound to a state source (spec/03 §1.4) is read as one: its schema one field
  # named as the state, of its type. Only a declared state can be; a standard one has no
  # table shape.
  defp binding(path, %{source: {:state, name}} = binding, _described, state) do
    case known(state, name, path ++ [:source]) do
      {:unknown, fault} ->
        {:error, [fault]}

      standard when standard in [:standard, :preference] ->
        {:error, [{path ++ [:source], {:standard, name}}]}

      {:declared, source} ->
        {:ok, schema} = Macaw.Data.Schema.new(%{name => %{type: source.type}})
        {:ok, description} = Description.new(schema: schema)
        params(path, binding, description, state)
    end
  end

  # A binding's source, described, and its params against the description. A described
  # binding is kept even when its params fail, so its fields are still checked.
  defp binding(path, binding, described, state) do
    with {:describe, {:ok, %Description{} = description}} <-
           {:describe, Map.fetch!(described, binding.source)} do
      params(path, binding, description, state)
    else
      {:describe, :unknown} -> {:error, [{path ++ [:source], {:unknown_source, binding.source}}]}
      {:describe, :malformed} -> {:error, [{path ++ [:source], {:bad_source, binding.source}}]}
      {:describe, {:error, reason}} -> {:error, [{path ++ [:source], {:describe, reason}}]}
    end
  end

  # A binding's params against its description. A param bound to a known state is judged
  # at the state's literal initial value, so an initial value the source refuses is a fault
  # here, not at fetch; one with no literal initial (nil, a host's, a standard state's) is
  # left out, so at its default, unless the source declares no such param.
  defp params(path, binding, description, state) do
    {bound, judged, unknown} =
      Enum.reduce(binding.params, {%{}, %{}, []}, fn
        {param, {:state, name}}, {bound, judged, unknown} ->
          at = path ++ [:params, param]

          case known(state, name, at) do
            {:unknown, fault} ->
              {bound, judged, [fault | unknown]}

            # A request param holds one value; a `multi` state several (spec/03 §1.7).
            {:declared, %{multi: true}} ->
              {bound, judged, [{at, {:multi_state, name}} | unknown]}

            shape ->
              {Map.put(bound, param, name), judged_at(judged, param, shape, description), unknown}
          end

        {param, value}, {bound, judged, unknown} ->
          {bound, Map.put(judged, param, value), unknown}
      end)

    {params, faults} =
      case Parameter.validate(description.params, judged) do
        {:ok, params} -> {params, []}
        {:error, faults} -> {%{}, for({p, r} <- faults, do: {path ++ [:params | p], r})}
      end

    {:ok,
     %{
       source: binding.source,
       description: description,
       fields: binding.fields,
       params: params,
       bound: bound
     }, Enum.reverse(unknown, faults)}
  end

  defp judged_at(judged, param, {:declared, %{initial: {from, _key}}}, description)
       when from in [:host, :param],
       do: judged_at(judged, param, :no_literal, description)

  defp judged_at(judged, param, {:declared, %{initial: initial}}, _description)
       when initial != nil,
       do: Map.put(judged, param, initial)

  defp judged_at(judged, param, _no_literal, description) do
    if Map.has_key?(description.params, param),
      do: judged,
      else: Map.put(judged, param, nil)
  end
end
