defmodule Macaw.Page.Explain do
  @moduledoc false
  # The page document shown whole (spec/06 §1.3, #449): the page's map form, each surface
  # it holds in its own map form, and what the host supplies named and marked `host: true`.
  # Only names are read of the host's parts, never a value: a source's configuration, the
  # registry's packages, the viewer, a callback and a host value never reach the answer
  # (macaw_data spec/01 §7).

  alias Macaw.Layers.{Fault, Names}
  alias Macaw.Page
  alias Macaw.Surface

  @env [:surfaces, :sources, :registry, :viewer, :manager, :links, :host]

  @doc false
  @spec explain(Page.t(), term()) :: {:ok, map()} | {:error, [Fault.t(), ...]}
  def explain(%Page{} = page, env) do
    with {:ok, env} <- env(env),
         {:ok, held} <- held(page, env.surfaces) do
      surfaces = Map.new(held, fn {name, surface} -> {name, Surface.to_map(surface)} end)
      document = Map.put(Page.to_map(page), :surfaces, surfaces)
      {:ok, Map.put(document, :host, host(page, held, env))}
    end
  end

  # -- the env -----------------------------------------------------------------------------

  defp env(env) when is_list(env) do
    if Keyword.keyword?(env) do
      unknown = for {key, _value} <- env, key not in @env, do: {[key], :unknown_key}

      faults =
        unknown ++
          Macaw.Surface.Env.duplicate_faults(env) ++
          surfaces_faults(Keyword.fetch(env, :surfaces)) ++
          names_faults(Keyword.fetch(env, :sources), :sources) ++
          names_faults(Keyword.fetch(env, :host), :host) ++
          registry_faults(Keyword.fetch(env, :registry)) ++
          Macaw.Surface.Reader.faults(Keyword.fetch(env, :manager)) ++
          Macaw.Surface.Env.links_faults(Keyword.fetch(env, :links))

      case Fault.sort(faults) do
        [] ->
          {:ok,
           %{
             surfaces: Keyword.fetch!(env, :surfaces),
             sources: names(Keyword.get(env, :sources, %{})),
             values: names(Keyword.get(env, :host, %{})),
             registry: Keyword.has_key?(env, :registry),
             viewer: Keyword.get(env, :viewer) != nil,
             manager: Keyword.get(env, :manager) != nil,
             links_to: Keyword.has_key?(Keyword.get(env, :links) || [], :to)
           }}

        faults ->
          {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  defp env(_other), do: {:error, [{[], {:type, :keyword}}]}

  defp surfaces_faults(:error), do: [{[:surfaces], :required}]
  defp surfaces_faults({:ok, %{} = map}) when not is_struct(map), do: []
  defp surfaces_faults({:ok, _other}), do: [{[:surfaces], {:type, :map}}]

  # A map the host gives by name: only its names are read, so a key that is no name is a
  # fault that never echoes it.
  defp names_faults(:error, _key), do: []

  defp names_faults({:ok, %{} = map}, key) when not is_struct(map) do
    if Enum.all?(Map.keys(map), &Names.name?/1), do: [], else: [{[key], {:type, :names}}]
  end

  defp names_faults({:ok, _other}, key), do: [{[key], {:type, :map}}]

  defp registry_faults(:error), do: []
  defp registry_faults({:ok, %Macaw.Registry{}}), do: []
  defp registry_faults({:ok, _other}), do: [{[:registry], {:type, :registry}}]

  defp names(map), do: MapSet.new(Map.keys(map), &Names.name/1)

  # -- the surfaces ------------------------------------------------------------------------

  # Every surface the page holds, its containers' panes among them, by name: regions in
  # name order, each entry in flow order and then its panes depth first, each once. A name
  # `surfaces:` doesn't hold is a fault where the page names it, as `validate/3` gives it.
  defp held(page, surfaces) do
    entries =
      for {region, fill} <- Enum.sort(page.regions),
          {%{surface: name}, i} <- Enum.with_index(fill),
          do: {name, [:regions, region, i], 1}

    {held, faults} = walk(entries, surfaces, %{}, [])

    case Fault.sort(faults) do
      [] -> {:ok, held}
      faults -> {:error, faults}
    end
  end

  defp walk([], _surfaces, held, faults), do: {held, faults}

  defp walk([{name, at, depth} | rest], surfaces, held, faults) do
    case {Map.has_key?(held, name), Map.fetch(surfaces, name)} do
      {true, _given} ->
        walk(rest, surfaces, held, faults)

      {false, {:ok, %Surface{} = surface}} ->
        walk(panes(surface, at, depth) ++ rest, surfaces, Map.put(held, name, surface), faults)

      {false, {:ok, _other}} ->
        walk(rest, surfaces, held, faults ++ [{at ++ [:surface], {:bad_surface, name}}])

      {false, :error} ->
        walk(rest, surfaces, held, faults ++ [{at ++ [:surface], {:unknown_surface, name}}])
    end
  end

  # A surface's panes, to the containers' depth (spec/05 §5.4): deeper is `validate/3`'s
  # fault, not a surface the page holds.
  defp panes(surface, at, depth) do
    if depth >= Macaw.Container.max_depth() do
      []
    else
      for {cell, %{panes: [_ | _] = panes}} <- Enum.sort(surface.cells),
          {pane, j} <- Enum.with_index(panes),
          do: {pane.surface, at ++ [:cells, cell, :panes, j], depth + 1}
    end
  end

  # -- the host's parts --------------------------------------------------------------------

  defp host(page, held, env) do
    bound = bound(page, held)
    initials = initials(held)

    %{
      sources: marked(bound, env.sources),
      values: marked(initials, env.values),
      registry: %{host: true, given: env.registry},
      auth: %{host: true, given: env.viewer},
      callbacks: %{
        "links.to" => %{host: true, given: env.links_to},
        "manager" => %{host: true, given: env.manager}
      }
    }
  end

  # Each name the document binds or the host gives, where the document binds it.
  defp marked(bound, given) do
    names = MapSet.union(MapSet.new(Map.keys(bound)), given)

    Map.new(names, fn name ->
      {name, %{host: true, given: MapSet.member?(given, name), bound: Map.get(bound, name, [])}}
    end)
  end

  # Every place the document binds a host source, by the source's name: a cell's slots and
  # its shorthand, a state's and a page param's legal values, each path from the explained
  # document, in order.
  defp bound(page, held) do
    params =
      for {name, %{values_from: from}} <- Enum.sort(page.params),
          do: {source_of(from), [:page, :params, name, :values_from]}

    surfaces =
      for {surface_name, surface} <- Enum.sort(held),
          at = [:surfaces, surface_name, :surface],
          pair <- cells(surface, at) ++ states(surface, at),
          do: pair

    group(params ++ surfaces)
  end

  defp cells(surface, at) do
    for {cell, %Surface.Cell{} = c} <- Enum.sort(surface.cells),
        pair <-
          slot(c.source, at ++ [:cells, cell, :source]) ++
            for(
              {slot, binding} <- Enum.sort(c.slots),
              pair <- slot(binding, at ++ [:cells, cell, :slots, slot, :source]),
              do: pair
            ),
        do: pair
  end

  defp slot(%{source: source}, path) when is_binary(source), do: [{source, path}]
  defp slot(_other, _path), do: []

  defp states(surface, at) do
    for {name, state} <- Enum.sort(surface.state),
        is_binary(state.values_from),
        do: {source_of(state.values_from), at ++ [:state, name, :values_from]}
  end

  # Every `{:host, key}` initial, by its key.
  defp initials(held) do
    group(
      for {surface_name, surface} <- Enum.sort(held),
          {name, %{initial: {:host, key}}} <- Enum.sort(surface.state),
          do: {key, [:surfaces, surface_name, :surface, :state, name, :initial]}
    )
  end

  defp source_of(from), do: from |> String.split(".", parts: 2) |> List.first()

  defp group(pairs) do
    Enum.reduce(pairs, %{}, fn {name, path}, acc ->
      Map.update(acc, name, [path], &(&1 ++ [path]))
    end)
  end
end
