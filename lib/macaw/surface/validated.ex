defmodule Macaw.Surface.Validated do
  @moduledoc """
  A surface that passed the static pass (spec/06 §3.4), and what rendering needs of it:
  each cell's component module, validated settings and declarations, and each slot's
  source, description, resolved binding (`Slot.resolve/3`) and request params; `layout` the
  layout module and its checked options, from the host's registry; `order` is the cells
  in reading order.

  Rendering takes only a validated surface, so nothing renders that hasn't passed.
  """

  alias Macaw.Component
  alias Macaw.Data.Parameter
  alias Macaw.Data.Source
  alias Macaw.Data.Source.Description
  alias Macaw.Layers.Fault
  alias Macaw.{Layout, Registry, Surface}
  alias Macaw.Surface.Sources
  alias Macaw.Component.Slot

  @enforce_keys [:surface, :cells, :layout, :order]
  defstruct [:surface, :cells, :layout, :order]

  @type slot :: %{
          source: String.t(),
          description: Description.t(),
          fields: map(),
          params: map()
        }

  @type cell :: %{
          module: module(),
          settings: map(),
          declarations: Component.Declarations.t(),
          slots: %{String.t() => slot()}
        }

  @type t :: %__MODULE__{
          surface: Surface.t(),
          cells: %{String.t() => cell()},
          layout: {module(), term()},
          order: [String.t()]
        }

  @doc false
  # The static pass: every fault at once, by path from the surface.
  @spec validate(Surface.t(), Registry.t(), %{String.t() => {Source.t(), term()}}) ::
          {:ok, t()} | {:error, [Fault.t(), ...]}
  def validate(%Surface{}, %Registry{}, sources) when not is_map(sources) or is_struct(sources),
    do: {:error, [{[:sources], {:type, :map}}]}

  def validate(%Surface{} = surface, %Registry{} = registry, sources) do
    described = describe(surface, sources)

    {cells, faults} =
      Enum.reduce(surface.cells, {%{}, []}, fn {name, cell}, {acc, faults} ->
        case cell(name, cell, registry, described) do
          {:ok, built} -> {Map.put(acc, name, built), faults}
          {:error, more} -> {acc, faults ++ more}
        end
      end)

    {layout, placement} = layout(surface, registry)

    case Fault.sort(placement ++ faults) do
      [] ->
        {module, options} = layout

        {:ok,
         %__MODULE__{
           surface: surface,
           cells: cells,
           layout: layout,
           order: module.order(surface.cells, options)
         }}

      all ->
        {:error, all}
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
  defp describe(surface, sources) do
    names =
      for {_name, cell} <- surface.cells,
          %{source: source} <- Map.values(cell.slots) ++ List.wrap(cell.source),
          uniq: true,
          do: source

    Map.new(names, &{&1, described(Sources.entry(sources, &1))})
  end

  defp described({:ok, source, context}), do: Source.describe(source, context)
  defp described(absent_or_malformed), do: absent_or_malformed

  # Each check runs on what it needs (spec/06 §3.4), so one failure never hides another:
  # a binding's source and params need only the cell; the kind and settings the component;
  # which slots exist and each binding's fields the configured declarations. Checks a failed
  # prerequisite rules out are reported as {:unchecked, prerequisite}, never skipped silently.
  defp cell(name, cell, registry, described) do
    path = [:cells, name]
    {bindings, binding_faults} = bindings(path, cell, described)

    {configured, faults} =
      case Registry.component(registry, cell.component) do
        {:ok, module} -> configured(path, module, cell)
        :error -> {:unchecked, [{path ++ [:component], {:unknown_component, cell.component}}]}
      end

    {built, slot_faults} =
      case cell.source do
        nil -> slots(path, cell, configured, bindings)
        _binding -> shorthand(path, cell, configured, bindings)
      end

    case binding_faults ++ faults ++ slot_faults do
      [] -> {:ok, built}
      all -> {:error, all}
    end
  end

  # The kind, settings and declarations of a known component.
  defp configured(path, module, cell) do
    {:ok, info} = Component.info(module)

    kind =
      if cell.kind in info.kinds,
        do: [],
        else: [{path ++ [:kind], {:kind_not_offered, cell.kind, info.kinds}}]

    case {Component.declarations(module, cell.settings),
          Component.settings(module, cell.settings)} do
      {{:ok, declarations}, {:ok, settings}} ->
        {{module, settings, declarations}, kind}

      {{:error, faults}, _settings} ->
        {:unchecked_settings, kind ++ for({p, r} <- faults, do: {path ++ [:settings | p], r})}
    end
  end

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
  defp bindings(path, %{source: %{} = binding}, described) do
    case binding(path, binding, described) do
      {:ok, built, faults} -> {%{nil => built}, faults}
      {:error, faults} -> {%{}, faults}
    end
  end

  defp bindings(path, cell, described) do
    Enum.reduce(cell.slots, {%{}, []}, fn {slot, binding}, {acc, faults} ->
      case binding(path ++ [:slots, slot], binding, described) do
        {:ok, built, []} -> {Map.put(acc, slot, built), faults}
        {:ok, built, more} -> {Map.put(acc, slot, built), faults ++ more}
        {:error, more} -> {acc, faults ++ more}
      end
    end)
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

  # A binding's source, described, and its params against the description. A described
  # binding is kept even when its params fail, so its fields are still checked.
  defp binding(path, binding, described) do
    with {:describe, {:ok, %Description{} = description}} <-
           {:describe, Map.fetch!(described, binding.source)} do
      {params, faults} =
        case Parameter.validate(description.params, binding.params) do
          {:ok, params} -> {params, []}
          {:error, faults} -> {%{}, for({p, r} <- faults, do: {path ++ [:params | p], r})}
        end

      {:ok,
       %{
         source: binding.source,
         description: description,
         fields: binding.fields,
         params: params
       }, faults}
    else
      {:describe, :unknown} -> {:error, [{path ++ [:source], {:unknown_source, binding.source}}]}
      {:describe, :malformed} -> {:error, [{path ++ [:source], {:bad_source, binding.source}}]}
      {:describe, {:error, reason}} -> {:error, [{path ++ [:source], {:describe, reason}}]}
    end
  end
end
