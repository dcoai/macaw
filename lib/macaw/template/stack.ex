defmodule Macaw.Template.Stack do
  @moduledoc false
  # A template stack (spec/06 §2.4): the names resolved through the registry, each layer's
  # mask applied to the layers below it, the layers stacked by macaw_layers' cascade, the
  # collisions read from its provenance, and the result judged, every fault named by the
  # layer at fault.

  alias Macaw.Data.Parameter
  alias Macaw.Layers.{Fault, Fragment, Names, Use}
  alias Macaw.{Region, Registry, Template}
  alias Macaw.Template.{Layer, Stacked}

  @type_ Macaw.Template.Fragment

  # A layer in the stack: its name, its fragment, its mask, and whether it is the stack's
  # last word (the page's own layer, print), which overrides as a mask would.
  defmodule Entry do
    @moduledoc false
    defstruct [:name, :fragment, mask: [], final: false]
  end

  def stack(_names, registry, _opts) when not is_struct(registry, Registry),
    do: {:error, [{[:registry], {:type, :registry}}]}

  def stack([_ | _] = names, %Registry{} = registry, opts) do
    case resolve(names, registry) do
      {:ok, template, layers} ->
        entries = [
          %Entry{name: template.name, fragment: Template.Fragment.base(template)}
          | for(layer <- layers, do: entry(layer))
        ]

        stack_entries(template, Enum.map(layers, & &1.name), entries, opts)

      {:error, faults} ->
        {:error, faults}
    end
  end

  def stack(_names, %Registry{}, _opts), do: {:error, [{[:names], {:type, :names}}]}

  defp entry(%Layer{} = layer),
    do: %Entry{name: layer.name, fragment: Template.Fragment.layer(layer), mask: layer.mask}

  # The names: a template first, then layers on it, each once.
  defp resolve([first | rest], registry) do
    {template, t} =
      case Registry.template(registry, first) do
        {:ok, template} -> {template, []}
        :error -> {nil, [{[:names, 0], {:unknown_template, Names.name(first)}}]}
      end

    {layers, l, _seen} =
      rest
      |> Enum.with_index(1)
      |> Enum.reduce({[], [], MapSet.new()}, fn {name, i}, {layers, faults, seen} ->
        case Registry.layer(registry, name) do
          :error ->
            {layers, faults ++ [{[:names, i], {:unknown_layer, Names.name(name)}}], seen}

          {:ok, layer} ->
            cond do
              MapSet.member?(seen, layer.name) ->
                {layers, faults ++ [{[:names, i], {:duplicate, layer.name}}], seen}

              template != nil and layer.on != template.name ->
                {layers, faults ++ [{[:names, i], {:not_on, layer.on}}], seen}

              true ->
                {layers ++ [layer], faults, MapSet.put(seen, layer.name)}
            end
        end
      end)

    case t ++ l do
      [] -> {:ok, template, layers}
      faults -> {:error, faults}
    end
  end

  defp stack_entries(template, layer_names, entries, opts) do
    {masked, masks} = mask(entries)
    fragments = for e <- masked, do: {e.name, e.fragment}
    result = Fragment.stack(@type_, fragments)
    leaves = Fragment.explain(@type_, fragments)
    {collisions, warnings} = collisions(leaves, masked)
    {stacked, judged} = judge(template, result)

    faults =
      for {path, reason, blame} <- judged,
          do: {[blame(masked, masks, blame) | path], reason}

    case Fault.sort(collisions ++ faults) do
      [] ->
        {:ok,
         %Stacked{
           stacked
           | template: template.name,
             layers: layer_names,
             own: Keyword.get(opts, :own, nil) != nil,
             print: Keyword.get(opts, :print, false),
             warnings: Fault.sort(warnings),
             fragments: fragments,
             masks: masks
         }}

      faults ->
        {:error, faults}
    end
  end

  # Each layer's mask applied to every layer below it, before the cascade, and what each
  # mask path dropped, lowest first. A final layer masks every leaf it sets.
  defp mask(entries) do
    entries
    |> Enum.with_index()
    |> Enum.reduce({entries, []}, fn {entry, i}, {entries, masks} ->
      paths = if entry.final, do: leaf_paths(entry.fragment), else: entry.mask
      {below, above} = Enum.split(entries, i)

      dropped =
        for path <- List.wrap(paths),
            not entry.final,
            do: %{
              layer: entry.name,
              path: path,
              dropped: for(e <- below, held?(e.fragment, path), do: e.name)
            }

      below = for e <- below, do: %{e | fragment: Use.mask(e.fragment, paths)}
      {below ++ above, masks ++ dropped}
    end)
  end

  defp held?(_fragment, :all), do: true
  defp held?(fragment, path), do: match?({:ok, _}, fetch(fragment, path))

  # The value at a path, or `:error`.
  defp fetch(value, []), do: {:ok, value}

  defp fetch(%{} = map, [key | rest]) when not is_struct(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> fetch(value, rest)
      :error -> :error
    end
  end

  defp fetch(_leaf, _path), do: :error

  # Every leaf path of a fragment: where a map stops.
  defp leaf_paths(%{} = map) when not is_struct(map) and map != %{} do
    for {key, value} <- map, path <- leaf_paths(value), do: [key | path]
  end

  defp leaf_paths(_leaf), do: [[]]

  # A layer setting a leaf a lower layer, not the template, set to another value is a
  # collision; setting the template's own value back is an undo, a warning.
  defp collisions(leaves, [base | _] = entries) do
    by_name = Map.new(entries, &{&1.name, &1})

    Enum.reduce(leaves, {[], []}, fn %{path: path, value: value, layer: layer, overrode: over},
                                     {faults, warnings} ->
      for lower <- over,
          lower != base.name,
          not by_name[layer].final,
          {:ok, other} <- [fetch(by_name[lower].fragment, path)],
          other != value,
          reduce: {faults, warnings} do
        {faults, warnings} ->
          if fetch(base.fragment, path) == {:ok, value},
            do: {faults, warnings ++ [{[layer | path], {:undoes, lower}}]},
            else: {faults ++ [{[layer | path], {:collision, lower}}], warnings}
      end
    end)
  end

  # The stacked fragment judged: each region, the order, the params. Each fault is
  # `{path, reason, blame}`, `blame` the paths whose highest setter is at fault.
  defp judge(%Template{} = template, result) do
    regions_given = Map.get(result, :regions, %{})

    {regions, r} =
      Enum.reduce(regions_given, {%{}, []}, fn {name, node}, {regions, faults} ->
        case Region.new(Map.put(node, :name, name)) do
          {:ok, region} ->
            {Map.put(regions, name, region), faults}

          {:error, more} ->
            {regions,
             faults ++
               for(
                 {p, reason} <- more,
                 do: {[:regions, name | p], reason, [[:regions, name | p]]}
               )}
        end
      end)

    order = Map.get(result, :order, [])
    o = order_faults(order, Map.keys(regions_given))

    {params, p} =
      case Parameter.validate(template.params, Map.get(result, :params, %{})) do
        {:ok, params} -> {params, []}
        {:error, faults} -> {%{}, for({[n], r} <- faults, do: {[:params, n], r, [[:params, n]]})}
      end

    stacked = %Stacked{
      template: template.name,
      layers: [],
      regions: regions,
      order: order,
      layout: Map.get(result, :layout, :stack),
      params: params,
      disclosures: Map.get(result, :disclosures, :default)
    }

    {stacked, r ++ o ++ p}
  end

  # The order names each region once.
  defp order_faults(order, names) do
    {listed, seen} =
      order
      |> Enum.with_index()
      |> Enum.reduce({[], MapSet.new()}, fn {name, i}, {faults, seen} ->
        cond do
          name not in names ->
            {faults ++ [{[:order, i], {:unknown_region, name}, [[:order], [:regions, name]]}],
             seen}

          MapSet.member?(seen, name) ->
            {faults ++ [{[:order, i], {:duplicate, name}, [[:order]]}], seen}

          true ->
            {faults, MapSet.put(seen, name)}
        end
      end)

    missing =
      for name <- Enum.sort(names),
          not MapSet.member?(seen, name),
          do: {[:order], {:missing, name}, [[:order], [:regions, name]]}

    listed ++ missing
  end

  # The layer at fault for paths: the highest that set something at or under one of them,
  # or above it as a leaf, or masked it; the template where none did.
  def blame(entries, masks, paths) do
    masked_by = Enum.group_by(masks, & &1.layer, & &1.path)
    [base | _] = entries

    found =
      entries
      |> Enum.reverse()
      |> Enum.find(fn entry ->
        Enum.any?(paths, fn path ->
          touches?(entry.fragment, path) or
            Enum.any?(Map.get(masked_by, entry.name, []), &related?(&1, path))
        end)
      end)

    (found || base).name
  end

  defp touches?(_value, []), do: true

  defp touches?(%{} = map, [key | rest]) when not is_struct(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> touches?(value, rest)
      :error -> false
    end
  end

  defp touches?(_leaf, _rest), do: true

  defp related?(:all, _path), do: true
  defp related?(mask, path), do: List.starts_with?(path, mask) or List.starts_with?(mask, path)

  def explain(%Stacked{fragments: fragments, masks: masks}),
    do: %{leaves: Fragment.explain(@type_, fragments), masks: masks}
end
