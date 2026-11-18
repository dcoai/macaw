defmodule Macaw.Page.Validated do
  @moduledoc """
  A page that passed its static pass (spec/06 §1.2): `%Macaw.Page.Validated{page, stack,
  regions, plan, targets, navigations}`.

    * `page`, the page;
    * `stack`, its stacked template, `Macaw.Template.stack/2`'s `%Macaw.Template.Stacked{}`
      (spec/06 §2);
    * `regions`, each filled region's validated surfaces in flow order,
      `%{region => [%Macaw.Surface.Validated{}]}`;
    * `plan`, the union of its components' declarations: `observes`, every observation
      they can emit (spec/10 §5); `stylesheets`, every stylesheet path its layouts and
      components serve from `'self'` (spec/10 §1); `proxy_routes`, every route they proxy
      media through; each list once per entry, in order;
    * `targets`, the pages its `navigate` actions go to, by name, the page itself among
      them (spec/06 §5);
    * `navigations`, each cell with `navigate` actions by its instance id,
      `%{instance => [%{index: i, on: event, navigate: page, params: params}]}`, built
      here once, so `Macaw.Page.steps/2` reads the one cell an event names;
    * `graph`, the page's DAG, a `Macaw.Page.Graph` (spec/03 §6): its sources, its
      derived sources (`derived:`) and its surfaces' state and exports as nodes, its
      bindings as edges, acyclic;
    * `surfaces`, every surface the page holds, its containers' panes among them, in page
      order (spec/05 §5.1): `Macaw.Page.surfaces/1`'s answer. The plan, the navigations
      and the page params state reads are read over them, so a pane counts as any surface.
    * `index`, the surfaces found by what names them, built here once, so rendering a
      page's containers searches no list (spec/05 §5.2, #414): `surfaces`, each entry by
      its surface's name; `panes`, each pane's entry by `{surface, cell, pane}`; and
      `initial`, each surface's state at its initial values, `Macaw.State.new/1`'s answer,
      for a surface rendered with no state given.

  How an observation reaches the host, and the policy header itself, are the web's
  (#167); the page gives the plans.
  """

  alias Macaw.Data.Parameter
  alias Macaw.Layers.Fault
  alias Macaw.{Page, Registry, Surface, Template}
  alias Macaw.Page.Param

  @enforce_keys [:page, :stack, :regions, :plan, :targets, :navigations, :surfaces]
  defstruct [
    :page,
    :stack,
    :regions,
    :plan,
    :targets,
    :navigations,
    :surfaces,
    graph: nil,
    index: %{surfaces: %{}, panes: %{}, initial: %{}}
  ]

  @typedoc "One surface the page holds, as `Macaw.Page.surfaces/1` answers it."
  @type entry :: %{
          surface: String.t(),
          validated: Surface.Validated.t(),
          at: [term(), ...],
          depth: pos_integer(),
          container: nil | %{surface: String.t(), cell: String.t(), pane: String.t()}
        }

  @type plan :: %{observes: [atom()], stylesheets: [String.t()], proxy_routes: [term()]}

  @type t :: %__MODULE__{
          page: Page.t(),
          stack: term(),
          regions: %{String.t() => [Surface.Validated.t()]},
          plan: plan(),
          targets: %{String.t() => Page.t()},
          navigations: %{String.t() => [map()]},
          graph: Macaw.Page.Graph.t() | nil,
          surfaces: [entry()],
          index: %{
            surfaces: %{String.t() => entry()},
            panes: %{{String.t(), String.t(), String.t()} => entry()},
            initial: %{
              String.t() => {:ok, Macaw.State.t()} | {:error, [Fault.t(), ...]}
            }
          }
        }

  @env [:surfaces, :sources, :pages, :derived]

  @doc false
  # The static pass: the env first, then the stack, the fills, the surfaces, and what the
  # surfaces ask of the page and its targets, every fault at once, by path from the page.
  @spec validate(Page.t(), Registry.t(), term()) :: {:ok, t()} | {:error, [Fault.t(), ...]}
  def validate(%Page{} = page, %Registry{} = registry, env) do
    with {:ok, surfaces, sources, pages} <- env(env) do
      {stack, stack_faults} =
        case stack(page, registry) do
          {:ok, stack} -> {stack, []}
          {:error, faults} -> {nil, for({p, r} <- faults, do: {[:template | p], r})}
        end

      fill_faults = if stack, do: fills(page.regions, regions(stack)), else: []

      {engine, sources, derived_faults} =
        Macaw.Page.Graph.engine(Keyword.get(env, :derived, %{}), sources, surfaces)

      {entries, surface_faults} = surfaces(page.regions, surfaces, registry, sources, stack)

      validated =
        for(%{container: nil, at: [:regions, region, _i]} = e <- entries, do: {region, e})
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1).validated)

      # Every surface the page holds, panes among them, by its region and its path, so
      # a pane's state and exports are nodes of the graph, shown or not (spec/05 §5.2).
      indexed =
        for %{at: [:regions, region | _] = at, validated: v} <- entries, do: {region, at, v}

      targets = Map.put(pages, page.name, page)
      navigate_faults = navigate_faults(entries, targets)
      param_faults = param_faults(entries, page.params)
      export_faults = Macaw.Page.Exports.faults(indexed, on_page(page, entries))
      {graph, graph_faults} = graph(indexed, stack, engine)

      case Fault.sort(
             stack_faults ++
               fill_faults ++
               surface_faults ++
               navigate_faults ++
               param_faults ++
               export_faults ++ derived_faults ++ graph_faults
           ) do
        [] ->
          {:ok,
           %__MODULE__{
             page: page,
             stack: stack,
             regions: validated,
             plan: plan(entries),
             targets: targets,
             navigations: navigations(entries),
             surfaces: entries,
             graph: graph,
             index: index(entries)
           }}

        faults ->
          {:error, faults}
      end
    end
  end

  # The surfaces by name and the panes by `{surface, cell, pane}`, each the first entry so
  # named in page order, and each surface's initial state.
  defp index(entries) do
    surfaces =
      Enum.reduce(entries, %{}, fn entry, acc -> Map.put_new(acc, entry.surface, entry) end)

    panes =
      for %{container: %{surface: s, cell: c, pane: p}} = entry <- :lists.reverse(entries),
          into: %{},
          do: {{s, c, p}, entry}

    initial = Map.new(surfaces, fn {name, entry} -> {name, Macaw.State.new(entry.validated)} end)
    %{surfaces: surfaces, panes: panes, initial: initial}
  end

  # -- the env -----------------------------------------------------------------------------

  defp env(env) when is_list(env) do
    if Keyword.keyword?(env) do
      unknown = for {key, _value} <- env, key not in @env, do: {[key], :unknown_key}

      given =
        for key <- [:surfaces, :sources],
            fault <- given(Keyword.fetch(env, key), key),
            do: fault

      {pages, p} = pages(Keyword.get(env, :pages, %{}))

      case Fault.sort(unknown ++ given ++ p) do
        [] -> {:ok, Keyword.fetch!(env, :surfaces), Keyword.fetch!(env, :sources), pages}
        faults -> {:error, faults}
      end
    else
      {:error, [{[], {:type, :keyword}}]}
    end
  end

  defp env(_other), do: {:error, [{[], {:type, :keyword}}]}

  defp given(:error, key), do: [{[key], :required}]
  defp given({:ok, %{} = map}, _key) when not is_struct(map), do: []
  defp given({:ok, _other}, key), do: [{[key], {:type, :map}}]

  # The navigate targets by name: each a page, under its own name.
  defp pages(%{} = pages) when not is_struct(pages) do
    faults =
      for {name, page} <- pages,
          not match?(%Page{name: ^name}, page),
          do: {[:pages, name], {:type, :page}}

    {pages, faults}
  end

  defp pages(_other), do: {%{}, [{[:pages], {:type, :map}}]}

  # -- the stack ---------------------------------------------------------------------------

  # The template step (spec/06 §2): `Macaw.Template.stack/2` answers the stack's template
  # and layers validated whole, `{:ok, stacked}`, or every fault naming the layer at fault,
  # by path from the stack.
  defp stack(%Page{} = page, registry), do: Template.stack(page.template, registry)

  # The stacked regions as the page reads them: by name, each with its role and whether
  # a page may fill it.
  defp regions(stack) do
    Map.new(stack.regions, fn {name, region} ->
      {name, %{role: region.role, fillable: region.fillable}}
    end)
  end

  # -- the fills ---------------------------------------------------------------------------

  # The page's own rules over the stacked regions (spec/06 §1.2): each fill a fillable
  # region of the stack, and its one `main` filled. The stack has exactly one `main`
  # (spec/06 §2.6), so a second is the stack's fault, never the fills'.
  defp fills(fills, regions) do
    known =
      for {name, _fill} <- fills do
        case Map.fetch(regions, name) do
          :error -> {[:regions, name], {:unknown_region, name}}
          {:ok, %{fillable: true}} -> nil
          {:ok, _region} -> {[:regions, name], {:not_fillable, name}}
        end
      end

    mains =
      for name <- fills |> Map.keys() |> Enum.sort(),
          match?({:ok, %{role: :main}}, Map.fetch(regions, name)),
          do: name

    main = if mains == [], do: [{[:regions], :main_required}], else: []

    Enum.reject(known, &is_nil/1) ++ main
  end

  # -- the surfaces ------------------------------------------------------------------------

  # Each entry's surface known, named once on the page, and valid; regions in name order,
  # so a surface named twice is faulted at its later entry. Each valid surface is followed
  # depth first by its containers' panes (spec/05 §5.1, §5.4), so every surface the page
  # holds, a pane among them, is named once and judged where it sits.
  defp surfaces(fills, surfaces, registry, sources, stack) do
    entries =
      for {region, fill} <- Enum.sort(fills),
          {%{surface: name}, i} <- Enum.with_index(fill),
          do: {region, i, name}

    given = %{surfaces: surfaces, registry: registry, sources: sources}

    {_seen, held, faults} =
      Enum.reduce(entries, {MapSet.new(), [], []}, fn {region, i, name}, {seen, acc, faults} ->
        at = [:regions, region, i]
        placement = placement(stack, region)
        place = %{at: at, depth: 1, chain: [], container: nil, placement: placement}
        {seen, more, f} = held(name, place, seen, given)
        {seen, acc ++ more, faults ++ f}
      end)

    {held, faults}
  end

  # One surface where it sits, and then its panes: `{seen, entries, faults}`. A pane is
  # judged for a cycle, then its depth, then whether the page holds its surface already,
  # before its surface is validated (spec/05 §5.4).
  defp held(name, place, seen, given) do
    at = place.at
    depth = place.depth
    max = Macaw.Container.max_depth()

    cond do
      name in place.chain ->
        cycle = Enum.drop_while(place.chain, &(&1 != name)) ++ [name]
        {seen, [], [{at ++ [:surface], {:cycle, cycle}}]}

      depth > max ->
        {seen, [], [{at ++ [:surface], {:too_deep, depth, max}}]}

      MapSet.member?(seen, name) ->
        {seen, [], [{at ++ [:surface], {:duplicate, name}}]}

      true ->
        seen = MapSet.put(seen, name)

        case surface(
               Map.fetch(given.surfaces, name),
               name,
               given.registry,
               given.sources,
               place.placement
             ) do
          {:ok, v} ->
            entry = %{
              surface: name,
              validated: v,
              at: at,
              depth: depth,
              container: place.container
            }

            {seen, panes, faults} = panes(v, place, seen, given)
            {seen, [entry | panes], faults}

          {:error, :surface, reason} ->
            {seen, [], [{at ++ [:surface], reason}]}

          {:error, more} ->
            {seen, [], for({p, r} <- more, do: {at ++ p, r})}
        end
    end
  end

  # A valid surface's panes, its container cells in reading order and each one's panes in
  # order, each placed as the container's pane: a cell naming no kind takes `:content`, and
  # the kinds allowed are the container's own place's (spec/05 §5.1).
  defp panes(v, place, seen, given) do
    kinds = Keyword.get(place.placement, :kinds, Macaw.Component.kinds())

    for cell <- v.order,
        %{panes: [_ | _] = panes} <- [Map.fetch!(v.cells, cell)],
        {pane, j} <- Enum.with_index(panes),
        reduce: {seen, [], []} do
      {seen, acc, faults} ->
        inner = %{
          at: place.at ++ [:cells, cell, :panes, j],
          depth: place.depth + 1,
          chain: place.chain ++ [v.surface.name],
          container: %{surface: v.surface.name, cell: cell, pane: pane.name},
          placement: [kind: :content, kinds: kinds]
        }

        {seen, more, f} = held(pane.surface, inner, seen, given)
        {seen, acc ++ more, faults ++ f}
    end
  end

  # Where a region's surfaces are placed (spec/06 §2.6): its kind and the kinds it allows.
  # A region the stack lacks, or a stack that failed, places them as a surface alone.
  defp placement(nil, _region), do: []

  defp placement(stack, region) do
    case Template.placement(stack, region) do
      {:ok, placement} -> placement
      {:error, _unknown} -> []
    end
  end

  defp surface(:error, name, _registry, _sources, _placement),
    do: {:error, :surface, {:unknown_surface, name}}

  defp surface({:ok, %Surface{} = surface}, _name, registry, sources, placement),
    do: Surface.validate(surface, registry, sources, placement)

  defp surface({:ok, _other}, name, _registry, _sources, _placement),
    do: {:error, :surface, {:bad_surface, name}}

  # The page's DAG (spec/03 §6), built once its surfaces are validated.
  defp graph(indexed, stack, engine) do
    case Macaw.Page.Graph.build(indexed, stack, engine) do
      {:ok, graph} -> {graph, []}
      {:error, faults} -> {nil, faults}
    end
  end

  # The surfaces the page names, valid or not: its regions' and its containers' panes'.
  defp on_page(%Page{regions: regions}, entries) do
    named = for {_region, fill} <- regions, %{surface: name} <- fill, do: name

    panes =
      for %{validated: v} <- entries,
          {_cell, %{panes: [_ | _] = panes}} <- v.cells,
          %{surface: name} <- panes,
          do: name

    Enum.uniq(named ++ panes)
  end

  # -- navigate and page params ------------------------------------------------------------

  # Each navigate action's target a known page, its params declared by the target, each
  # literal of its param's type and values, and every param the target requires given
  # (spec/06 §5). An event path's value is known only when the event arrives, and is
  # judged then (`Macaw.Page.steps/2`).
  defp navigate_faults(entries, targets) do
    for %{at: at, validated: v} <- entries,
        {cell, %{actions: actions}} <- Enum.sort(v.cells),
        {%{navigate: to, params: params}, j} <- Enum.with_index(actions),
        {path, reason} <- navigate(to, params, Map.get(targets, to)),
        do: {at ++ [:cells, cell, :actions, j | path], reason}
  end

  defp navigate(to, _params, nil), do: [{[:navigate], {:unknown_page, to}}]

  defp navigate(_to, params, %Page{params: declared}) do
    undeclared =
      for {name, _value} <- params,
          not Map.has_key?(declared, name),
          do: {[:params, name], {:undeclared_param, name}}

    literals =
      for {name, value} <- params,
          not match?({:event, _path}, value),
          {:ok, param} <- [Map.fetch(declared, name)],
          {:error, faults} <- [
            Parameter.validate(%{name => Param.parameter(param)}, %{name => value})
          ],
          {_at, reason} <- faults,
          do: {[:params, name], reason}

    missing =
      for {name, param} <- declared,
          not Map.has_key?(param, :default),
          not Map.has_key?(params, name),
          do: {[:params], {:missing_param, name}}

    undeclared ++ literals ++ missing
  end

  # Each state source reading a page param (`initial: {:param, name}`): a param the page
  # declares, of the source's type, and with legal values among the source's when it has
  # them (spec/06 §5).
  defp param_faults(entries, declared) do
    for %{at: at, validated: v} <- entries,
        {name, %{initial: {:param, param}} = source} <- Enum.sort(v.state),
        reason <- param_initial(param, source, Map.get(declared, param)),
        do: {at ++ [:state, name, :initial], reason}
  end

  defp param_initial(param, _source, nil), do: [{:unknown_param, param}]

  defp param_initial(param, source, %{type: type} = declared) do
    values = Map.get(declared, :values)

    cond do
      type != source.type -> [{:param_type, param, type, source.type}]
      source.values == nil -> []
      values != nil and Enum.all?(values, &(&1 in source.values)) -> []
      true -> [{:param_values, param}]
    end
  end

  # Each cell's navigate actions by its instance id, every cell of the page's surfaces
  # among them, so a step reads the one cell an event names.
  defp navigations(entries) do
    for %{validated: v} <- entries, {cell, %{actions: actions}} <- v.cells, into: %{} do
      navigates =
        for {%{navigate: _to} = action, j} <- Enum.with_index(actions),
            do: Map.put(action, :index, j)

      {v.surface.name <> "-" <> cell, navigates}
    end
  end

  # -- the plans ---------------------------------------------------------------------------

  defp plan(entries) do
    validated = Enum.map(entries, & &1.validated)
    declarations = for v <- validated, {_name, cell} <- Enum.sort(v.cells), do: cell.declarations

    layouts = for v <- validated, do: elem(Surface.stylesheet(v), 0)

    %{
      observes: declarations |> Enum.flat_map(& &1.observes) |> Enum.uniq() |> Enum.sort(),
      stylesheets:
        (layouts ++ Enum.flat_map(declarations, & &1.stylesheets)) |> Enum.uniq() |> Enum.sort(),
      proxy_routes: declarations |> Enum.flat_map(& &1.proxy_routes) |> Enum.uniq() |> Enum.sort()
    }
  end
end
