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
      bindings as edges, acyclic.

  How an observation reaches the host, and the policy header itself, are the web's
  (#167); the page gives the plans.
  """

  alias Macaw.Data.Parameter
  alias Macaw.Layers.Fault
  alias Macaw.{Page, Registry, Surface, Template}
  alias Macaw.Page.Param

  @enforce_keys [:page, :stack, :regions, :plan, :targets, :navigations]
  defstruct [:page, :stack, :regions, :plan, :targets, :navigations, graph: nil]

  @type plan :: %{observes: [atom()], stylesheets: [String.t()], proxy_routes: [term()]}

  @type t :: %__MODULE__{
          page: Page.t(),
          stack: term(),
          regions: %{String.t() => [Surface.Validated.t()]},
          plan: plan(),
          targets: %{String.t() => Page.t()},
          navigations: %{String.t() => [map()]},
          graph: Macaw.Page.Graph.t() | nil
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

      {indexed, surface_faults} = surfaces(page.regions, surfaces, registry, sources, stack)
      validated = Enum.group_by(indexed, &elem(&1, 0), &elem(&1, 2))
      targets = Map.put(pages, page.name, page)
      navigate_faults = navigate_faults(indexed, targets)
      param_faults = param_faults(indexed, page.params)
      export_faults = Macaw.Page.Exports.faults(indexed, on_page(page))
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
             plan: plan(validated),
             targets: targets,
             navigations: navigations(indexed),
             graph: graph
           }}

        faults ->
          {:error, faults}
      end
    end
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
  # so a surface named twice is faulted at its later entry.
  defp surfaces(fills, surfaces, registry, sources, stack) do
    entries =
      for {region, fill} <- Enum.sort(fills),
          {%{surface: name}, i} <- Enum.with_index(fill),
          do: {region, i, name}

    {_seen, indexed, faults} =
      Enum.reduce(entries, {MapSet.new(), [], []}, fn {region, i, name}, {seen, acc, faults} ->
        at = [:regions, region, i]

        cond do
          MapSet.member?(seen, name) ->
            {seen, acc, faults ++ [{at ++ [:surface], {:duplicate, name}}]}

          true ->
            seen = MapSet.put(seen, name)

            case surface(
                   Map.fetch(surfaces, name),
                   name,
                   registry,
                   sources,
                   placement(stack, region)
                 ) do
              {:ok, v} -> {seen, acc ++ [{region, i, v}], faults}
              {:error, :surface, reason} -> {seen, acc, faults ++ [{at ++ [:surface], reason}]}
              {:error, more} -> {seen, acc, faults ++ for({p, r} <- more, do: {at ++ p, r})}
            end
        end
      end)

    {indexed, faults}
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

  # The surfaces the page names, valid or not.
  defp on_page(%Page{regions: regions}),
    do: for({_region, fill} <- regions, %{surface: name} <- fill, uniq: true, do: name)

  # -- navigate and page params ------------------------------------------------------------

  # Each navigate action's target a known page, its params declared by the target, each
  # literal of its param's type and values, and every param the target requires given
  # (spec/06 §5). An event path's value is known only when the event arrives, and is
  # judged then (`Macaw.Page.steps/2`).
  defp navigate_faults(indexed, targets) do
    for {region, i, v} <- indexed,
        {cell, %{actions: actions}} <- Enum.sort(v.cells),
        {%{navigate: to, params: params}, j} <- Enum.with_index(actions),
        {path, reason} <- navigate(to, params, Map.get(targets, to)),
        do: {[:regions, region, i, :cells, cell, :actions, j | path], reason}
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
  defp param_faults(indexed, declared) do
    for {region, i, v} <- indexed,
        {name, %{initial: {:param, param}} = source} <- Enum.sort(v.state),
        reason <- param_initial(param, source, Map.get(declared, param)),
        do: {[:regions, region, i, :state, name, :initial], reason}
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
  defp navigations(indexed) do
    for {_region, _i, v} <- indexed, {cell, %{actions: actions}} <- v.cells, into: %{} do
      navigates =
        for {%{navigate: _to} = action, j} <- Enum.with_index(actions),
            do: Map.put(action, :index, j)

      {v.surface.name <> "-" <> cell, navigates}
    end
  end

  # -- the plans ---------------------------------------------------------------------------

  defp plan(regions) do
    validated = regions |> Enum.sort() |> Enum.flat_map(&elem(&1, 1))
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
