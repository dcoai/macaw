defmodule Macaw.Page.Validated do
  @moduledoc """
  A page that passed its static pass (spec/06 §1.2): `%Macaw.Page.Validated{page, stack,
  regions, plan, targets, navigations}`.

    * `page`, the page;
    * `stack`, its stacked template (spec/06 §2), or, until the template stack lands
      (#367), the stand-in its stack step answers: each region the page fills, `fillable`,
      its role the landmark its name spells when it spells one, else `:region`;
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
      here once, so `Macaw.Page.steps/2` reads the one cell an event names.

  How an observation reaches the host, and the policy header itself, are the web's
  (#167); the page gives the plans.
  """

  alias Macaw.Data.Parameter
  alias Macaw.Layers.Fault
  alias Macaw.{Page, Registry, Surface}
  alias Macaw.Page.Param

  @enforce_keys [:page, :stack, :regions, :plan, :targets, :navigations]
  defstruct [:page, :stack, :regions, :plan, :targets, :navigations]

  @type plan :: %{observes: [atom()], stylesheets: [String.t()], proxy_routes: [term()]}

  @type t :: %__MODULE__{
          page: Page.t(),
          stack: term(),
          regions: %{String.t() => [Surface.Validated.t()]},
          plan: plan(),
          targets: %{String.t() => Page.t()},
          navigations: %{String.t() => [map()]}
        }

  # The landmark roles a stand-in region takes from its name (spec/06 §1.2).
  @roles Map.new(
           ~w(main banner navigation complementary contentinfo search form)a,
           &{Atom.to_string(&1), &1}
         )
  @env [:surfaces, :sources, :pages]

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
      {indexed, surface_faults} = surfaces(page.regions, surfaces, registry, sources)
      validated = Enum.group_by(indexed, &elem(&1, 0), &elem(&1, 2))
      targets = Map.put(pages, page.name, page)
      navigate_faults = navigate_faults(indexed, targets)
      param_faults = param_faults(indexed, page.params)

      case Fault.sort(
             stack_faults ++ fill_faults ++ surface_faults ++ navigate_faults ++ param_faults
           ) do
        [] ->
          {:ok,
           %__MODULE__{
             page: page,
             stack: stack,
             regions: validated,
             plan: plan(validated),
             targets: targets,
             navigations: navigations(indexed)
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

  # The template step (spec/06 §2): `Macaw.Template.stack/2` (#367) answers the stack's
  # template and layers validated whole, `{:ok, stacked}`, or every fault naming the layer
  # at fault, by path from the stack. Until it lands, the stand-in below answers in its
  # place, and nothing else changes when it does.
  defp stack(%Page{} = page, registry) do
    if Code.ensure_loaded?(Macaw.Template) and function_exported?(Macaw.Template, :stack, 2),
      do: apply(Macaw.Template, :stack, [page.template, registry]),
      else: {:ok, stand_in(page)}
  end

  defp stand_in(%Page{} = page) do
    %{
      template: page.template,
      regions:
        Map.new(page.regions, fn {name, _fill} ->
          {name, %{name: name, role: role(name), fillable: true}}
        end)
    }
  end

  defp role(name), do: Map.get(@roles, name, :region)

  # The stacked regions as the page reads them: by name, each with its role and whether
  # a page may fill it.
  defp regions(stack) do
    Map.new(Map.get(stack, :regions, %{}), fn {name, region} ->
      {name, %{role: Map.get(region, :role), fillable: Map.get(region, :fillable, false)}}
    end)
  end

  # -- the fills ---------------------------------------------------------------------------

  @doc false
  # The page's own rules over the stacked regions (spec/06 §1.2): each fill a fillable
  # region of the stack, and exactly one `main` among the filled regions.
  @spec fills(%{String.t() => list()}, %{String.t() => map()}) :: [Fault.t()]
  def fills(fills, regions) do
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

    main =
      case mains do
        [] -> [{[:regions], :main_required}]
        [_one] -> []
        [first | later] -> for name <- later, do: {[:regions, name], {:duplicate_main, first}}
      end

    Enum.reject(known, &is_nil/1) ++ main
  end

  # -- the surfaces ------------------------------------------------------------------------

  # Each entry's surface known, named once on the page, and valid; regions in name order,
  # so a surface named twice is faulted at its later entry.
  defp surfaces(fills, surfaces, registry, sources) do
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

            case surface(Map.fetch(surfaces, name), name, registry, sources) do
              {:ok, v} -> {seen, acc ++ [{region, i, v}], faults}
              {:error, :surface, reason} -> {seen, acc, faults ++ [{at ++ [:surface], reason}]}
              {:error, more} -> {seen, acc, faults ++ for({p, r} <- more, do: {at ++ p, r})}
            end
        end
      end)

    {indexed, faults}
  end

  defp surface(:error, name, _registry, _sources),
    do: {:error, :surface, {:unknown_surface, name}}

  defp surface({:ok, %Surface{} = surface}, _name, registry, sources),
    do: Surface.validate(surface, registry, sources)

  defp surface({:ok, _other}, name, _registry, _sources),
    do: {:error, :surface, {:bad_surface, name}}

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
